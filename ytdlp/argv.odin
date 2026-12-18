package ytdlp

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"

/*
Argument vector builders.

All procedures here are pure: they only validate and allocate. They never
touch the filesystem or start a process. The returned vector does **not**
contain the executable. `process.odin` puts the program in front.

Every element is its own allocation. Release the vector with `argv_destroy`.

Values that come from the caller are passed as `--name=value`, so a value that
begins with `-` can never be read as another option. URLs follow a `--`.
*/

// Template for download progress lines. One JSON object per line.
PROGRESS_TEMPLATE_DOWNLOAD :: "download:%(progress)j"

// Template for post-processor lines. One JSON object per line.
PROGRESS_TEMPLATE_POSTPROCESS :: `postprocess:{"postprocessor":%(progress.postprocessor)j,"status":%(progress.status)j}`

/*
Names of the temporary files that `yt-dlp` appends to during a download.

`paths` receives one final file path per line. `info` receives one JSON object
per finished video and may be empty to skip it.
*/
Download_Files :: struct {
	paths: string,
	info:  string,
}

// Releases an argument vector.
argv_destroy :: proc(argv: [dynamic]string) {
	for arg in argv {
		delete(arg, argv.allocator)
	}
	delete(argv)
}

@(private, require_results)
argv_add :: proc(argv: ^[dynamic]string, value: string) -> Error {
	copy := strings.clone(value, argv.allocator) or_return
	if _, err := append(argv, copy); err != nil {
		delete(copy, argv.allocator)
		return err
	}
	return nil
}

@(private, require_results)
argv_add_opt :: proc(argv: ^[dynamic]string, name: string, value: string) -> Error {
	joined := strings.concatenate({name, "=", value}, argv.allocator) or_return
	if _, err := append(argv, joined); err != nil {
		delete(joined, argv.allocator)
		return err
	}
	return nil
}

// Doubles every `%` so that `yt-dlp` does not read a path as an output template.
@(private, require_results)
escape_template_percent :: proc(path: string, allocator: runtime.Allocator) -> (escaped: string, err: mem.Allocator_Error) {
	extra := strings.count(path, "%")
	buf := make([]byte, len(path) + extra, allocator) or_return
	n := 0
	for c in transmute([]byte)path {
		buf[n] = c
		n += 1
		if c == '%' {
			buf[n] = '%'
			n += 1
		}
	}
	return string(buf), nil
}

@(private, require_results)
argv_add_common :: proc(argv: ^[dynamic]string, client: Client) -> Error {
	if !client.allow_custom_config {
		argv_add(argv, "--ignore-config") or_return
	}
	argv_add(argv, "--no-exec") or_return
	argv_add(argv, "--no-exec-before-download") or_return
	if client.disable_plugins {
		argv_add(argv, "--no-plugin-dirs") or_return
	}
	return nil
}

@(private, require_results)
argv_add_network :: proc(argv: ^[dynamic]string, opts: Options) -> Error {
	if len(opts.proxy) > 0 {
		argv_add_opt(argv, "--proxy", opts.proxy) or_return
	}
	if opts.socket_timeout > 0 {
		buf: [64]u8
		text := fmt.bprintf(buf[:], "%v", opts.socket_timeout)
		argv_add_opt(argv, "--socket-timeout", text) or_return
	}
	if len(opts.cookies_path) > 0 {
		argv_add_opt(argv, "--cookies", opts.cookies_path) or_return
	}
	if len(opts.user_agent) > 0 {
		argv_add_opt(argv, "--user-agent", opts.user_agent) or_return
	}
	return nil
}

@(private, require_results)
argv_add_playlist :: proc(argv: ^[dynamic]string, opts: Options) -> Error {
	switch opts.playlist_mode {
	case .Default:
	case .No_Playlist:
		argv_add(argv, "--no-playlist") or_return
	case .Yes_Playlist:
		argv_add(argv, "--yes-playlist") or_return
	}
	if opts.flat_playlist {
		argv_add(argv, "--flat-playlist") or_return
	}
	if len(opts.playlist_items) > 0 {
		argv_add_opt(argv, "--playlist-items", opts.playlist_items) or_return
	}
	return nil
}

@(private, require_results)
argv_add_subtitles :: proc(argv: ^[dynamic]string, opts: Options) -> Error {
	if opts.write_sub || opts.all_subs {
		argv_add(argv, "--write-subs") or_return
	}
	if opts.write_auto_sub {
		argv_add(argv, "--write-auto-subs") or_return
	}
	if opts.all_subs {
		argv_add_opt(argv, "--sub-langs", "all") or_return
	} else if len(opts.sub_langs) > 0 {
		joined := strings.join(opts.sub_langs, ",", argv.allocator) or_return
		defer delete(joined, argv.allocator)
		argv_add_opt(argv, "--sub-langs", joined) or_return
	}
	if len(opts.sub_format) > 0 {
		argv_add_opt(argv, "--sub-format", opts.sub_format) or_return
	}
	return nil
}

@(private, require_results)
argv_add_tail :: proc(argv: ^[dynamic]string, opts: Options) -> Error {
	for arg in opts.extra_args {
		argv_add(argv, arg) or_return
	}
	argv_add(argv, "--") or_return
	for url in opts.urls {
		argv_add(argv, url) or_return
	}
	return nil
}

/*
Builds the arguments of `yt-dlp --version`.
*/
@(require_results)
build_version_argv :: proc(client: Client, allocator := context.allocator) -> (argv: [dynamic]string, err: Error) {
	argv = make([dynamic]string, 0, 8, allocator) or_return
	if err = fill_version_argv(&argv, client); err != nil {
		argv_destroy(argv)
		argv = nil
	}
	return
}

@(private, require_results)
fill_version_argv :: proc(argv: ^[dynamic]string, client: Client) -> Error {
	argv_add_common(argv, client) or_return
	argv_add(argv, "--version") or_return
	return nil
}

/*
Builds the arguments that list extractors.

With `with_descriptions` the output has one `name: description` line per
extractor. Without it, one name per line.
*/
@(require_results)
build_extractors_argv :: proc(client: Client, with_descriptions: bool, allocator := context.allocator) -> (argv: [dynamic]string, err: Error) {
	argv = make([dynamic]string, 0, 8, allocator) or_return
	if err = fill_extractors_argv(&argv, client, with_descriptions); err != nil {
		argv_destroy(argv)
		argv = nil
	}
	return
}

@(private, require_results)
fill_extractors_argv :: proc(argv: ^[dynamic]string, client: Client, with_descriptions: bool) -> Error {
	argv_add_common(argv, client) or_return
	argv_add(argv, "--extractor-descriptions" if with_descriptions else "--list-extractors") or_return
	return nil
}

/*
Builds the arguments for a metadata probe.

Nothing is written to disk. With `per_entry` set, `--dump-json` is used and
every video prints its own JSON line. Otherwise `--dump-single-json` prints
one JSON document per URL, with playlists nested in `entries`.
*/
@(require_results)
build_metadata_argv :: proc(client: Client, opts: Options, per_entry := false, allocator := context.allocator) -> (argv: [dynamic]string, err: Error) {
	argv = make([dynamic]string, 0, 24, allocator) or_return
	if err = fill_metadata_argv(&argv, client, opts, per_entry); err != nil {
		argv_destroy(argv)
		argv = nil
	}
	return
}

@(private, require_results)
fill_metadata_argv :: proc(argv: ^[dynamic]string, client: Client, opts: Options, per_entry := false) -> Error {
	validate_options(opts, .Metadata, client) or_return
	argv_add_common(argv, client) or_return
	argv_add(argv, "--dump-json" if per_entry else "--dump-single-json") or_return
	if opts.write_comments {
		argv_add(argv, "--write-comments") or_return
	}
	argv_add_playlist(argv, opts) or_return
	argv_add_network(argv, opts) or_return
	argv_add_tail(argv, opts) or_return
	return nil
}

/*
Builds the arguments that list subtitles of the given URLs.
*/
@(require_results)
build_subtitles_argv :: proc(client: Client, opts: Options, allocator := context.allocator) -> (argv: [dynamic]string, err: Error) {
	argv = make([dynamic]string, 0, 24, allocator) or_return
	if err = fill_subtitles_argv(&argv, client, opts); err != nil {
		argv_destroy(argv)
		argv = nil
	}
	return
}

@(private, require_results)
fill_subtitles_argv :: proc(argv: ^[dynamic]string, client: Client, opts: Options) -> Error {
	validate_options(opts, .Subtitles, client) or_return
	argv_add_common(argv, client) or_return
	argv_add(argv, "--list-subs") or_return
	argv_add_playlist(argv, opts) or_return
	argv_add_network(argv, opts) or_return
	argv_add_tail(argv, opts) or_return
	return nil
}

/*
Builds the arguments of a download.

Progress goes to the console as JSON lines. Final file paths are appended to
`files.paths` (one per line) once each file reached its final place. If
`files.info` is set, a JSON object per video is appended to it as well.
Both files must already exist. `yt-dlp` only appends to them.

With `opts.skip_download` set there are no final files, so `files.paths` is
ignored and the info objects are written as soon as they are complete.
*/
@(require_results)
build_download_argv :: proc(client: Client, opts: Options, files: Download_Files, allocator := context.allocator) -> (argv: [dynamic]string, err: Error) {
	argv = make([dynamic]string, 0, 40, allocator) or_return
	if err = fill_download_argv(&argv, client, opts, files); err != nil {
		argv_destroy(argv)
		argv = nil
	}
	return
}

@(private, require_results)
fill_download_argv :: proc(argv: ^[dynamic]string, client: Client, opts: Options, files: Download_Files) -> Error {
	validate_options(opts, .Download, client) or_return
	if !opts.skip_download && len(files.paths) > 0 {
		validate_path("paths_file", files.paths) or_return
	}
	if len(files.info) > 0 {
		validate_path("info_file", files.info) or_return
	}
	argv_add_common(argv, client) or_return
	argv_add(argv, "--no-simulate") or_return
	argv_add(argv, "--newline") or_return
	argv_add(argv, "--progress") or_return
	argv_add_opt(argv, "--progress-template", PROGRESS_TEMPLATE_DOWNLOAD) or_return
	argv_add_opt(argv, "--progress-template", PROGRESS_TEMPLATE_POSTPROCESS) or_return

	if !opts.skip_download && len(files.paths) > 0 {
		escaped := escape_template_percent(files.paths, argv.allocator) or_return
		defer delete(escaped, argv.allocator)
		argv_add(argv, "--print-to-file") or_return
		argv_add(argv, "after_move:filepath") or_return
		argv_add(argv, escaped) or_return
	}
	if len(files.info) > 0 {
		// Without a download there is no `after_move`, so ask for the info
		// dictionary as soon as it is complete.
		when_stage := "video:%()j" if opts.skip_download else "after_move:%()j"
		escaped := escape_template_percent(files.info, argv.allocator) or_return
		defer delete(escaped, argv.allocator)
		argv_add(argv, "--print-to-file") or_return
		argv_add(argv, when_stage) or_return
		argv_add(argv, escaped) or_return
	}
	if len(opts.download_path) > 0 {
		// `home:` stops a path such as "temp:x" from being read as a type prefix.
		home := strings.concatenate({"home:", opts.download_path}, argv.allocator) or_return
		defer delete(home, argv.allocator)
		argv_add_opt(argv, "--paths", home) or_return
	}
	if len(opts.output_template) > 0 {
		argv_add_opt(argv, "--output", opts.output_template) or_return
	}
	if len(opts.format) > 0 {
		argv_add_opt(argv, "--format", opts.format) or_return
	}
	if len(opts.merge_output_format) > 0 {
		argv_add_opt(argv, "--merge-output-format", opts.merge_output_format) or_return
	}
	if opts.extract_audio {
		argv_add(argv, "--extract-audio") or_return
		if len(opts.audio_format) > 0 {
			argv_add_opt(argv, "--audio-format", opts.audio_format) or_return
		}
		if len(opts.audio_quality) > 0 {
			argv_add_opt(argv, "--audio-quality", opts.audio_quality) or_return
		}
	}
	argv_add_subtitles(argv, opts) or_return
	if opts.skip_download {
		argv_add(argv, "--skip-download") or_return
	}
	argv_add_playlist(argv, opts) or_return
	switch opts.continue_download {
	case .Default:
	case .On:
		argv_add(argv, "--continue") or_return
	case .Off:
		argv_add(argv, "--no-continue") or_return
	}
	if len(opts.min_filesize) > 0 {
		argv_add_opt(argv, "--min-filesize", opts.min_filesize) or_return
	}
	if len(opts.max_filesize) > 0 {
		argv_add_opt(argv, "--max-filesize", opts.max_filesize) or_return
	}
	argv_add_network(argv, opts) or_return
	if opts.write_info_json {
		argv_add(argv, "--write-info-json") or_return
	}
	if opts.write_comments {
		argv_add(argv, "--write-comments") or_return
	}
	argv_add_tail(argv, opts) or_return
	return nil
}
