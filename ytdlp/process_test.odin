package ytdlp

import "base:runtime"
import "core:slice"
import "core:strings"
import "core:testing"

// A runner that records what it was given and replies with canned output.
@(private = "file")
Mock :: struct {
	calls:       int,
	last_argv:   [dynamic]string,
	stdout:      string,
	stderr:      string,
	exit_code:   int,
	fail_with:   Error,
	feed_lines:  []string,
	saw_capture: bool,
}

@(private = "file")
mock_destroy :: proc(m: ^Mock) {
	for arg in m.last_argv {
		delete(arg)
	}
	delete(m.last_argv)
}

@(private = "file")
mock_runner :: proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error) {
	m := (^Mock)(data)
	m.calls += 1
	for arg in m.last_argv {
		delete(arg)
	}
	clear(&m.last_argv)
	for arg in spec.argv {
		append(&m.last_argv, strings.clone(arg))
	}
	m.saw_capture = spec.capture_stdout
	if m.fail_with != nil {
		return {}, m.fail_with
	}
	if spec.on_line != nil {
		for line in m.feed_lines {
			spec.on_line(spec.on_line_data, .Stdout, line)
		}
	}
	return Run_Result {
			exit_code = m.exit_code,
			stdout = slice.clone(transmute([]byte)m.stdout, allocator),
			stderr = slice.clone(transmute([]byte)m.stderr, allocator),
		},
		nil
}

@(test)
test_build_command_unresolved :: proc(t: ^testing.T) {
	args := [?]string {"--version"}
	cmd, err := build_command(Client {}, args[:], false)
	defer argv_destroy(cmd)
	testing.expect(t, err == nil)
	testing.expect(t, slice.equal(cmd[:], []string {"yt-dlp", "--version"}))

	cmd2, err2 := build_command(Client {bin_path = "/opt/yt dlp/bin/yt-dlp"}, args[:], false)
	defer argv_destroy(cmd2)
	testing.expect(t, err2 == nil)
	testing.expect(t, slice.equal(cmd2[:], []string {"/opt/yt dlp/bin/yt-dlp", "--version"}))
}

@(test)
test_build_command_with_python :: proc(t: ^testing.T) {
	args := [?]string {"--version"}
	cmd, err := build_command(Client {python_path = "python3"}, args[:], false)
	defer argv_destroy(cmd)
	testing.expect(t, err == nil)
	testing.expect(t, slice.equal(cmd[:], []string {"python3", "-m", "yt_dlp", "--version"}))

	cmd2, err2 := build_command(Client {python_path = "python3", bin_path = "/x/yt-dlp"}, args[:], false)
	defer argv_destroy(cmd2)
	testing.expect(t, err2 == nil)
	testing.expect(t, slice.equal(cmd2[:], []string {"python3", "/x/yt-dlp", "--version"}))
}

@(test)
test_build_command_rejects_bad_paths :: proc(t: ^testing.T) {
	args := [?]string {"--version"}
	bad := [?]Client {
		{bin_path = "yt\x00dlp"},
		{python_path = "py\x00"},
		{bin_path = "a\nb"},
	}
	for client, i in bad {
		cmd, err := build_command(client, args[:], false)
		_, is_path := err.(Invalid_Path)
		testing.expectf(t, is_path, "case %d", i)
		testing.expect_value(t, len(cmd), 0)
		argv_destroy(cmd)
	}
}

@(test)
test_missing_binary_is_reported :: proc(t: ^testing.T) {
	client := Client {bin_path = "/definitely/not/here/yt-dlp-missing"}
	result, err := run_ytdlp(&client, {"--version"}, true, nil, nil)
	defer run_result_destroy(&result)
	_, missing := err.(Executable_Not_Found)
	testing.expect(t, missing)

	client2 := Client {python_path = "/definitely/not/here/python-missing"}
	result2, err2 := run_ytdlp(&client2, {"--version"}, true, nil, nil)
	defer run_result_destroy(&result2)
	_, missing2 := err2.(Executable_Not_Found)
	testing.expect(t, missing2)
}

@(test)
test_find_executable_edge_cases :: proc(t: ^testing.T) {
	path, found, err := find_executable("")
	testing.expect(t, !found && path == "" && err == nil)
	path2, found2, _ := find_executable("a\x00b")
	testing.expect(t, !found2 && path2 == "")
	path3, found3, _ := find_executable("surely-no-program-with-this-name-xyz")
	testing.expect(t, !found3 && path3 == "")
	path4, found4, _ := find_executable("/surely/not/a/path/xyz")
	testing.expect(t, !found4 && path4 == "")
}

@(test)
test_mock_runner_receives_command_and_returns_output :: proc(t: ^testing.T) {
	mock := Mock {
		stdout    = "2026.01.01\n",
		stderr    = "warn\n",
		exit_code = 0,
	}
	defer mock_destroy(&mock)
	client := Client {runner = mock_runner, runner_data = &mock, bin_path = "/fake/yt-dlp"}
	result, err := run_ytdlp(&client, {"--version"}, true, nil, nil)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, mock.calls, 1)
	testing.expect(t, mock.saw_capture)
	testing.expect(t, slice.equal(mock.last_argv[:], []string {"/fake/yt-dlp", "--version"}))
	testing.expect_value(t, string(result.stdout), "2026.01.01\n")
	testing.expect_value(t, string(result.stderr), "warn\n")
}

@(test)
test_mock_runner_error_and_exit_code_passthrough :: proc(t: ^testing.T) {
	mock := Mock {exit_code = 3, stderr = "ERROR: boom"}
	defer mock_destroy(&mock)
	client := Client {runner = mock_runner, runner_data = &mock}
	result, err := run_ytdlp(&client, {"-x"}, false, nil, nil)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, result.exit_code, 3)

	mock.fail_with = Timeout {}
	_, err2 := run_ytdlp(&client, {"-x"}, false, nil, nil)
	_, is_timeout := err2.(Timeout)
	testing.expect(t, is_timeout)
}

@(private = "file")
Collector :: struct {
	lines: [dynamic]string,
}

@(private = "file")
collect_line :: proc(data: rawptr, stream: Stream, line: string) {
	c := (^Collector)(data)
	append(&c.lines, strings.clone(line))
}

@(test)
test_mock_runner_streams_lines :: proc(t: ^testing.T) {
	mock := Mock {feed_lines = {"a", "b", "c"}}
	defer mock_destroy(&mock)
	client := Client {runner = mock_runner, runner_data = &mock}
	c: Collector
	defer {
		for line in c.lines {
			delete(line)
		}
		delete(c.lines)
	}
	result, err := run_ytdlp(&client, {"--x"}, false, collect_line, &c)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect(t, slice.equal(c.lines[:], []string {"a", "b", "c"}))
}

@(test)
test_stderr_excerpt :: proc(t: ^testing.T) {
	short, err := stderr_excerpt(transmute([]byte)string("ERROR: nope \n\n"))
	defer delete(short)
	testing.expect(t, err == nil)
	testing.expect_value(t, short, "ERROR: nope")

	big := strings.repeat("é", STDERR_EXCERPT_MAX, context.temp_allocator)
	cut, err2 := stderr_excerpt(transmute([]byte)big)
	defer delete(cut)
	testing.expect(t, err2 == nil)
	testing.expect(t, len(cut) <= STDERR_EXCERPT_MAX)
	// The cut must not split a two byte character.
	testing.expect(t, len(cut) % 2 == 0)

	empty, err3 := stderr_excerpt(nil)
	defer delete(empty)
	testing.expect(t, err3 == nil)
	testing.expect_value(t, empty, "")
}

@(test)
test_error_destroy_and_string :: proc(t: ^testing.T) {
	excerpt, _ := stderr_excerpt(transmute([]byte)string("ERROR: x"))
	err: Error = Process_Failed {exit_code = 1, stderr = excerpt}
	text := error_string(err)
	defer delete(text)
	testing.expect(t, strings.contains(text, "exit code 1"))
	testing.expect(t, strings.contains(text, "ERROR: x"))
	error_destroy(&err)
	testing.expect(t, err == nil)

	// Errors without owned data are fine to destroy as well.
	other: Error = Cancelled {}
	error_destroy(&other)
	testing.expect(t, other == nil)
	error_destroy(nil)
}
