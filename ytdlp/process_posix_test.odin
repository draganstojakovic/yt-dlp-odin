#+build linux, darwin, freebsd, openbsd, netbsd
package ytdlp

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

// Real process tests. They use small standard Unix tools and a throw-away
// script that stands in for yt-dlp. Nothing here touches the network.

@(private = "file")
tool :: proc(name: string) -> string {
	path, found, _ := find_executable(name, context.temp_allocator)
	if !found {
		return name
	}
	return path
}

@(private = "file")
Lines :: struct {
	items: [dynamic]string,
	which: [dynamic]Stream,
}

@(private = "file")
lines_destroy :: proc(l: ^Lines) {
	for s in l.items {
		delete(s)
	}
	delete(l.items)
	delete(l.which)
}

@(private = "file")
on_line :: proc(data: rawptr, stream: Stream, line: string) {
	l := (^Lines)(data)
	append(&l.items, strings.clone(line))
	append(&l.which, stream)
}

@(test)
test_run_captures_stdout_and_exit_code :: proc(t: ^testing.T) {
	argv := [?]string {tool("printf"), "hello %s", "world"}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, result.exit_code, 0)
	testing.expect_value(t, string(result.stdout), "hello world")
	testing.expect_value(t, len(result.stderr), 0)
}

@(test)
test_run_reports_failure_and_stderr :: proc(t: ^testing.T) {
	argv := [?]string {tool("ls"), "/definitely/not/here/ytdlp-test"}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect(t, result.exit_code != 0)
	testing.expect(t, len(result.stderr) > 0)
	testing.expect_value(t, len(result.stdout), 0)

	argv2 := [?]string {tool("false")}
	result2, err2 := process_run(nil, Run_Spec {argv = argv2[:]}, context.allocator)
	defer run_result_destroy(&result2)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, result2.exit_code, 1)
}

@(test)
test_run_program_not_found :: proc(t: ^testing.T) {
	argv := [?]string {"/definitely/not/here/program"}
	result, err := process_run(nil, Run_Spec {argv = argv[:]}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err != nil)
	_, not_found := err.(Executable_Not_Found)
	_, start_failed := err.(Process_Start_Failed)
	testing.expect(t, not_found || start_failed)
}

@(test)
test_run_rejects_empty_and_nul_argv :: proc(t: ^testing.T) {
	_, err := process_run(nil, Run_Spec {}, context.allocator)
	testing.expect(t, err != nil)
	bad := [?]string {tool("echo"), "a\x00b"}
	_, err2 := process_run(nil, Run_Spec {argv = bad[:]}, context.allocator)
	_, is_arg := err2.(Invalid_Argument)
	testing.expect(t, is_arg)
}

@(test)
test_run_large_stdout_does_not_deadlock :: proc(t: ^testing.T) {
	argv := [?]string {tool("seq"), "1", "400000"}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true, timeout = 30 * time.Second}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, result.exit_code, 0)
	testing.expect(t, len(result.stdout) > 2_000_000)
	testing.expect(t, strings.has_suffix(string(result.stdout), "\n400000\n"))
}

@(test)
test_run_large_stderr_does_not_deadlock :: proc(t: ^testing.T) {
	argv := make([dynamic]string, context.temp_allocator)
	append(&argv, tool("ls"))
	for i in 0 ..< 20000 {
		append(&argv, fmt.tprintf("/definitely/not/here/%05d", i))
	}
	result, err := process_run(nil, Run_Spec {argv = argv[:], timeout = 30 * time.Second}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect(t, result.exit_code != 0)
	testing.expect(t, len(result.stderr) > 1_000_000)
	// The tail is what is kept.
	testing.expect(t, strings.contains(string(result.stderr), "19999"))
}

@(test)
test_run_both_streams_large :: proc(t: ^testing.T) {
	// A fixed workload that writes well over a pipe buffer to both streams,
	// interleaved. It must not depend on what the host file system contains.
	dir, dir_err := os.make_directory_temp("", "ytdlp-test-*", context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil {
		return
	}
	defer delete(dir)
	defer os.remove_all(dir)

	script := "#!/bin/sh\ni=0\nwhile [ $i -lt 4000 ]; do\n" +
		"printf 'out %05d 0123456789012345678901234567890123456789\\n' $i\n" +
		"printf 'err %05d 0123456789012345678901234567890123456789\\n' $i >&2\n" +
		"i=$((i+1))\ndone\n"
	path, ok := write_fake(dir, script)
	defer delete(path)
	testing.expect(t, ok)
	if !ok {
		return
	}

	argv := [?]string {path}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true, timeout = 30 * time.Second}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, result.exit_code, 0)
	testing.expect(t, len(result.stdout) > 65536)
	testing.expect(t, len(result.stderr) > 65536)
	testing.expect(t, strings.has_suffix(string(result.stdout), "out 03999 0123456789012345678901234567890123456789\n"))
	testing.expect(t, strings.has_suffix(string(result.stderr), "err 03999 0123456789012345678901234567890123456789\n"))
}

@(test)
test_run_streams_lines_and_strips_cr :: proc(t: ^testing.T) {
	argv := [?]string {tool("printf"), "one\\r\\ntwo\\n\\nthree"}
	l: Lines
	defer lines_destroy(&l)
	result, err := process_run(nil, Run_Spec {argv = argv[:], on_line = on_line, on_line_data = &l}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect(t, slice.equal(l.items[:], []string {"one", "two", "", "three"}))
	for s in l.which {
		testing.expect(t, s == .Stdout)
	}
	// Streaming only: nothing is captured unless asked for.
	testing.expect_value(t, len(result.stdout), 0)
}

@(test)
test_run_streams_stderr_lines :: proc(t: ^testing.T) {
	argv := [?]string {tool("ls"), "/definitely/not/here/ytdlp-test"}
	l: Lines
	defer lines_destroy(&l)
	result, err := process_run(nil, Run_Spec {argv = argv[:], on_line = on_line, on_line_data = &l}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect(t, len(l.items) >= 1)
	testing.expect(t, l.which[0] == .Stderr)
}

@(test)
test_run_truncates_overlong_lines :: proc(t: ^testing.T) {
	argv := [?]string {tool("head"), "-c", "3000000", "/dev/zero"}
	l: Lines
	defer lines_destroy(&l)
	result, err := process_run(nil, Run_Spec {argv = argv[:], on_line = on_line, on_line_data = &l, timeout = 30 * time.Second}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(l.items), 1)
	if len(l.items) == 1 {
		testing.expect_value(t, len(l.items[0]), MAX_LINE_LENGTH)
	}
}

@(test)
test_run_capture_limit :: proc(t: ^testing.T) {
	argv := [?]string {tool("seq"), "1", "100000"}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true, max_capture = 1000}, context.allocator)
	defer run_result_destroy(&result)
	testing.expect(t, err != nil)
	testing.expect_value(t, len(result.stdout), 0)
}

@(test)
test_run_timeout_kills_and_reaps :: proc(t: ^testing.T) {
	argv := [?]string {tool("sleep"), "30"}
	pid := 0
	start := time.tick_now()
	result, err := process_run(nil, Run_Spec {argv = argv[:], timeout = 200 * time.Millisecond, started_pid = &pid}, context.allocator)
	defer run_result_destroy(&result)
	_, is_timeout := err.(Timeout)
	testing.expect(t, is_timeout)
	testing.expect(t, time.tick_since(start) < 10 * time.Second)
	testing.expect(t, pid > 0)
	when ODIN_OS == .Linux {
		// A reaped child leaves no /proc entry, a zombie would.
		testing.expect(t, !os.exists(fmt.tprintf("/proc/%d", pid)))
	}
}

@(test)
test_run_cancel_flag :: proc(t: ^testing.T) {
	argv := [?]string {tool("sleep"), "30"}
	cancel := true
	pid := 0
	start := time.tick_now()
	result, err := process_run(nil, Run_Spec {argv = argv[:], cancel_flag = &cancel, started_pid = &pid}, context.allocator)
	defer run_result_destroy(&result)
	_, is_cancelled := err.(Cancelled)
	testing.expect(t, is_cancelled)
	testing.expect(t, time.tick_since(start) < 10 * time.Second)
	when ODIN_OS == .Linux {
		testing.expect(t, !os.exists(fmt.tprintf("/proc/%d", pid)))
	}
}

@(test)
test_run_output_after_exit_is_not_lost :: proc(t: ^testing.T) {
	// The child exits right after writing. The data must still arrive.
	for _ in 0 ..< 20 {
		argv := [?]string {tool("printf"), "tail-data"}
		result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true}, context.allocator)
		testing.expect(t, err == nil)
		testing.expect_value(t, string(result.stdout), "tail-data")
		run_result_destroy(&result)
	}
}

// Writes an executable script that stands in for yt-dlp.
@(private = "file")
write_fake :: proc(dir: string, body: string) -> (path: string, ok: bool) {
	path = fmt.aprintf("%s/fake-ytdlp", dir)
	if write_err := os.write_entire_file(path, body); write_err != nil {
		return path, false
	}
	if chmod_err := os.chmod(path, {.Read_User, .Write_User, .Execute_User}); chmod_err != nil {
		return path, false
	}
	return path, true
}

@(test)
test_fake_executable_end_to_end :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "ytdlp-test-*", context.allocator)
	testing.expect(t, dir_err == nil)
	if dir_err != nil {
		return
	}
	defer delete(dir)
	defer os.remove_all(dir)

	script := "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done\nprintf 'problem\\n' >&2\nexit 3\n"
	path, ok := write_fake(dir, script)
	defer delete(path)
	testing.expect(t, ok)
	if !ok {
		return
	}

	client := Client {bin_path = path}
	result, err := run_ytdlp(&client, {"--ignore-config", "--", "https://example.com/v"}, true, nil, nil)
	defer run_result_destroy(&result)
	testing.expect(t, err == nil)
	testing.expect_value(t, result.exit_code, 3)
	testing.expect_value(t, string(result.stdout), "--ignore-config\n--\nhttps://example.com/v\n")
	testing.expect_value(t, string(result.stderr), "problem\n")
}

@(test)
test_fake_executable_through_path_lookup :: proc(t: ^testing.T) {
	// A bare name goes through find_executable, which uses PATH.
	path, found, _ := find_executable("sh")
	defer delete(path)
	testing.expect(t, found)
	testing.expect(t, strings.has_suffix(path, "/sh"))
}

@(test)
test_run_with_explicit_heap_allocator :: proc(t: ^testing.T) {
	heap := runtime.heap_allocator()
	l: Lines
	defer lines_destroy(&l)
	argv := [?]string {tool("seq"), "1", "50000"}
	result, err := process_run(nil, Run_Spec {argv = argv[:], capture_stdout = true, on_line = on_line, on_line_data = &l}, heap)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(l.items), 50000)
	run_result_destroy(&result, heap)

	// The failure paths free their buffers as well.
	slow := [?]string {tool("sleep"), "30"}
	_, err2 := process_run(nil, Run_Spec {argv = slow[:], timeout = 100 * time.Millisecond}, heap)
	testing.expect(t, err2 != nil)
	small := [?]string {tool("seq"), "1", "100000"}
	_, err3 := process_run(nil, Run_Spec {argv = small[:], capture_stdout = true, max_capture = 100}, heap)
	testing.expect(t, err3 != nil)
}
