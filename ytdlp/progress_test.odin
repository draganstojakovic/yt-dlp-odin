package ytdlp

import "core:testing"

@(test)
test_progress_downloading :: proc(t: ^testing.T) {
	line := `{"status": "downloading", "downloaded_bytes": 1048576, "total_bytes": 4194304, "total_bytes_estimate": null, "speed": 524288.5, "eta": 6, "elapsed": 2.01, "filename": "/tmp/dl/Clip [abc].f137.mp4", "fragment_index": 3, "fragment_count": 10, "_percent_str": "25.0%"}`
	e, ok := parse_progress_line(line)
	defer progress_event_destroy(&e)
	testing.expect(t, ok)
	testing.expect(t, e.status == .Downloading)
	testing.expect_value(t, e.downloaded_bytes, i64(1048576))
	testing.expect_value(t, e.total_bytes, i64(4194304))
	testing.expect_value(t, e.total_bytes_estimate, i64(-1))
	testing.expect_value(t, e.speed, 524288.5)
	testing.expect_value(t, e.eta, 6)
	testing.expect_value(t, e.elapsed, 2.01)
	testing.expect_value(t, e.fragment_index, 3)
	testing.expect_value(t, e.fragment_count, 10)
	testing.expect_value(t, e.filename, "/tmp/dl/Clip [abc].f137.mp4")
}

@(test)
test_progress_missing_fields_are_minus_one :: proc(t: ^testing.T) {
	e, ok := parse_progress_line(`{"status":"downloading"}`)
	defer progress_event_destroy(&e)
	testing.expect(t, ok)
	testing.expect_value(t, e.downloaded_bytes, i64(-1))
	testing.expect_value(t, e.total_bytes, i64(-1))
	testing.expect_value(t, e.speed, -1)
	testing.expect_value(t, e.eta, -1)
	testing.expect_value(t, e.fragment_count, -1)
	testing.expect_value(t, e.filename, "")
}

@(test)
test_progress_finished_and_error :: proc(t: ^testing.T) {
	e1, ok1 := parse_progress_line(`{"status": "finished", "downloaded_bytes": 10, "total_bytes": 10, "filename": "日本語.mp4"}`)
	defer progress_event_destroy(&e1)
	testing.expect(t, ok1)
	testing.expect(t, e1.status == .Finished)
	testing.expect_value(t, e1.filename, "日本語.mp4")

	e2, ok2 := parse_progress_line(`{"status": "error"}`)
	testing.expect(t, ok2)
	testing.expect(t, e2.status == .Error)

	e3, ok3 := parse_progress_line(`{"status": "something-new"}`)
	testing.expect(t, ok3)
	testing.expect(t, e3.status == .Unknown)
}

@(test)
test_progress_postprocess_lines :: proc(t: ^testing.T) {
	e1, ok1 := parse_progress_line(`{"postprocessor":"Merger","status":"started"}`)
	defer progress_event_destroy(&e1)
	testing.expect(t, ok1)
	testing.expect(t, e1.status == .Postprocess_Started)
	testing.expect_value(t, e1.postprocessor, "Merger")

	e2, ok2 := parse_progress_line(`{"postprocessor":"ExtractAudio","status":"finished"}`)
	defer progress_event_destroy(&e2)
	testing.expect(t, ok2)
	testing.expect(t, e2.status == .Postprocess_Finished)
	testing.expect_value(t, e2.postprocessor, "ExtractAudio")
}

@(test)
test_progress_ignores_other_lines :: proc(t: ^testing.T) {
	lines := [?]string {
		"",
		"   ",
		"[info] Downloading 1 format(s): 18",
		"[download] Destination: /tmp/x.mp4",
		"[download]  45.0% of 10.00MiB at 1.00MiB/s ETA 00:05",
		"\x1b[0;32m{\"status\":\"downloading\"}",
		"{",
		"}",
		"{}",
		`{"status": 5}`,
		`{"no_status": true}`,
		`{"status": "downloading"`,
		`{"status": "downloading", "downloaded_bytes": }`,
		`["status", "downloading"]`,
		`{"a": nul}`,
		"ERROR: something failed",
		"\x00\x00\x00",
		`{"status": "downloading"} trailing`,
	}
	for line, i in lines {
		e, ok := parse_progress_line(line)
		testing.expectf(t, !ok, "case %d (%q) should be ignored", i, line)
		progress_event_destroy(&e)
	}
}

@(test)
test_progress_tolerates_crlf_and_spaces :: proc(t: ^testing.T) {
	e, ok := parse_progress_line("  {\"status\":\"downloading\",\"downloaded_bytes\":5}\r")
	defer progress_event_destroy(&e)
	testing.expect(t, ok)
	testing.expect_value(t, e.downloaded_bytes, i64(5))
}

@(test)
test_progress_numbers_edge_cases :: proc(t: ^testing.T) {
	e, ok := parse_progress_line(`{"status":"downloading","downloaded_bytes":1e30,"total_bytes":"7","speed":NaN,"eta":-1}`)
	defer progress_event_destroy(&e)
	testing.expect(t, ok)
	testing.expect_value(t, e.downloaded_bytes, i64(-1))
	testing.expect_value(t, e.total_bytes, i64(-1))
	testing.expect_value(t, e.speed, -1)
	testing.expect_value(t, e.eta, -1)
}

@(test)
test_progress_allocation_failures_do_not_leak :: proc(t: ^testing.T) {
	line := `{"status":"downloading","downloaded_bytes":1,"filename":"a.mp4","postprocessor":"X"}`
	for budget in 0 ..< 60 {
		state := Failing_Allocator {
			budget  = budget,
			backing = context.allocator,
		}
		allocator := failing_allocator(&state)
		e, ok := parse_progress_line(line, allocator)
		if ok {
			progress_event_destroy(&e, allocator)
		}
		testing.expect_value(t, state.live, 0)
	}
}
