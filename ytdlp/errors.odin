package ytdlp

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:time"

// No URL was given in `Options.urls`.
No_Url_Provided :: struct {}

// A download was requested without `Options.download_path`.
No_Download_Path_Provided :: struct {}

// The `yt-dlp` executable could not be found.
Executable_Not_Found :: struct {
	// What was searched, for example "yt-dlp" or a configured path.
	// Always a static string. Never freed.
	searched: string,
}

// An option or argument was rejected by validation.
Invalid_Argument :: struct {
	// Name of the offending field. Static string.
	name:   string,
	// Short reason. Static string.
	reason: string,
}

// A URL was rejected by validation.
Invalid_Url :: struct {
	// Index into `Options.urls`.
	index:  int,
	// Short reason. Static string.
	reason: string,
}

// A path was rejected by validation.
Invalid_Path :: struct {
	// Name of the offending field. Static string.
	name:   string,
	// Short reason. Static string.
	reason: string,
}

// The process did not finish within `Client.timeout` and was killed.
Timeout :: struct {
	limit: time.Duration,
}

// The operating system could not start the process.
Process_Start_Failed :: struct {
	cause: os.Error,
}

// The process ran and exited with a failure status.
Process_Failed :: struct {
	exit_code: int,
	// Tail of the standard error output. Owned by the error. Release it with
	// `error_destroy`.
	stderr:    string,
}

// The output of `yt-dlp` could not be decoded.
Metadata_Parse_Failed :: struct {
	// Short reason. Static string.
	reason: string,
}

// A file operation (for example creating a temporary file) failed.
File_Error :: struct {
	// What was attempted. Static string.
	operation: string,
	cause:     os.Error,
}

// The operation was cancelled through `Client.cancel_flag`.
Cancelled :: struct {}

/*
Error is returned by every fallible procedure in this package.

A nil `Error` means success. Only `Process_Failed` owns memory. Release it with
`error_destroy`, using the allocator that was passed to the failing call.
*/
Error :: union {
	No_Url_Provided,
	No_Download_Path_Provided,
	Executable_Not_Found,
	Invalid_Argument,
	Invalid_Url,
	Invalid_Path,
	Timeout,
	Process_Start_Failed,
	Process_Failed,
	Metadata_Parse_Failed,
	File_Error,
	Cancelled,
	mem.Allocator_Error,
	os.Error,
}

// Maximum number of stderr bytes kept inside `Process_Failed`.
STDERR_EXCERPT_MAX :: 2048

/*
Releases memory owned by an `Error` and sets it to nil.

Safe to call on a nil error and on errors that own nothing.
*/
error_destroy :: proc(err: ^Error, allocator := context.allocator) {
	if err == nil {
		return
	}
	if failed, ok := err.(Process_Failed); ok {
		delete(failed.stderr, allocator)
	}
	err^ = nil
}

/*
Formats an error for display.

The returned string is allocated with `allocator` and owned by the caller.
*/
@(require_results)
error_string :: proc(err: Error, allocator := context.allocator) -> string {
	switch e in err {
	case nil:
		return fmt.aprintf("no error", allocator = allocator)
	case No_Url_Provided:
		return fmt.aprintf("no URL provided", allocator = allocator)
	case No_Download_Path_Provided:
		return fmt.aprintf("no download path provided", allocator = allocator)
	case Executable_Not_Found:
		return fmt.aprintf("executable not found: %s", e.searched, allocator = allocator)
	case Invalid_Argument:
		return fmt.aprintf("invalid argument %s: %s", e.name, e.reason, allocator = allocator)
	case Invalid_Url:
		return fmt.aprintf("invalid URL at index %d: %s", e.index, e.reason, allocator = allocator)
	case Invalid_Path:
		return fmt.aprintf("invalid path %s: %s", e.name, e.reason, allocator = allocator)
	case Timeout:
		return fmt.aprintf("timed out after %v", e.limit, allocator = allocator)
	case Process_Start_Failed:
		return fmt.aprintf("could not start process: %s", os.error_string(e.cause), allocator = allocator)
	case Process_Failed:
		return fmt.aprintf("process failed with exit code %d: %s", e.exit_code, e.stderr, allocator = allocator)
	case Metadata_Parse_Failed:
		return fmt.aprintf("could not parse output: %s", e.reason, allocator = allocator)
	case File_Error:
		return fmt.aprintf("file error during %s: %s", e.operation, os.error_string(e.cause), allocator = allocator)
	case Cancelled:
		return fmt.aprintf("cancelled", allocator = allocator)
	case runtime.Allocator_Error:
		return fmt.aprintf("allocation failed: %v", e, allocator = allocator)
	case os.Error:
		return fmt.aprintf("os error: %s", os.error_string(e), allocator = allocator)
	}
	return fmt.aprintf("unknown error", allocator = allocator)
}
