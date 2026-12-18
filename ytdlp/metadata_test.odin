package ytdlp

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:testing"

// All JSON in this file is made up for the tests. None of it was taken from a
// real service.

@(private = "file")
SINGLE_VIDEO :: `{
	"id": "synthetic001",
	"title": "Test clip: Ünïcödé 日本語 \"quoted\"",
	"fulltitle": "Test clip full",
	"description": "line one\nline two",
	"uploader": "Example Uploader",
	"uploader_id": "@example",
	"channel": "Example Channel",
	"channel_id": "chan-1",
	"webpage_url": "https://video.example.test/watch/synthetic001",
	"original_url": "https://video.example.test/o/1",
	"extractor": "example",
	"extractor_key": "Example",
	"ext": "mp4",
	"format_id": "22",
	"upload_date": "20240131",
	"license": null,
	"duration": 212.5,
	"timestamp": 1706659200,
	"view_count": 1234567,
	"like_count": null,
	"comment_count": 12,
	"width": 1920,
	"height": 1080,
	"fps": 29.97,
	"age_limit": 0,
	"is_live": false,
	"was_live": true,
	"future_field_nobody_knows": {"a": [1, 2, {"b": null}]},
	"tags": ["one", "two", 3, null, "four"],
	"categories": ["Music", "Education"],
	"formats": [
		{"format_id": "18", "ext": "mp4", "protocol": "https", "vcodec": "avc1", "acodec": "mp4a", "width": 640, "height": 360, "fps": 30, "tbr": 500.5, "asr": 44100, "filesize": 1048576, "filesize_approx": null, "url": "https://cdn.example.test/18"},
		{"format_id": 140, "ext": "m4a", "vcodec": "none", "acodec": "mp4a", "tbr": 129.5},
		"not an object",
		null
	],
	"thumbnails": [
		{"id": "0", "url": "https://img.example.test/0.jpg", "width": 120, "height": 90, "preference": -10},
		{"url": "https://img.example.test/1.jpg"}
	],
	"subtitles": {
		"fr": [{"ext": "vtt", "url": "https://sub.example.test/fr.vtt", "name": "Français"}],
		"en": [{"ext": "vtt", "url": "https://sub.example.test/en.vtt"}, {"ext": "srt", "url": "https://sub.example.test/en.srt"}],
		"broken": "not a list"
	},
	"automatic_captions": {"de": [{"ext": "json3", "url": "https://sub.example.test/de.json3"}]},
	"comments": [
		{"id": "c1", "parent": "root", "text": "Hello", "author": "A", "author_id": "a1", "timestamp": 1706659300, "like_count": 4},
		{"id": 2, "text": "numeric id", "timestamp": 1.7e9}
	]
}`

@(private = "file")
PLAYLIST :: `{
	"_type": "playlist",
	"id": "PL-synthetic",
	"title": "Synthetic list",
	"webpage_url": "https://video.example.test/list/1",
	"entries": [
		{"id": "a1", "title": "First", "playlist_index": 1, "duration": 10},
		null,
		{"id": "a2", "title": "Second", "playlist_index": 3},
		{"_type": "playlist", "id": "inner", "entries": [{"id": "n1", "title": "Nested"}, null]},
		{"_type": "url", "id": "flat1", "title": "Flat", "url": "https://video.example.test/watch/flat1"}
	]
}`

@(test)
test_parse_single_video :: proc(t: ^testing.T) {
	c, err := parse_metadata(transmute([]byte)string(SINGLE_VIDEO))
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect(t, !c.is_playlist)
	testing.expect_value(t, len(c.videos), 1)
	if len(c.videos) != 1 {
		return
	}
	v := c.videos[0]
	testing.expect_value(t, v.id, "synthetic001")
	testing.expect_value(t, v.title, "Test clip: Ünïcödé 日本語 \"quoted\"")
	testing.expect_value(t, v.description, "line one\nline two")
	testing.expect_value(t, v.upload_date, "20240131")
	testing.expect_value(t, v.license, "")
	testing.expect_value(t, v.duration, 212.5)
	testing.expect_value(t, v.timestamp, i64(1706659200))
	testing.expect_value(t, v.view_count, i64(1234567))
	testing.expect_value(t, v.like_count, i64(0))
	testing.expect_value(t, v.width, 1920)
	testing.expect_value(t, v.fps, 29.97)
	testing.expect(t, !v.is_live)
	testing.expect(t, v.was_live)

	testing.expect_value(t, len(v.tags), 3)
	testing.expect_value(t, v.tags[2], "four")
	testing.expect_value(t, len(v.categories), 2)
	testing.expect_value(t, v.categories[0].name, "Music")

	testing.expect_value(t, len(v.formats), 2)
	testing.expect_value(t, v.formats[0].format_id, "18")
	testing.expect_value(t, v.formats[0].tbr, 500.5)
	testing.expect_value(t, v.formats[0].filesize, i64(1048576))
	testing.expect_value(t, v.formats[0].filesize_approx, i64(0))
	testing.expect_value(t, v.formats[1].format_id, "140")
	testing.expect_value(t, v.formats[1].vcodec, "none")

	testing.expect_value(t, len(v.thumbnails), 2)
	testing.expect_value(t, v.thumbnails[0].preference, -10)
	testing.expect_value(t, v.thumbnails[1].id, "")

	// Languages come out sorted so the result is deterministic.
	testing.expect_value(t, len(v.subtitles), 2)
	testing.expect_value(t, v.subtitles[0].lang, "en")
	testing.expect_value(t, len(v.subtitles[0].tracks), 2)
	testing.expect_value(t, v.subtitles[0].tracks[1].ext, "srt")
	testing.expect_value(t, v.subtitles[1].lang, "fr")
	testing.expect_value(t, v.subtitles[1].tracks[0].name, "Français")
	testing.expect_value(t, len(v.automatic_captions), 1)
	testing.expect_value(t, v.automatic_captions[0].lang, "de")

	testing.expect_value(t, len(v.comments), 2)
	testing.expect_value(t, v.comments[0].parent, "root")
	testing.expect_value(t, v.comments[1].id, "2")
	testing.expect_value(t, v.comments[1].timestamp, i64(1700000000))
}

@(test)
test_parse_playlist_flattens_entries :: proc(t: ^testing.T) {
	c, err := parse_metadata(transmute([]byte)string(PLAYLIST))
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect(t, c.is_playlist)
	testing.expect_value(t, c.id, "PL-synthetic")
	testing.expect_value(t, c.title, "Synthetic list")
	testing.expect_value(t, c.webpage_url, "https://video.example.test/list/1")
	testing.expect_value(t, len(c.videos), 4)
	if len(c.videos) != 4 {
		return
	}
	testing.expect_value(t, c.videos[0].id, "a1")
	testing.expect_value(t, c.videos[1].id, "a2")
	testing.expect_value(t, c.videos[1].playlist_index, 3)
	testing.expect_value(t, c.videos[2].id, "n1")
	testing.expect_value(t, c.videos[3].id, "flat1")
	// A flat entry reports its URL as the page.
	testing.expect_value(t, c.videos[3].webpage_url, "https://video.example.test/watch/flat1")
}

@(test)
test_parse_empty_playlist :: proc(t: ^testing.T) {
	c, err := parse_metadata(transmute([]byte)string(`{"_type":"playlist","id":"x","entries":[]}`))
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect(t, c.is_playlist)
	testing.expect_value(t, len(c.videos), 0)
}

@(test)
test_parse_multiple_documents :: proc(t: ^testing.T) {
	text := "{\"id\":\"one\"}\n\n   \nWARNING: stray log line\n{\"id\":\"two\",\"title\":\"T\"}\r\n"
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 2)
	testing.expect_value(t, c.videos[1].title, "T")
	testing.expect(t, !c.is_playlist)
	testing.expect_value(t, c.id, "")

	// Documents may also follow each other without a newline.
	c3, err3 := parse_metadata(transmute([]byte)string(`{"id": "x"} {"id": "y"}`))
	defer video_collection_destroy(&c3)
	testing.expect(t, err3 == nil)
	testing.expect_value(t, len(c3.videos), 2)

	// Two documents drop the description of the first playlist.
	text2 := `{"_type":"playlist","id":"p","title":"P","entries":[{"id":"a"}]}` + "\n" + `{"id":"b"}`
	c2, err2 := parse_metadata(transmute([]byte)text2)
	defer video_collection_destroy(&c2)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, len(c2.videos), 2)
	testing.expect_value(t, c2.title, "")
	testing.expect(t, c2.is_playlist)
}

@(test)
test_parse_rejects_bad_json :: proc(t: ^testing.T) {
	bad := [?]string {
		"",
		"\n\n",
		"not json at all",
		"[1, 2, 3]",
		`{"id": "x"`,
		`{"id": "x", "title": "cut off`,
		`{"id": }`,
		`{"formats": [{"format_id": "a"}, {`,
		"{\"id\": \"ok\"}\n{\"id\": \"truncated\", \"title\": ",
	}
	for text, i in bad {
		c, err := parse_metadata(transmute([]byte)text)
		_, is_parse := err.(Metadata_Parse_Failed)
		testing.expectf(t, is_parse, "case %d (%q) should fail", i, text)
		testing.expect_value(t, len(c.videos), 0)
		video_collection_destroy(&c)
	}
}

@(test)
test_parse_wrong_field_types_are_ignored :: proc(t: ^testing.T) {
	text := `{
		"id": ["array"],
		"title": 12,
		"duration": "long",
		"view_count": "many",
		"width": 1e30,
		"fps": null,
		"is_live": "yes",
		"tags": "tag",
		"categories": {"a": 1},
		"formats": {"not": "list"},
		"thumbnails": 5,
		"subtitles": [1, 2],
		"automatic_captions": "none",
		"comments": null
	}`
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 1)
	v := c.videos[0]
	testing.expect_value(t, v.id, "")
	testing.expect_value(t, v.title, "")
	testing.expect_value(t, v.duration, 0)
	testing.expect_value(t, v.view_count, i64(0))
	testing.expect_value(t, v.width, 0)
	testing.expect(t, !v.is_live)
	testing.expect_value(t, len(v.tags), 0)
	testing.expect_value(t, len(v.formats), 0)
	testing.expect_value(t, len(v.subtitles), 0)
}

@(test)
test_parse_nonfinite_numbers :: proc(t: ^testing.T) {
	// Python's json module can write NaN and Infinity.
	text := `{"id": "n", "duration": NaN, "fps": Infinity, "tbr": -Infinity}`
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), 1)
	testing.expect_value(t, c.videos[0].duration, 0)
	testing.expect_value(t, c.videos[0].fps, 0)
}

@(test)
test_parse_huge_integers_do_not_panic :: proc(t: ^testing.T) {
	text := `{"id": "big", "view_count": 99999999999999999999999, "like_count": 9223372036854775807, "duration": 1e999}`
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	// Either decoded or refused. It must never crash.
	if err == nil {
		testing.expect_value(t, len(c.videos), 1)
	}
}

@(test)
test_parse_deep_nesting_is_refused :: proc(t: ^testing.T) {
	depth := 10000
	text := strings.concatenate({`{"id":"deep","x":`, strings.repeat("[", depth, context.temp_allocator), strings.repeat("]", depth, context.temp_allocator), "}"}, context.temp_allocator)
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	_, is_parse := err.(Metadata_Parse_Failed)
	testing.expect(t, is_parse)

	// Brackets inside strings do not count.
	ok_text := `{"id":"s","title":"[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[["}`
	c2, err2 := parse_metadata(transmute([]byte)ok_text)
	defer video_collection_destroy(&c2)
	testing.expect(t, err2 == nil)
}

@(test)
test_parse_huge_playlist :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"_type":"playlist","id":"big","entries":[`)
	count := 20000
	for i in 0 ..< count {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		fmt.sbprintf(&b, `{{"id":"v%d","title":"Video %d","playlist_index":%d}}`, i, i, i + 1)
	}
	strings.write_string(&b, `]}`)
	c, err := parse_metadata(transmute([]byte)strings.to_string(b))
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(c.videos), count)
	if len(c.videos) == count {
		testing.expect_value(t, c.videos[count - 1].id, "v19999")
	}
}

@(test)
test_parse_info_json_with_filepath :: proc(t: ^testing.T) {
	text := `{"id":"x1","title":"T","filepath":"/tmp/my videos/日本語 Clip [x1].mp4"}` + "\n"
	c, err := parse_metadata(transmute([]byte)text)
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect_value(t, c.videos[0].filename, "/tmp/my videos/日本語 Clip [x1].mp4")
}

@(test)
test_parse_metadata_allocation_failures_do_not_leak :: proc(t: ^testing.T) {
	inputs := [?]string {SINGLE_VIDEO, PLAYLIST}
	for input in inputs {
		failures := 0
		for budget in 0 ..< 400 {
			state := Failing_Allocator {
				budget  = budget,
				backing = context.allocator,
			}
			allocator := failing_allocator(&state)
			c, err := parse_metadata(transmute([]byte)input, allocator)
			if err != nil {
				failures += 1
				testing.expect_value(t, len(c.videos), 0)
			}
			video_collection_destroy(&c, allocator)
			testing.expect_value(t, state.live, 0)
		}
		testing.expect(t, failures > 20)
	}
}

@(test)
test_destroy_is_safe_on_zero_values :: proc(t: ^testing.T) {
	v: Video
	video_destroy(&v)
	c: Video_Collection
	video_collection_destroy(&c)
	s: Subtitles
	subtitles_destroy(&s)
	r: Download_Result
	download_result_destroy(&r)
	f: Format
	format_destroy(&f)
	extractors_destroy(nil)
}

@(test)
test_parse_with_explicit_heap_allocator :: proc(t: ^testing.T) {
	// Goes straight to the heap, so a sanitizer sees every allocation.
	heap := runtime.heap_allocator()
	for input in ([?]string {SINGLE_VIDEO, PLAYLIST}) {
		c, err := parse_metadata(transmute([]byte)input, heap)
		testing.expect(t, err == nil)
		testing.expect(t, len(c.videos) > 0)
		video_collection_destroy(&c, heap)
	}
	bad, bad_err := parse_metadata(transmute([]byte)string(`{"id": "x", "formats": [{"format_id": `), heap)
	testing.expect(t, bad_err != nil)
	video_collection_destroy(&bad, heap)
	e, e_ok := parse_progress_line(`{"status":"downloading","filename":"a"}`, heap)
	testing.expect(t, e_ok)
	progress_event_destroy(&e, heap)
	s, s_err := parse_subtitle_list(SUBS_BOTH, heap)
	testing.expect(t, s_err == nil)
	subtitles_destroy(&s, heap)
}
