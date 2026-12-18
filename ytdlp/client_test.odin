package ytdlp

import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

// A scripted stand-in for yt-dlp. It looks at the arguments it is given, writes
// the result files that yt-dlp would write, and answers with canned output.
@(private = "file")
Script :: struct {
	version_text:  string,
	metadata:      string,
	extractors:    string,
	descriptions:  string,
	subs:          string,
	stderr:        string,
	exit_code:     int,
	// Written to the `after_move:filepath` file.
	paths:         []string,
	// Written to the `%()j` file, one per line.
	info_lines:    []string,
	// Delivered through `on_line`.
	stdout_lines:  []string,
	stderr_lines:  []string,
	fail_with:     Error,
	// Observations.
	calls:         int,
	argv:          [dynamic]string,
	temp_files:    [dynamic]string,
	saw_timeout:   time.Duration,
	saw_cancel:    bool,
}

@(private = "file")
script_destroy :: proc(s: ^Script) {
	for arg in s.argv {
		delete(arg)
	}
	delete(s.argv)
	for file in s.temp_files {
		delete(file)
	}
	delete(s.temp_files)
}

@(private = "file")
has_arg :: proc(argv: []string, value: string) -> bool {
	for arg in argv {
		if arg == value {
			return true
		}
	}
	return false
}

@(private = "file")
script_runner :: proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error) {
	s := (^Script)(data)
	s.calls += 1
	for arg in s.argv {
		delete(arg)
	}
	clear(&s.argv)
	for arg in spec.argv {
		append(&s.argv, strings.clone(arg))
	}
	s.saw_timeout = spec.timeout
	s.saw_cancel = spec.cancel_flag != nil
	// Write the result files, like `--print-to-file` would.
	for i in 0 ..< len(spec.argv) - 2 {
		if spec.argv[i] != "--print-to-file" {
			continue
		}
		stage, file := spec.argv[i + 1], spec.argv[i + 2]
		append(&s.temp_files, strings.clone(file))
		builder := strings.builder_make(context.temp_allocator)
		if stage == "after_move:filepath" {
			for path in s.paths {
				strings.write_string(&builder, path)
				strings.write_string(&builder, "\n")
			}
		} else {
			for line in s.info_lines {
				strings.write_string(&builder, line)
				strings.write_string(&builder, "\n")
			}
		}
		_ = os.write_entire_file(file, strings.to_string(builder))
	}

	if s.fail_with != nil {
		return {}, s.fail_with
	}

	if spec.on_line != nil {
		for line in s.stdout_lines {
			spec.on_line(spec.on_line_data, .Stdout, line)
		}
		for line in s.stderr_lines {
			spec.on_line(spec.on_line_data, .Stderr, line)
		}
	}

	stdout: string
	switch {
	case has_arg(spec.argv, "--version"):
		stdout = s.version_text
	case has_arg(spec.argv, "--dump-single-json"):
		stdout = s.metadata
	case has_arg(spec.argv, "--list-extractors"):
		stdout = s.extractors
	case has_arg(spec.argv, "--extractor-descriptions"):
		stdout = s.descriptions
	case has_arg(spec.argv, "--list-subs"):
		stdout = s.subs
	}
	result := Run_Result {
		exit_code = s.exit_code,
	}
	if spec.capture_stdout {
		out, out_err := slice_clone_bytes(stdout, allocator)
		if out_err != nil {
			return {}, out_err
		}
		result.stdout = out
	}
	err_bytes, err_err := slice_clone_bytes(s.stderr, allocator)
	if err_err != nil {
		delete(result.stdout, allocator)
		return {}, err_err
	}
	result.stderr = err_bytes
	return result, nil
}

@(private = "file")
slice_clone_bytes :: proc(text: string, allocator: runtime.Allocator) -> ([]byte, runtime.Allocator_Error) {
	return slice.clone(transmute([]byte)text, allocator)
}

@(private = "file")
URLS := [?]string {"https://video.example.test/watch/one"}

@(private = "file")
no_temp_files_left :: proc(s: ^Script) -> bool {
	for file in s.temp_files {
		if os.exists(file) {
			return false
		}
	}
	return true
}

@(test)
test_client_init_defaults :: proc(t: ^testing.T) {
	c := client_init()
	testing.expect(t, c.runner == nil)
	testing.expect_value(t, c.bin_path, "")
	testing.expect_value(t, c.timeout, time.Duration(0))
	testing.expect(t, !c.allow_custom_config)
	testing.expect(t, !c.allow_unsafe_args)
	testing.expect(t, !c.allow_non_http_urls)
}

@(test)
test_version :: proc(t: ^testing.T) {
	s := Script {
		version_text = "2026.12.12\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
		timeout     = 5 * time.Second,
	}
	v, err := version(&client)
	defer delete(v)
	testing.expect(t, err == nil)
	testing.expect_value(t, v, "2026.12.12")
	testing.expect_value(t, s.saw_timeout, 5 * time.Second)
	testing.expect(t, has_arg(s.argv[:], "--ignore-config"))
	testing.expect(t, has_arg(s.argv[:], "--version"))
}

@(test)
test_version_failures :: proc(t: ^testing.T) {
	s := Script {
		exit_code = 2,
		stderr    = "ERROR: something went wrong\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	_, err := version(&client)
	failed, ok := err.(Process_Failed)
	testing.expect(t, ok)
	testing.expect_value(t, failed.exit_code, 2)
	testing.expect_value(t, failed.stderr, "ERROR: something went wrong")
	error_destroy(&err)

	s.exit_code = 0
	s.version_text = "  \n"
	_, err2 := version(&client)
	_, is_parse := err2.(Metadata_Parse_Failed)
	testing.expect(t, is_parse)

	s.fail_with = Timeout {limit = time.Second}
	_, err3 := version(&client)
	_, is_timeout := err3.(Timeout)
	testing.expect(t, is_timeout)
}

@(test)
test_fetch_metadata_single :: proc(t: ^testing.T) {
	s := Script {
		metadata = `{"id":"v1","title":"One","duration":61.5,"formats":[{"format_id":"18"}]}` + "\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	c, err := fetch_metadata(&client, {urls = URLS[:]})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 1)
	testing.expect_value(t, c.videos[0].title, "One")
	testing.expect_value(t, len(c.videos[0].formats), 1)
	testing.expect(t, has_arg(s.argv[:], "--dump-single-json"))
	// The last two arguments are `--` and the URL.
	n := len(s.argv)
	testing.expect_value(t, s.argv[n - 2], "--")
	testing.expect_value(t, s.argv[n - 1], URLS[0])
}

@(test)
test_fetch_metadata_validation_stops_before_running :: proc(t: ^testing.T) {
	s: Script
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	_, e1 := fetch_metadata(&client, {})
	_, no_url := e1.(No_Url_Provided)
	testing.expect(t, no_url)

	bad := [?]string {"--exec=id"}
	_, e2 := fetch_metadata(&client, {urls = bad[:]})
	_, invalid := e2.(Invalid_Url)
	testing.expect(t, invalid)

	testing.expect_value(t, s.calls, 0)
}

@(test)
test_fetch_metadata_partial_failure :: proc(t: ^testing.T) {
	s := Script {
		metadata  = `{"_type":"playlist","id":"p","title":"P","entries":[{"id":"ok1","title":"Fine"},null]}` + "\n",
		exit_code = 1,
		stderr    = "WARNING: slow\nERROR: [example] gone2: Video unavailable\nERROR: [example] ok1: Some note\nERROR: plain failure\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	c, err := fetch_metadata(&client, {urls = URLS[:]})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect(t, c.is_playlist)
	testing.expect_value(t, len(c.videos), 2)
	if len(c.videos) == 2 {
		testing.expect_value(t, c.videos[0].id, "ok1")
		testing.expect_value(t, c.videos[0].error, "Some note")
		testing.expect_value(t, c.videos[1].id, "gone2")
		testing.expect_value(t, c.videos[1].error, "Video unavailable")
		testing.expect_value(t, c.videos[1].extractor, "example")
	}
	testing.expect_value(t, len(c.errors), 1)
	if len(c.errors) == 1 {
		testing.expect_value(t, c.errors[0], "plain failure")
	}
}

@(test)
test_fetch_metadata_total_failure :: proc(t: ^testing.T) {
	s := Script {
		exit_code = 1,
		stderr    = "ERROR: [example] x: Unsupported URL\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	_, err := fetch_metadata(&client, {urls = URLS[:]})
	failed, ok := err.(Process_Failed)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(failed.stderr, "Unsupported URL"))
	error_destroy(&err)

	// Success exit code with garbage output is a parse error.
	s.exit_code = 0
	s.metadata = `{"id": "cut`
	_, err2 := fetch_metadata(&client, {urls = URLS[:]})
	_, is_parse := err2.(Metadata_Parse_Failed)
	testing.expect(t, is_parse)
}

@(test)
test_download_collects_files_and_cleans_up :: proc(t: ^testing.T) {
	s := Script {
		paths        = {"/dl/One [v1].mp4", "/dl/日本語 two [v2].mkv"},
		info_lines   = {
			`{"id":"v1","title":"One","filepath":"/dl/One [v1].mp4"}`,
			`{"id":"v2","title":"Two","filepath":"/dl/日本語 two [v2].mkv"}`,
		},
		stdout_lines = {"[download] Destination: x", `{"status":"downloading","downloaded_bytes":50,"total_bytes":100,"filename":"/dl/One [v1].mp4"}`, `{"status":"finished","downloaded_bytes":100,"total_bytes":100}`, `{"postprocessor":"Merger","status":"started"}`},
		stderr_lines = {"WARNING: something"},
	}
	defer script_destroy(&s)
	Seen :: struct {
		events: [dynamic]Progress_Status,
		bytes:  [dynamic]i64,
		debug:  [dynamic]string,
	}
	seen: Seen
	defer {
		delete(seen.events)
		delete(seen.bytes)
		for line in seen.debug {
			delete(line)
		}
		delete(seen.debug)
	}
	client := Client {
		runner        = script_runner,
		runner_data   = &s,
		progress_data = &seen,
		progress_proc = proc(data: rawptr, event: Progress_Event) {
			seen := (^Seen)(data)
			append(&seen.events, event.status)
			append(&seen.bytes, event.downloaded_bytes)
		},
		debug_data    = &seen,
		debug_proc    = proc(data: rawptr, line: string, is_stderr: bool) {
			seen := (^Seen)(data)
			append(&seen.debug, strings.clone(line))
		},
	}
	c, err := download(&client, {urls = URLS[:], download_path = "/dl"})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 2)
	testing.expect_value(t, c.videos[0].filename, "/dl/One [v1].mp4")
	testing.expect_value(t, c.videos[1].filename, "/dl/日本語 two [v2].mkv")
	testing.expect_value(t, c.videos[1].title, "Two")

	testing.expect_value(t, len(seen.events), 3)
	if len(seen.events) == 3 {
		testing.expect(t, seen.events[0] == .Downloading)
		testing.expect(t, seen.events[1] == .Finished)
		testing.expect(t, seen.events[2] == .Postprocess_Started)
		testing.expect_value(t, seen.bytes[0], i64(50))
	}
	testing.expect_value(t, len(seen.debug), 5)

	testing.expect_value(t, len(s.temp_files), 2)
	testing.expect(t, no_temp_files_left(&s))
	testing.expect(t, has_arg(s.argv[:], "--no-simulate"))
	testing.expect(t, has_arg(s.argv[:], "--paths=home:/dl"))
}

@(test)
test_download_files_only_paths :: proc(t: ^testing.T) {
	s := Script {
		paths      = {"/dl/a.mp4"},
		info_lines = {`{"id":"a"}`},
		stderr     = "ERROR: [example] b: Private video\n",
		exit_code  = 1,
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	r, err := download_files(&client, {urls = URLS[:], download_path = "/dl"})
	defer download_result_destroy(&r)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(r.files), 1)
	testing.expect_value(t, r.exit_code, 1)
	testing.expect_value(t, len(r.errors), 1)
	testing.expect(t, no_temp_files_left(&s))
}

@(test)
test_download_partial_failure_and_total_failure :: proc(t: ^testing.T) {
	s := Script {
		paths     = {"/dl/ok.mp4"},
		exit_code = 1,
		stderr    = "ERROR: [example] bad: Video unavailable\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	// The info file is empty. The path alone is enough to count as success.
	c, err := download(&client, {urls = URLS[:], download_path = "/dl"})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 2)
	if len(c.videos) == 2 {
		testing.expect_value(t, c.videos[0].filename, "/dl/ok.mp4")
		testing.expect_value(t, c.videos[1].id, "bad")
		testing.expect_value(t, c.videos[1].error, "Video unavailable")
	}
	testing.expect(t, no_temp_files_left(&s))

	// Nothing downloaded and a failing exit code.
	s.paths = nil
	_, err2 := download(&client, {urls = URLS[:], download_path = "/dl"})
	failed, ok := err2.(Process_Failed)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(failed.stderr, "Video unavailable"))
	error_destroy(&err2)
	testing.expect(t, no_temp_files_left(&s))
}

@(test)
test_download_cleans_up_on_runner_errors :: proc(t: ^testing.T) {
	s := Script {
		fail_with = Cancelled {},
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	// The temporary files exist when the runner is called. They must be gone
	// after it fails, whatever the reason.
	_, err := download(&client, {urls = URLS[:], download_path = "/dl"})
	_, cancelled := err.(Cancelled)
	testing.expect(t, cancelled)
	testing.expect_value(t, len(s.temp_files), 2)
	testing.expect(t, no_temp_files_left(&s))

	s.fail_with = Timeout {limit = time.Second}
	_, err2 := download(&client, {urls = URLS[:], download_path = "/dl"})
	_, timed_out := err2.(Timeout)
	testing.expect(t, timed_out)
	testing.expect(t, no_temp_files_left(&s))
}

@(test)
test_download_validation_and_skip :: proc(t: ^testing.T) {
	s := Script {
		info_lines = {`{"id":"m1","title":"Meta only"}`},
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	_, e1 := download(&client, {urls = URLS[:]})
	_, no_path := e1.(No_Download_Path_Provided)
	testing.expect(t, no_path)
	testing.expect_value(t, s.calls, 0)

	c, err := download(&client, {urls = URLS[:], skip_download = true})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 1)
	testing.expect_value(t, c.videos[0].title, "Meta only")
	testing.expect_value(t, len(s.temp_files), 1)
	testing.expect(t, no_temp_files_left(&s))
}

@(test)
test_download_passes_timeout_and_cancel :: proc(t: ^testing.T) {
	s := Script {
		paths = {"/dl/a.mp4"},
	}
	defer script_destroy(&s)
	cancel := false
	client := Client {
		runner      = script_runner,
		runner_data = &s,
		timeout     = 90 * time.Second,
		cancel_flag = &cancel,
	}
	c, err := download(&client, {urls = URLS[:], download_path = "/dl"})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, s.saw_timeout, 90 * time.Second)
	testing.expect(t, s.saw_cancel)
}

@(test)
test_list_extractors :: proc(t: ^testing.T) {
	s := Script {
		extractors   = "Alpha\nBeta\n",
		descriptions = "Alpha: First\nBeta: Second\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	plain, err := list_extractors(&client)
	defer extractors_destroy(plain)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(plain), 2)
	testing.expect_value(t, plain[1].name, "Beta")
	testing.expect_value(t, plain[1].description, "")

	described, err2 := list_extractors(&client, true)
	defer extractors_destroy(described)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, len(described), 2)
	testing.expect_value(t, described[0].description, "First")

	s.exit_code = 1
	_, err3 := list_extractors(&client)
	_, failed := err3.(Process_Failed)
	testing.expect(t, failed)
	error_destroy(&err3)
}

@(test)
test_list_subtitles :: proc(t: ^testing.T) {
	s := Script {
		subs = "[info] Available subtitles for v1:\nLanguage Name    Formats\nen       English vtt, srt\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}
	subs, err := list_subtitles(&client, {urls = URLS[:]})
	defer subtitles_destroy(&subs)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(subs.manual), 1)
	testing.expect_value(t, subs.manual[0].lang, "en")
	testing.expect_value(t, len(subs.manual[0].formats), 2)
	testing.expect(t, has_arg(s.argv[:], "--list-subs"))
}

@(test)
test_client_flows_survive_allocation_failures :: proc(t: ^testing.T) {
	s := Script {
		version_text = "1.2.3\n",
		metadata     = `{"_type":"playlist","id":"p","entries":[{"id":"a","title":"A","formats":[{"format_id":"1"}],"tags":["x"]}]}` + "\n",
		paths        = {"/dl/a.mp4"},
		info_lines   = {`{"id":"a","title":"A","filepath":"/dl/a.mp4"}`},
		stderr       = "ERROR: [example] b: Private\nERROR: other\n",
		exit_code    = 1,
		extractors   = "A\nB\n",
		subs         = "[info] Available subtitles for v1:\nLanguage Name    Formats\nen       English vtt, srt\n",
	}
	defer script_destroy(&s)
	for budget in 0 ..< 200 {
		state := Failing_Allocator {
			budget  = budget,
			backing = context.allocator,
		}
		allocator := failing_allocator(&state)
		client := Client {
			runner      = script_runner,
			runner_data = &s,
		}

		c, err := download(&client, {urls = URLS[:], download_path = "/dl"}, allocator)
		if err == nil {
			video_collection_destroy(&c, allocator)
		} else {
			error_destroy(&err, allocator)
		}
		testing.expect_value(t, state.live, 0)

		m, err2 := fetch_metadata(&client, {urls = URLS[:]}, allocator)
		if err2 == nil {
			video_collection_destroy(&m, allocator)
		} else {
			error_destroy(&err2, allocator)
		}
		testing.expect_value(t, state.live, 0)

		files, err3 := download_files(&client, {urls = URLS[:], download_path = "/dl"}, allocator)
		if err3 == nil {
			download_result_destroy(&files, allocator)
		} else {
			error_destroy(&err3, allocator)
		}
		testing.expect_value(t, state.live, 0)

		list, err4 := list_extractors(&client, false, allocator)
		if err4 == nil {
			extractors_destroy(list, allocator)
		} else {
			error_destroy(&err4, allocator)
		}
		testing.expect_value(t, state.live, 0)

		subs, err5 := list_subtitles(&client, {urls = URLS[:]}, allocator)
		if err5 == nil {
			subtitles_destroy(&subs, allocator)
		} else {
			error_destroy(&err5, allocator)
		}
		testing.expect_value(t, state.live, 0)
	}
	testing.expect(t, no_temp_files_left(&s))
}

@(test)
test_client_flows_with_explicit_heap_allocator :: proc(t: ^testing.T) {
	heap := runtime.heap_allocator()
	s := Script {
		version_text = "1.2.3\n",
		metadata     = `{"_type":"playlist","id":"p","entries":[{"id":"a","title":"A","formats":[{"format_id":"1"}]}]}` + "\n",
		paths        = {"/dl/a.mp4"},
		info_lines   = {`{"id":"a","title":"A","filepath":"/dl/a.mp4"}`},
		stderr       = "ERROR: [example] b: Private\nERROR: other\n",
		extractors   = "A\nB\n",
		subs         = "[info] Available subtitles for v1:\nLanguage Name    Formats\nen       English vtt, srt\n",
	}
	defer script_destroy(&s)
	client := Client {
		runner      = script_runner,
		runner_data = &s,
	}

	v, v_err := version(&client, heap)
	testing.expect(t, v_err == nil)
	delete(v, heap)
	list, l_err := list_extractors(&client, false, heap)
	testing.expect(t, l_err == nil)
	extractors_destroy(list, heap)
	subs, s_err := list_subtitles(&client, {urls = URLS[:]}, heap)
	testing.expect(t, s_err == nil)
	subtitles_destroy(&subs, heap)

	// A failing exit code with partial results still succeeds.
	s.exit_code = 1
	c, err := download(&client, {urls = URLS[:], download_path = "/dl"}, heap)
	testing.expect(t, err == nil)
	video_collection_destroy(&c, heap)
	m, m_err := fetch_metadata(&client, {urls = URLS[:]}, heap)
	testing.expect(t, m_err == nil)
	video_collection_destroy(&m, heap)
	files, f_err := download_files(&client, {urls = URLS[:], download_path = "/dl"}, heap)
	testing.expect(t, f_err == nil)
	download_result_destroy(&files, heap)

	// Without any result the error owns a copy of stderr.
	s.paths = nil
	s.info_lines = nil
	_, bad := download(&client, {urls = URLS[:], download_path = "/dl"}, heap)
	testing.expect(t, bad != nil)
	error_destroy(&bad, heap)
	_, bad_version := version(&client, heap)
	testing.expect(t, bad_version != nil)
	error_destroy(&bad_version, heap)
}
