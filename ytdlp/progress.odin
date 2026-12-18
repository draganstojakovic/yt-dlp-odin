package ytdlp

import "core:encoding/json"
import "core:math"
import "core:strings"

// Kind of a progress event.
Progress_Status :: enum {
	Unknown,
	// Bytes are being transferred.
	Downloading,
	// A file finished downloading.
	Finished,
	// The download of a file failed.
	Error,
	// A post-processor (merge, audio extraction, ...) started.
	Postprocess_Started,
	// A post-processor finished.
	Postprocess_Finished,
}

/*
One decoded progress line.

Numeric fields that `yt-dlp` did not report are -1. Strings borrow from a
temporary buffer: copy them if you need them after the callback returns.
*/
Progress_Event :: struct {
	status:                Progress_Status,
	downloaded_bytes:      i64,
	total_bytes:           i64,
	total_bytes_estimate:  i64,
	// Bytes per second.
	speed:                 f64,
	// Seconds remaining.
	eta:                   f64,
	// Seconds since the download started.
	elapsed:               f64,
	fragment_index:        int,
	fragment_count:        int,
	filename:              string,
	// Name of the post-processor for the two `Postprocess_*` statuses.
	postprocessor:         string,
}

/*
Releases the strings of a `Progress_Event` made by `parse_progress_line`.
*/
progress_event_destroy :: proc(e: ^Progress_Event, allocator := context.allocator) {
	delete(e.filename, allocator)
	delete(e.postprocessor, allocator)
	e^ = {}
}

/*
Decodes one console line produced with `PROGRESS_TEMPLATE_DOWNLOAD` or
`PROGRESS_TEMPLATE_POSTPROCESS`.

Returns `ok = false` for everything that is not a progress object: empty
lines, `[info]` messages, text, JSON of another shape, broken JSON. That is
normal, not an error. Nothing here can fail loudly or panic.

The strings inside the event are owned. Release them with
`progress_event_destroy`, using the same allocator.
*/
@(require_results)
parse_progress_line :: proc(line: string, allocator := context.allocator) -> (event: Progress_Event, ok: bool) {
	text := strings.trim_space(line)
	if len(text) < 2 || text[0] != '{' || text[len(text) - 1] != '}' {
		return
	}
	if json_too_deep(transmute([]byte)text) {
		return
	}
	value, parse_err := json.parse_string(text, .JSON5, true, allocator)
	defer json.destroy_value(value, allocator)
	if parse_err != nil {
		return
	}
	obj, is_obj := value.(json.Object)
	if !is_obj {
		return
	}
	status_text := get_string(obj, "status")
	if len(status_text) == 0 {
		return
	}
	processor := get_string(obj, "postprocessor")
	is_postprocess := len(processor) > 0 || get_string(obj, "kind") == "postprocess"
	switch {
	case is_postprocess && status_text == "finished":
		event.status = .Postprocess_Finished
	case is_postprocess:
		event.status = .Postprocess_Started
	case status_text == "downloading":
		event.status = .Downloading
	case status_text == "finished":
		event.status = .Finished
	case status_text == "error":
		event.status = .Error
	case:
		event.status = .Unknown
	}
	event.downloaded_bytes = get_optional_i64(obj, "downloaded_bytes")
	event.total_bytes = get_optional_i64(obj, "total_bytes")
	event.total_bytes_estimate = get_optional_i64(obj, "total_bytes_estimate")
	event.speed = get_optional_f64(obj, "speed")
	event.eta = get_optional_f64(obj, "eta")
	event.elapsed = get_optional_f64(obj, "elapsed")
	event.fragment_index = int(get_optional_i64(obj, "fragment_index"))
	event.fragment_count = int(get_optional_i64(obj, "fragment_count"))

	if filename := get_string(obj, "filename"); len(filename) > 0 {
		cloned, clone_err := strings.clone(filename, allocator)
		if clone_err != nil {
			return {}, false
		}
		event.filename = cloned
	}
	if len(processor) > 0 {
		cloned, clone_err := strings.clone(processor, allocator)
		if clone_err != nil {
			progress_event_destroy(&event, allocator)
			return {}, false
		}
		event.postprocessor = cloned
	}
	return event, true
}

// Reads a number, or -1 if it is missing, null or not a number.
@(private)
get_optional_i64 :: proc(obj: json.Object, key: string) -> i64 {
	value, found := obj[key]
	if !found {
		return -1
	}
	#partial switch v in value {
	case json.Integer:
		return v
	case json.Float:
		if math.is_nan(v) || math.is_inf(v) || v >= 9.2e18 || v <= -9.2e18 {
			return -1
		}
		return i64(v)
	}
	return -1
}

@(private)
get_optional_f64 :: proc(obj: json.Object, key: string) -> f64 {
	value, found := obj[key]
	if !found {
		return -1
	}
	#partial switch v in value {
	case json.Integer:
		return f64(v)
	case json.Float:
		if math.is_nan(v) || math.is_inf(v) {
			return -1
		}
		return v
	}
	return -1
}
