package ytdlp

import "base:intrinsics"
import "base:runtime"
import "core:bytes"
import "core:mem"
import "core:os"
import "core:strings"
import "core:time"

// Which output stream a line came from.
Stream :: enum {
	Stdout,
	Stderr,
}

// Called once per output line, on the thread that called the runner.
// The line is only valid during the call. A trailing `\r` is removed.
Line_Proc :: #type proc(data: rawptr, stream: Stream, line: string)

// Everything a runner needs to start one process.
Run_Spec :: struct {
	// Program and arguments. `argv[0]` is the executable.
	argv:           []string,
	// 0 means no limit.
	timeout:        time.Duration,
	// Polled while the process runs. Set to true to cancel.
	cancel_flag:    ^bool,
	// Optional. Receives every line of both streams.
	on_line:        Line_Proc,
	on_line_data:   rawptr,
	// Keep standard output in `Run_Result.stdout`. If false, standard output
	// is only delivered to `on_line`.
	capture_stdout: bool,
	// Limit for captured standard output in bytes. 0 means `DEFAULT_MAX_CAPTURE`.
	max_capture:    int,
	// Optional. Receives the process id as soon as the process started.
	started_pid:    ^int,
}

// Result of a finished process. Release it with `run_result_destroy`.
Run_Result :: struct {
	exit_code: int,
	// Empty unless `Run_Spec.capture_stdout` was set.
	stdout:    []byte,
	// The last `STDERR_CAPTURE_MAX` bytes of standard error.
	stderr:    []byte,
}

/*
Starts a process and waits for it.

A custom runner can be placed in `Client.runner` to mock or replace the
execution of `yt-dlp`. It receives the full command line in `spec.argv`, must
deliver every output line to `spec.on_line` if that is set, and should return
`Timeout` or `Cancelled` if it supports them. A non-zero exit code is not an
error at this level. It is part of the result.
*/
Runner_Proc :: #type proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error)

// Default limit of captured standard output: 1 GiB.
DEFAULT_MAX_CAPTURE :: 1 << 30

// Number of standard error bytes kept per run.
STDERR_CAPTURE_MAX :: 4 << 20

// Longest line that is delivered whole. Longer lines are cut.
MAX_LINE_LENGTH :: 1 << 20

// Pause between polls when nothing is happening.
@(private)
POLL_INTERVAL :: 2 * time.Millisecond

// Releases a `Run_Result`.
run_result_destroy :: proc(r: ^Run_Result, allocator := context.allocator) {
	delete(r.stdout, allocator)
	delete(r.stderr, allocator)
	r^ = {}
}

/*
Returns the last `STDERR_EXCERPT_MAX` bytes of `stderr` as an owned string.

Trailing whitespace is dropped and a cut inside a UTF-8 sequence is moved
forward. The result is owned by the caller.
*/
@(require_results)
stderr_excerpt :: proc(stderr: []byte, allocator := context.allocator) -> (string, mem.Allocator_Error) {
	text := strings.trim_right_space(string(stderr))
	if len(text) > STDERR_EXCERPT_MAX {
		text = text[len(text) - STDERR_EXCERPT_MAX:]
		for len(text) > 0 && (text[0] & 0xC0) == 0x80 {
			text = text[1:]
		}
	}
	return strings.clone(text, allocator)
}

// ---------------------------------------------------------------------------
// Binary lookup
// ---------------------------------------------------------------------------

@(private)
is_path_like :: proc(name: string) -> bool {
	when ODIN_OS == .Windows {
		return strings.contains_any(name, "/\\")
	} else {
		return strings.contains_rune(name, '/')
	}
}

// Reports whether `path` names a regular file that can be executed.
@(private)
is_executable_file :: proc(path: string, scratch: runtime.Allocator) -> bool {
	info, err := os.stat(path, scratch)
	if err != nil {
		return false
	}
	defer os.file_info_delete(info, scratch)
	if info.type != .Regular {
		return false
	}
	when ODIN_OS == .Windows {
		return true
	} else {
		return info.mode & os.Permissions_Execute_All != {}
	}
}

/*
Finds an executable.

A name that contains a path separator is used as given. Anything else is
searched in the directories of `PATH`, in order. Empty `PATH` entries (which
mean "current directory") are skipped on purpose. On Windows `.exe` is added
when the name has no extension, so `yt-dlp` finds `yt-dlp.exe`.

No shell expansion is done. The result is owned by the caller.
*/
@(require_results)
find_executable :: proc(name: string, allocator := context.allocator) -> (path: string, found: bool, err: mem.Allocator_Error) {
	if len(name) == 0 || contains_nul(name) {
		return
	}
	// Everything temporary lives in this arena and goes away on return.
	arena: mem.Dynamic_Arena
	mem.dynamic_arena_init(&arena, allocator, allocator, 4096)
	defer mem.dynamic_arena_destroy(&arena)
	scratch := mem.dynamic_arena_allocator(&arena)

	candidates: [2]string
	count := 1
	candidates[0] = name
	when ODIN_OS == .Windows {
		lowered := strings.to_lower(name, scratch) or_return
		if !strings.has_suffix(lowered, ".exe") {
			candidates[0] = strings.concatenate({name, ".exe"}, scratch) or_return
			candidates[1] = name
			count = 2
		}
	}
	if is_path_like(name) {
		for i in 0 ..< count {
			if is_executable_file(candidates[i], scratch) {
				return strings.clone(candidates[i], allocator), true, nil
			}
		}
		return
	}
	value, has_path := os.lookup_env("PATH", scratch)
	if !has_path || len(value) == 0 {
		return
	}
	dirs, split_err := os.split_path_list(value, scratch)
	if split_err != nil {
		return
	}
	for dir in dirs {
		dir_clean := strings.trim(dir, "\"")
		if len(dir_clean) == 0 {
			continue
		}
		for i in 0 ..< count {
			full, join_err := os.join_path({dir_clean, candidates[i]}, scratch)
			if join_err != nil {
				continue
			}
			if is_executable_file(full, scratch) {
				return strings.clone(full, allocator), true, nil
			}
		}
	}
	return
}

/*
Builds the full command line: the program (and Python, if configured) followed
by `args`.

With `resolve` set, the program is looked up and `Executable_Not_Found` is
returned if it is missing. Without it the configured name is used as is, which
is what a custom `Runner_Proc` receives.

The result is owned by the caller. Release it with `argv_destroy`.
*/
@(require_results)
build_command :: proc(client: Client, args: []string, resolve: bool, allocator := context.allocator) -> (cmd: [dynamic]string, err: Error) {
	cmd = make([dynamic]string, 0, len(args) + 4, allocator) or_return
	if err = fill_command(&cmd, client, args, resolve); err != nil {
		argv_destroy(cmd)
		cmd = nil
	}
	return
}

@(private, require_results)
fill_command :: proc(cmd: ^[dynamic]string, client: Client, args: []string, resolve: bool) -> Error {
	if len(client.bin_path) > 0 {
		validate_path("bin_path", client.bin_path) or_return
	}
	if len(client.python_path) > 0 {
		validate_path("python_path", client.python_path) or_return
	}
	if len(client.python_path) > 0 {
		argv_add_program(cmd, client.python_path, "python_path", resolve) or_return
		if len(client.bin_path) > 0 {
			argv_add(cmd, client.bin_path) or_return
		} else {
			argv_add(cmd, "-m") or_return
			argv_add(cmd, "yt_dlp") or_return
		}
	} else if len(client.bin_path) > 0 {
		argv_add_program(cmd, client.bin_path, "bin_path", resolve) or_return
	} else {
		argv_add_program(cmd, "yt-dlp", "yt-dlp", resolve) or_return
	}
	for arg in args {
		argv_add(cmd, arg) or_return
	}
	return nil
}

@(private, require_results)
argv_add_program :: proc(cmd: ^[dynamic]string, name: string, label: string, resolve: bool) -> Error {
	if !resolve {
		return argv_add(cmd, name)
	}
	path, found, alloc_err := find_executable(name, cmd.allocator)
	if alloc_err != nil {
		return alloc_err
	}
	if !found {
		return Executable_Not_Found{searched = label}
	}
	if _, append_err := append(cmd, path); append_err != nil {
		delete(path, cmd.allocator)
		return append_err
	}
	return nil
}

// ---------------------------------------------------------------------------
// Process runner
// ---------------------------------------------------------------------------

@(private)
Pump :: struct {
	file:     ^os.File,
	stream:   Stream,
	eof:      bool,
	skipping: bool,
	partial:  [dynamic]byte,
	// Captured bytes, or nil if this stream is not captured.
	capture:  ^[dynamic]byte,
	// Capture limit. For standard error the oldest bytes are dropped,
	// otherwise exceeding the limit is an error.
	limit:    int,
	keep_tail: bool,
}

@(private)
pump_deliver :: proc(p: ^Pump, spec: Run_Spec, line: []byte) {
	line := line
	if n := len(line); n > 0 && line[n - 1] == '\r' {
		line = line[:n - 1]
	}
	spec.on_line(spec.on_line_data, p.stream, string(line))
}

@(private, require_results)
pump_split_lines :: proc(p: ^Pump, spec: Run_Spec, chunk: []byte) -> mem.Allocator_Error {
	rest := chunk
	for len(rest) > 0 {
		nl := bytes.index_byte(rest, '\n')
		if nl < 0 {
			return pump_append_partial(p, rest)
		}
		piece := rest[:nl]
		rest = rest[nl + 1:]
		if len(p.partial) == 0 && !p.skipping {
			pump_deliver(p, spec, piece)
		} else {
			pump_append_partial(p, piece) or_return
			pump_deliver(p, spec, p.partial[:])
			clear(&p.partial)
			p.skipping = false
		}
	}
	return nil
}

@(private, require_results)
pump_append_partial :: proc(p: ^Pump, piece: []byte) -> mem.Allocator_Error {
	if p.skipping {
		return nil
	}
	room := MAX_LINE_LENGTH - len(p.partial)
	if len(piece) > room {
		append(&p.partial, ..piece[:room]) or_return
		p.skipping = true
		return nil
	}
	_, err := append(&p.partial, ..piece)
	return err
}

@(private, require_results)
pump_capture :: proc(p: ^Pump, chunk: []byte) -> mem.Allocator_Error {
	if p.capture == nil {
		return nil
	}
	if p.keep_tail {
		if len(chunk) >= p.limit {
			clear(p.capture)
			_, err := append(p.capture, ..chunk[len(chunk) - p.limit:])
			return err
		}
		if over := len(p.capture) + len(chunk) - p.limit; over > 0 {
			remove_range(p.capture, 0, over)
		}
	} else if len(p.capture) + len(chunk) > p.limit {
		return .Out_Of_Memory
	}
	_, err := append(p.capture, ..chunk)
	return err
}

// Reads what is available without blocking. Returns whether bytes arrived.
@(private, require_results)
pump_read :: proc(p: ^Pump, spec: Run_Spec, buf: []byte, max_rounds: int) -> (got: bool, err: mem.Allocator_Error) {
	for _ in 0 ..< max_rounds {
		if p.eof {
			return
		}
		available, probe_err := os.pipe_has_data(p.file)
		if probe_err != nil {
			// A closed write end shows up as an error. Nothing more will come.
			p.eof = true
			return
		}
		if !available {
			return
		}
		n, read_err := os.read(p.file, buf)
		if n > 0 {
			got = true
			chunk := buf[:n]
			pump_capture(p, chunk) or_return
			if spec.on_line != nil {
				pump_split_lines(p, spec, chunk) or_return
			}
		}
		if read_err != nil || n == 0 {
			p.eof = true
			return
		}
	}
	return
}

// Delivers a last line that had no trailing newline.
@(private)
pump_finish :: proc(p: ^Pump, spec: Run_Spec) {
	if spec.on_line != nil && len(p.partial) > 0 {
		pump_deliver(p, spec, p.partial[:])
	}
	clear(&p.partial)
}

@(private)
kill_and_reap :: proc(process: os.Process) {
	_ = os.process_kill(process)
	_, _ = os.process_wait(process)
}

/*
The built-in runner. Starts `spec.argv` directly, without a shell, and polls
both output pipes so that neither can fill up and block the child.

Callbacks run on the calling thread. On timeout or cancellation the process is
killed and reaped, so no zombie remains. Only the direct child is killed. A
program that the child started on its own may keep running.
*/
process_run :: proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (result: Run_Result, err: Error) {
	if len(spec.argv) == 0 {
		return {}, Invalid_Argument{name = "argv", reason = "empty"}
	}
	for arg in spec.argv {
		if contains_nul(arg) {
			return {}, Invalid_Argument{name = "argv", reason = "contains NUL"}
		}
	}

	out_r, out_w, out_err := os.pipe()
	if out_err != nil {
		return {}, File_Error{operation = "create stdout pipe", cause = out_err}
	}
	err_r, err_w, err_err := os.pipe()
	if err_err != nil {
		_ = os.close(out_r)
		_ = os.close(out_w)
		return {}, File_Error{operation = "create stderr pipe", cause = err_err}
	}

	process, start_err := os.process_start(os.Process_Desc{command = spec.argv, stdout = out_w, stderr = err_w})
	// The child has its own copies. Closing ours is what makes EOF visible.
	_ = os.close(out_w)
	_ = os.close(err_w)
	if start_err != nil {
		_ = os.close(out_r)
		_ = os.close(err_r)
		if start_err == os.General_Error.Not_Exist {
			return {}, Executable_Not_Found{searched = "program"}
		}
		return {}, Process_Start_Failed{cause = start_err}
	}
	if spec.started_pid != nil {
		spec.started_pid^ = process.pid
	}

	stdout_buf := make([dynamic]byte, 0, 0, allocator)
	stderr_buf := make([dynamic]byte, 0, 0, allocator)
	limit := spec.max_capture if spec.max_capture > 0 else DEFAULT_MAX_CAPTURE
	out_pump := Pump {file = out_r, stream = .Stdout, limit = limit, partial = make([dynamic]byte, 0, 0, allocator)}
	err_pump := Pump {file = err_r, stream = .Stderr, limit = STDERR_CAPTURE_MAX, keep_tail = true, partial = make([dynamic]byte, 0, 0, allocator)}
	if spec.capture_stdout {
		out_pump.capture = &stdout_buf
	}
	err_pump.capture = &stderr_buf

	exit_code := 0
	buf := make([]byte, 64 * 1024, allocator)
	if buf == nil {
		kill_and_reap(process)
		err = mem.Allocator_Error.Out_Of_Memory
	}
	start := time.tick_now()
	for err == nil {
		got_out, out_alloc := pump_read(&out_pump, spec, buf, 16)
		got_err, err_alloc := pump_read(&err_pump, spec, buf, 16)
		if out_alloc != nil || err_alloc != nil {
			kill_and_reap(process)
			err = out_alloc if out_alloc != nil else err_alloc
			break
		}
		if spec.cancel_flag != nil && intrinsics.atomic_load_explicit(spec.cancel_flag, .Relaxed) {
			kill_and_reap(process)
			err = Cancelled{}
			break
		}
		if spec.timeout > 0 && time.tick_since(start) >= spec.timeout {
			kill_and_reap(process)
			err = Timeout{limit = spec.timeout}
			break
		}
		state, wait_err := os.process_wait(process, 0)
		if wait_err == nil {
			// Exited. Whatever the child wrote is in the pipes now.
			exit_code = state.exit_code
			// The pipes hold at most what the child wrote before it exited.
			// A bound keeps a grandchild that still writes from holding us.
			for _ in 0 ..< 16 {
				if out_pump.eof && err_pump.eof {
					break
				}
				more_out, a1 := pump_read(&out_pump, spec, buf, 256)
				more_err, a2 := pump_read(&err_pump, spec, buf, 256)
				if a1 != nil || a2 != nil {
					err = a1 if a1 != nil else a2
					break
				}
				if !more_out && !more_err {
					break
				}
			}
			break
		}
		if wait_err != os.General_Error.Timeout {
			kill_and_reap(process)
			err = Process_Start_Failed{cause = wait_err}
			break
		}
		if !got_out && !got_err {
			time.sleep(POLL_INTERVAL)
		}
	}

	if err == nil {
		pump_finish(&out_pump, spec)
		pump_finish(&err_pump, spec)
	}
	_ = os.close(out_r)
	_ = os.close(err_r)
	delete(buf, allocator)
	delete(out_pump.partial)
	delete(err_pump.partial)
	if err != nil {
		delete(stdout_buf)
		delete(stderr_buf)
		return {}, err
	}
	return Run_Result{exit_code = exit_code, stdout = stdout_buf[:], stderr = stderr_buf[:]}, nil
}

/*
The runner used when `Client.runner` is nil.
*/
default_runner :: proc(data: rawptr, spec: Run_Spec, allocator: runtime.Allocator) -> (Run_Result, Error) {
	return process_run(data, spec, allocator)
}

/*
Runs `yt-dlp` with `args` through the client's runner.

`on_line` may be nil. A custom runner receives the unresolved program name.
A non-zero exit code is returned in the result and is not an error here.
*/
@(require_results)
run_ytdlp :: proc(
	client: ^Client,
	args: []string,
	capture_stdout: bool,
	on_line: Line_Proc,
	on_line_data: rawptr,
	allocator := context.allocator,
) -> (
	result: Run_Result,
	err: Error,
) {
	custom := client.runner != nil
	cmd := build_command(client^, args, !custom, allocator) or_return
	defer argv_destroy(cmd)
	spec := Run_Spec {
		argv           = cmd[:],
		timeout        = client.timeout,
		cancel_flag    = client.cancel_flag,
		on_line        = on_line,
		on_line_data   = on_line_data,
		capture_stdout = capture_stdout,
	}
	if custom {
		return client.runner(client.runner_data, spec, allocator)
	}
	return default_runner(nil, spec, allocator)
}
