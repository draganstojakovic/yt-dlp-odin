package ytdlp

import "base:runtime"
import "core:mem"
import "core:os"
import "core:strings"

/*
Returns a client with safe defaults: look up `yt-dlp` in `PATH`, run the
built-in process runner, no timeout, no callbacks.
*/
@(require_results)
client_init :: proc() -> Client {
	return Client{}
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Routes console lines to the progress and debug callbacks of a client.
@(private)
Router :: struct {
	client:    ^Client,
	allocator: runtime.Allocator,
}

@(private)
route_line :: proc(data: rawptr, stream: Stream, line: string) {
	router := (^Router)(data)
	client := router.client
	if client.debug_proc != nil {
		client.debug_proc(client.debug_data, line, stream == .Stderr)
	}
	if client.progress_proc != nil && stream == .Stdout {
		if event, ok := parse_progress_line(line, router.allocator); ok {
			client.progress_proc(client.progress_data, event)
			progress_event_destroy(&event, router.allocator)
		}
	}
}

// Runs `yt-dlp`, routing lines to the callbacks of the client if it has any.
@(private, require_results)
run_with_callbacks :: proc(client: ^Client, args: []string, capture_stdout: bool, allocator: runtime.Allocator) -> (Run_Result, Error) {
	if client.progress_proc == nil && client.debug_proc == nil {
		return run_ytdlp(client, args, capture_stdout, nil, nil, allocator)
	}
	router := Router {
		client    = client,
		allocator = allocator,
	}
	return run_ytdlp(client, args, capture_stdout, route_line, &router, allocator)
}

// Turns a failed run into an error that owns an excerpt of standard error.
@(private, require_results)
failure_from :: proc(result: Run_Result, allocator: runtime.Allocator) -> Error {
	excerpt, err := stderr_excerpt(result.stderr, allocator)
	if err != nil {
		return err
	}
	return Process_Failed{exit_code = result.exit_code, stderr = excerpt}
}

// Collects the `ERROR:` lines of standard error. The result is owned.
@(private, require_results)
extract_error_lines :: proc(stderr: []byte, allocator: runtime.Allocator) -> (lines: []string, err: mem.Allocator_Error) {
	found := make([dynamic]string, 0, 4, allocator) or_return
	text := string(stderr)
	for raw in strings.split_lines_iterator(&text) {
		line := strings.trim_space(raw)
		if !strings.has_prefix(line, "ERROR:") {
			continue
		}
		message := strings.trim_space(line[len("ERROR:"):])
		if len(message) == 0 {
			continue
		}
		cloned, clone_err := strings.clone(message, allocator)
		if clone_err != nil {
			for item in found {
				delete(item, allocator)
			}
			delete(found)
			return nil, clone_err
		}
		if _, append_err := append(&found, cloned); append_err != nil {
			delete(cloned, allocator)
			for item in found {
				delete(item, allocator)
			}
			delete(found)
			return nil, append_err
		}
	}
	return found[:], nil
}

// Splits `[extractor] id: message` into its parts. `ok` is false if the
// message has another shape.
@(private)
split_item_error :: proc(message: string) -> (extractor, id, text: string, ok: bool) {
	if len(message) < 4 || message[0] != '[' {
		return
	}
	close := strings.index_byte(message, ']')
	if close < 0 {
		return
	}
	extractor = message[1:close]
	rest := strings.trim_left_space(message[close + 1:])
	sep := strings.index(rest, ": ")
	if sep <= 0 {
		return
	}
	id = rest[:sep]
	if strings.contains_any(id, " \t") {
		return
	}
	return extractor, id, rest[sep + 2:], true
}

// Clones a list of strings. On failure nothing stays allocated.
@(private, require_results)
clone_strings :: proc(lines: []string, allocator: runtime.Allocator) -> (copy: []string, err: mem.Allocator_Error) {
	out := make([]string, len(lines), allocator) or_return
	for line, i in lines {
		cloned, clone_err := strings.clone(line, allocator)
		if clone_err != nil {
			for j in 0 ..< i {
				delete(out[j], allocator)
			}
			delete(out, allocator)
			return nil, clone_err
		}
		out[i] = cloned
	}
	return out, nil
}

// Sorts error lines into messages for known videos, new failed videos and
// plain lines. Everything that is stored is cloned.
@(private, require_results)
classify_errors :: proc(c: ^Video_Collection, lines: []string, failed: ^[dynamic]Video, plain: ^[dynamic]string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	for line in lines {
		extractor, id, text, ok := split_item_error(line)
		if !ok {
			cloned := strings.clone(line, allocator) or_return
			if _, err := append(plain, cloned); err != nil {
				delete(cloned, allocator)
				return err
			}
			continue
		}
		known := false
		for &video in c.videos {
			if video.id == id {
				if len(video.error) == 0 {
					video.error = strings.clone(text, allocator) or_return
				}
				known = true
				break
			}
		}
		if known {
			continue
		}
		item := Video {
			id = strings.clone(id, allocator) or_return,
		}
		if clone_err := set_item_fields(&item, extractor, text, allocator); clone_err != nil {
			video_destroy(&item, allocator)
			return clone_err
		}
		if _, err := append(failed, item); err != nil {
			video_destroy(&item, allocator)
			return err
		}
	}
	return nil
}

@(private, require_results)
set_item_fields :: proc(item: ^Video, extractor, text: string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	item.extractor = strings.clone(extractor, allocator) or_return
	item.error = strings.clone(text, allocator) or_return
	return nil
}

/*
Attaches error lines to a collection: to the matching video if the line names
one, as a new video with only `id`, `extractor` and `error` if it names an
unknown one, and to `Video_Collection.errors` otherwise.

`lines` is only borrowed. On failure the collection stays valid and can still
be destroyed.
*/
@(private, require_results)
attach_errors :: proc(c: ^Video_Collection, lines: []string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	failed := make([dynamic]Video, 0, 0, allocator)
	plain := make([dynamic]string, 0, 0, allocator)
	err := classify_errors(c, lines, &failed, &plain, allocator)
	if err == nil && len(failed) > 0 {
		grown, grow_err := make([]Video, len(c.videos) + len(failed), allocator)
		if grow_err == nil {
			copy(grown, c.videos)
			copy(grown[len(c.videos):], failed[:])
			delete(c.videos, allocator)
			c.videos = grown
			clear(&failed)
		}
		err = grow_err
	}
	if err == nil && len(plain) > 0 {
		merged, merge_err := make([]string, len(c.errors) + len(plain), allocator)
		if merge_err == nil {
			copy(merged, c.errors)
			copy(merged[len(c.errors):], plain[:])
			delete(c.errors, allocator)
			c.errors = merged
			clear(&plain)
		}
		err = merge_err
	}
	// Whatever is still in the two lists was not handed over.
	for &item in failed {
		video_destroy(&item, allocator)
	}
	for line in plain {
		delete(line, allocator)
	}
	delete(failed)
	delete(plain)
	return err
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

/*
Returns the version string of `yt-dlp`, for example "2026.12.12".

The result is owned by the caller. Free it with `delete(version, allocator)`.
*/
@(require_results)
version :: proc(client: ^Client, allocator := context.allocator) -> (version: string, err: Error) {
	args := build_version_argv(client^, allocator) or_return
	defer argv_destroy(args)
	result := run_with_callbacks(client, args[:], true, allocator) or_return
	defer run_result_destroy(&result, allocator)
	if result.exit_code != 0 {
		return "", failure_from(result, allocator)
	}
	text := strings.trim_space(string(result.stdout))
	if len(text) == 0 {
		return "", Metadata_Parse_Failed{reason = "empty version output"}
	}
	cloned, clone_err := strings.clone(text, allocator)
	if clone_err != nil {
		return "", clone_err
	}
	return cloned, nil
}

/*
Reads metadata without downloading anything.

Nothing is written to disk. A playlist is flattened into `videos`. If some
items of a playlist fail but others succeed, the call succeeds and the failures
are reported in `Video.error` and `Video_Collection.errors`. If nothing could
be read, the result is `Process_Failed`.

The result is owned by the caller. Release it with `video_collection_destroy`.
*/
@(require_results)
fetch_metadata :: proc(client: ^Client, opts: Options, allocator := context.allocator) -> (collection: Video_Collection, err: Error) {
	args := build_metadata_argv(client^, opts, false, allocator) or_return
	defer argv_destroy(args)
	result := run_with_callbacks(client, args[:], true, allocator) or_return
	defer run_result_destroy(&result, allocator)

	parsed, parse_err := parse_metadata(result.stdout, allocator)
	if result.exit_code != 0 && (parse_err != nil || len(parsed.videos) == 0) {
		video_collection_destroy(&parsed, allocator)
		return {}, failure_from(result, allocator)
	}
	if parse_err != nil {
		return {}, parse_err
	}
	lines, lines_err := extract_error_lines(result.stderr, allocator)
	if lines_err != nil {
		video_collection_destroy(&parsed, allocator)
		return {}, lines_err
	}
	attach_err := attach_errors(&parsed, lines, allocator)
	for line in lines {
		delete(line, allocator)
	}
	delete(lines, allocator)
	if attach_err != nil {
		video_collection_destroy(&parsed, allocator)
		return {}, attach_err
	}
	return parsed, nil
}

// Creates an empty temporary file and returns its path. The caller removes it.
@(private, require_results)
make_temp_path :: proc(pattern: string, allocator: runtime.Allocator) -> (path: string, err: Error) {
	file, create_err := os.create_temp_file("", pattern)
	if create_err != nil {
		return "", File_Error{operation = "create temporary file", cause = create_err}
	}
	name := os.name(file)
	cloned, clone_err := strings.clone(name, allocator)
	if clone_err != nil {
		// `name` dies with the file handle, so keep a copy for the removal.
		buf: [1024]u8
		doomed := ""
		if len(name) <= len(buf) {
			copy(buf[:], name)
			doomed = string(buf[:len(name)])
		}
		_ = os.close(file)
		if len(doomed) > 0 {
			_ = os.remove(doomed)
		}
		return "", clone_err
	}
	_ = os.close(file)
	return cloned, nil
}

// Removes a temporary file and frees its path.
@(private)
drop_temp_path :: proc(path: string, allocator: runtime.Allocator) {
	if len(path) > 0 {
		_ = os.remove(path)
		delete(path, allocator)
	}
}

// Splits file content into trimmed, non-empty lines. The result is owned.
@(private, require_results)
read_path_lines :: proc(path: string, allocator: runtime.Allocator) -> (files: []string, err: Error) {
	data, read_err := os.read_entire_file(path, allocator)
	if read_err != nil {
		return nil, File_Error{operation = "read result file", cause = read_err}
	}
	defer delete(data, allocator)
	found := make([dynamic]string, 0, 4, allocator) or_return
	text := string(data)
	for raw in strings.split_lines_iterator(&text) {
		line := strings.trim_right(raw, "\r")
		if len(line) == 0 {
			continue
		}
		cloned, clone_err := strings.clone(line, allocator)
		if clone_err != nil {
			for item in found {
				delete(item, allocator)
			}
			delete(found)
			return nil, clone_err
		}
		if _, append_err := append(&found, cloned); append_err != nil {
			delete(cloned, allocator)
			for item in found {
				delete(item, allocator)
			}
			delete(found)
			return nil, append_err
		}
	}
	return found[:], nil
}

// Adds a video that only has a file name, for paths without a matching video.
@(private, require_results)
add_file_only_video :: proc(c: ^Video_Collection, path: string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	grown := make([]Video, len(c.videos) + 1, allocator) or_return
	name, name_err := strings.clone(path, allocator)
	if name_err != nil {
		delete(grown, allocator)
		return name_err
	}
	copy(grown, c.videos)
	grown[len(c.videos)] = Video {
		filename = name,
	}
	delete(c.videos, allocator)
	c.videos = grown
	return nil
}

/*
Downloads the media of `opts.urls`.

Returns one `Video` per finished file with its metadata and `filename`. If
`opts.skip_download` is set, nothing is downloaded and the videos only carry
metadata. If a playlist partly fails, the call succeeds and the failures are
reported in `Video.error` and `Video_Collection.errors`. If nothing succeeded,
the result is `Process_Failed`.

Progress goes to `Client.progress_proc`, raw lines to `Client.debug_proc`.
Two temporary files are created and always removed again.

The result is owned by the caller. Release it with `video_collection_destroy`.
*/
@(require_results)
download :: proc(client: ^Client, opts: Options, allocator := context.allocator) -> (collection: Video_Collection, err: Error) {
	result: Download_Result
	collection, result, err = download_impl(client, opts, allocator)
	download_result_destroy(&result, allocator)
	return
}

/*
Like `download`, but only reports the final file paths and the failures.

Release the result with `download_result_destroy`.
*/
@(require_results)
download_files :: proc(client: ^Client, opts: Options, allocator := context.allocator) -> (result: Download_Result, err: Error) {
	collection: Video_Collection
	collection, result, err = download_impl(client, opts, allocator)
	video_collection_destroy(&collection, allocator)
	return
}

@(private, require_results)
download_impl :: proc(client: ^Client, opts: Options, allocator: runtime.Allocator) -> (collection: Video_Collection, files: Download_Result, err: Error) {
	validate_options(opts, .Download, client^) or_return

	paths_file, info_file: string
	defer drop_temp_path(paths_file, allocator)
	defer drop_temp_path(info_file, allocator)
	if !opts.skip_download {
		paths_file = make_temp_path("ytdlp-paths-*.txt", allocator) or_return
	}
	info_file = make_temp_path("ytdlp-info-*.jsonl", allocator) or_return

	args := build_download_argv(client^, opts, Download_Files {paths = paths_file, info = info_file}, allocator) or_return
	defer argv_destroy(args)
	run := run_with_callbacks(client, args[:], false, allocator) or_return
	defer run_result_destroy(&run, allocator)

	// What yt-dlp wrote to the result files, whatever the exit code was.
	info_data, info_read_err := os.read_entire_file(info_file, allocator)
	if info_read_err != nil {
		return {}, {}, File_Error{operation = "read result file", cause = info_read_err}
	}
	defer delete(info_data, allocator)
	if len(paths_file) > 0 {
		files.files = read_path_lines(paths_file, allocator) or_return
	}
	files.exit_code = run.exit_code

	parsed, parse_err := parse_metadata(info_data, allocator)
	if parse_err != nil {
		// An empty or damaged info file is not fatal. The paths are enough.
		video_collection_destroy(&parsed, allocator)
		parsed = {}
	}
	collection = parsed

	if fail := finish_download(&collection, &files, run, allocator); fail != nil {
		video_collection_destroy(&collection, allocator)
		download_result_destroy(&files, allocator)
		return {}, {}, fail
	}
	return collection, files, nil
}

// Completes a download result from what the run left behind.
@(private, require_results)
finish_download :: proc(c: ^Video_Collection, files: ^Download_Result, run: Run_Result, allocator: runtime.Allocator) -> Error {
	for path in files.files {
		known := false
		for video in c.videos {
			if video.filename == path {
				known = true
				break
			}
		}
		if !known {
			add_file_only_video(c, path, allocator) or_return
		}
	}
	succeeded := len(files.files) > 0 || len(c.videos) > 0
	if run.exit_code != 0 && !succeeded {
		return failure_from(run, allocator)
	}
	lines := extract_error_lines(run.stderr, allocator) or_return
	defer {
		for line in lines {
			delete(line, allocator)
		}
		delete(lines, allocator)
	}
	files.errors = clone_strings(lines, allocator) or_return
	attach_errors(c, lines, allocator) or_return
	return nil
}

/*
Lists the extractors that `yt-dlp` knows.

With `with_descriptions` every entry has a `description`. Release the result
with `extractors_destroy`.
*/
@(require_results)
list_extractors :: proc(client: ^Client, with_descriptions := false, allocator := context.allocator) -> (list: []Extractor, err: Error) {
	args := build_extractors_argv(client^, with_descriptions, allocator) or_return
	defer argv_destroy(args)
	result := run_with_callbacks(client, args[:], true, allocator) or_return
	defer run_result_destroy(&result, allocator)
	if result.exit_code != 0 {
		return nil, failure_from(result, allocator)
	}
	text := string(result.stdout)
	if with_descriptions {
		return parse_extractor_descriptions(text, allocator)
	}
	return parse_extractor_list(text, allocator)
}

/*
Lists the subtitle languages and formats of the URLs in `opts`.

If there are several URLs the rows of all of them end up in one list. Release
the result with `subtitles_destroy`.
*/
@(require_results)
list_subtitles :: proc(client: ^Client, opts: Options, allocator := context.allocator) -> (subtitles: Subtitles, err: Error) {
	args := build_subtitles_argv(client^, opts, allocator) or_return
	defer argv_destroy(args)
	result := run_with_callbacks(client, args[:], true, allocator) or_return
	defer run_result_destroy(&result, allocator)
	if result.exit_code != 0 {
		return {}, failure_from(result, allocator)
	}
	// The table is normally on standard output. Look at both to be safe.
	combined := strings.concatenate({string(result.stdout), "\n", string(result.stderr)}, allocator) or_return
	defer delete(combined, allocator)
	return parse_subtitle_list(combined, allocator)
}
