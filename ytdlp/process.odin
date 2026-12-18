package ytdlp

import "base:runtime"
import "core:time"

// Which output stream a line came from.
Stream :: enum {
	Stdout,
	Stderr,
}

// Called once per output line, on the thread that called the runner.
Line_Proc :: #type proc(data: rawptr, stream: Stream, line: string)

// Everything a runner needs to start one process.
Run_Spec :: struct {
	// Program and arguments. `argv[0]` is the executable.
	argv:         []string,
	// 0 means no limit.
	timeout:      time.Duration,
	cancel_flag:  ^bool,
	on_line:      Line_Proc,
	on_line_data: rawptr,
	// Keep standard output in `Run_Result.stdout`. If false, output is only
	// delivered to `on_line`.
	capture_stdout: bool,
}

// Result of a finished process. Release it with `run_result_destroy`.
Run_Result :: struct {
	exit_code: int,
	stdout:    []byte,
	stderr:    []byte,
}

/*
Starts a process and waits for it.

A custom runner can be placed in `Client.runner` to mock or replace the
execution of `yt-dlp`. It must deliver every output line to `spec.on_line`
if that is set, and return `Timeout` or `Cancelled` errors itself when it
supports them.
*/
Runner_Proc :: #type proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error)

// Releases a `Run_Result`.
run_result_destroy :: proc(r: ^Run_Result, allocator := context.allocator) {
	delete(r.stdout, allocator)
	delete(r.stderr, allocator)
	r^ = {}
}

// Placeholder until the real runner is written.
default_runner :: proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error) {
	return {}, Executable_Not_Found{searched = "runner not implemented"}
}
