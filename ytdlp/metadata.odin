package ytdlp

import "base:runtime"
import "core:encoding/json"
import "core:math"
import "core:mem"
import "core:slice"
import "core:strings"

/*
Decoding of the JSON that `yt-dlp` prints with `--dump-single-json`,
`--dump-json` and `--print-to-file ...%()j`.

The decoder is tolerant on purpose. Unknown keys are ignored, missing or `null`
keys leave the field at its zero value, and a value of the wrong type is
treated like a missing one. Only text that is not valid JSON is an error.
*/

// Deepest nesting of arrays and objects that is accepted.
MAX_JSON_DEPTH :: 64

// Deepest nesting of playlists inside playlists that is followed.
MAX_PLAYLIST_DEPTH :: 8

@(private)
Object :: json.Object

@(private)
Array :: json.Array

// ---------------------------------------------------------------------------
// Field readers. They never fail: a wrong type reads as the zero value.
// ---------------------------------------------------------------------------

@(private)
get_string :: proc(obj: Object, key: string) -> string {
	if value, ok := obj[key]; ok {
		if s, is_string := value.(json.String); is_string {
			return s
		}
	}
	return ""
}

@(private)
get_i64 :: proc(obj: Object, key: string) -> i64 {
	value, ok := obj[key]
	if !ok {
		return 0
	}
	#partial switch v in value {
	case json.Integer:
		return v
	case json.Float:
		if math.is_nan(v) || math.is_inf(v) || v >= 9.2e18 || v <= -9.2e18 {
			return 0
		}
		return i64(v)
	}
	return 0
}

@(private)
get_int :: proc(obj: Object, key: string) -> int {
	n := get_i64(obj, key)
	if n > i64(max(i32)) || n < i64(min(i32)) {
		return 0
	}
	return int(n)
}

@(private)
get_f64 :: proc(obj: Object, key: string) -> f64 {
	value, ok := obj[key]
	if !ok {
		return 0
	}
	#partial switch v in value {
	case json.Integer:
		return f64(v)
	case json.Float:
		if math.is_nan(v) || math.is_inf(v) {
			return 0
		}
		return v
	}
	return 0
}

@(private)
get_bool :: proc(obj: Object, key: string) -> bool {
	if value, ok := obj[key]; ok {
		if b, is_bool := value.(json.Boolean); is_bool {
			return b
		}
	}
	return false
}

@(private)
get_object :: proc(obj: Object, key: string) -> (Object, bool) {
	if value, ok := obj[key]; ok {
		if o, is_obj := value.(json.Object); is_obj {
			return o, true
		}
	}
	return nil, false
}

@(private)
get_array :: proc(obj: Object, key: string) -> (Array, bool) {
	if value, ok := obj[key]; ok {
		if a, is_arr := value.(json.Array); is_arr {
			return a, true
		}
	}
	return nil, false
}

// Reads a string, or a number written as text. Used for ids.
@(private)
get_id :: proc(obj: Object, key: string, buf: []u8) -> string {
	value, ok := obj[key]
	if !ok {
		return ""
	}
	#partial switch v in value {
	case json.String:
		return v
	case json.Integer:
		return format_i64(buf, v)
	}
	return ""
}

@(private)
format_i64 :: proc(buf: []u8, n: i64) -> string {
	i := len(buf)
	neg := n < 0
	u := u64(n) if !neg else u64(-(n + 1)) + 1
	if u == 0 {
		i -= 1
		buf[i] = '0'
	}
	for u > 0 && i > 0 {
		i -= 1
		buf[i] = u8('0' + u % 10)
		u /= 10
	}
	if neg && i > 0 {
		i -= 1
		buf[i] = '-'
	}
	return string(buf[i:])
}

@(private, require_results)
set_string :: proc(dst: ^string, value: string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	if len(value) == 0 {
		return nil
	}
	dst^ = strings.clone(value, allocator) or_return
	return nil
}

@(private, require_results)
count_objects :: proc(arr: Array) -> (n: int) {
	for item in arr {
		if _, ok := item.(json.Object); ok {
			n += 1
		}
	}
	return
}

@(private, require_results)
count_strings :: proc(arr: Array) -> (n: int) {
	for item in arr {
		if s, ok := item.(json.String); ok && len(s) > 0 {
			n += 1
		}
	}
	return
}

// ---------------------------------------------------------------------------
// Entities
// ---------------------------------------------------------------------------

@(private, require_results)
parse_format_into :: proc(f: ^Format, obj: Object, allocator: runtime.Allocator) -> mem.Allocator_Error {
	buf: [24]u8
	set_string(&f.format_id, get_id(obj, "format_id", buf[:]), allocator) or_return
	set_string(&f.format_note, get_string(obj, "format_note"), allocator) or_return
	set_string(&f.ext, get_string(obj, "ext"), allocator) or_return
	set_string(&f.protocol, get_string(obj, "protocol"), allocator) or_return
	set_string(&f.vcodec, get_string(obj, "vcodec"), allocator) or_return
	set_string(&f.acodec, get_string(obj, "acodec"), allocator) or_return
	set_string(&f.resolution, get_string(obj, "resolution"), allocator) or_return
	set_string(&f.language, get_string(obj, "language"), allocator) or_return
	set_string(&f.url, get_string(obj, "url"), allocator) or_return
	f.width = get_int(obj, "width")
	f.height = get_int(obj, "height")
	f.fps = get_f64(obj, "fps")
	f.tbr = get_f64(obj, "tbr")
	f.asr = get_f64(obj, "asr")
	f.filesize = get_i64(obj, "filesize")
	f.filesize_approx = get_i64(obj, "filesize_approx")
	return nil
}

@(private, require_results)
parse_thumbnail_into :: proc(th: ^Thumbnail, obj: Object, allocator: runtime.Allocator) -> mem.Allocator_Error {
	buf: [24]u8
	set_string(&th.id, get_id(obj, "id", buf[:]), allocator) or_return
	set_string(&th.url, get_string(obj, "url"), allocator) or_return
	th.width = get_int(obj, "width")
	th.height = get_int(obj, "height")
	th.preference = get_int(obj, "preference")
	return nil
}

@(private, require_results)
parse_comment_into :: proc(c: ^Comment, obj: Object, allocator: runtime.Allocator) -> mem.Allocator_Error {
	buf: [24]u8
	set_string(&c.id, get_id(obj, "id", buf[:]), allocator) or_return
	set_string(&c.parent, get_string(obj, "parent"), allocator) or_return
	set_string(&c.text, get_string(obj, "text"), allocator) or_return
	set_string(&c.author, get_string(obj, "author"), allocator) or_return
	set_string(&c.author_id, get_string(obj, "author_id"), allocator) or_return
	c.timestamp = get_i64(obj, "timestamp")
	c.like_count = get_i64(obj, "like_count")
	return nil
}

// Reads `subtitles` or `automatic_captions`: an object of language to tracks.
@(private, require_results)
parse_languages :: proc(out: ^[]Subtitle_Language, obj: Object, key: string, allocator: runtime.Allocator) -> mem.Allocator_Error {
	map_obj, ok := get_object(obj, key)
	if !ok {
		return nil
	}
	keys := make([dynamic]string, 0, len(map_obj), allocator) or_return
	defer delete(keys)
	for lang, value in map_obj {
		if _, is_arr := value.(json.Array); is_arr {
			append(&keys, lang)
		}
	}
	slice.sort(keys[:])
	out^ = make([]Subtitle_Language, len(keys), allocator) or_return
	for lang, i in keys {
		entry := &out[i]
		entry.lang = strings.clone(lang, allocator) or_return
		tracks := map_obj[lang].(json.Array)
		entry.tracks = make([]Subtitle_Track, count_objects(tracks), allocator) or_return
		j := 0
		for item in tracks {
			track_obj, is_obj := item.(json.Object)
			if !is_obj {
				continue
			}
			track := &entry.tracks[j]
			j += 1
			set_string(&track.ext, get_string(track_obj, "ext"), allocator) or_return
			set_string(&track.url, get_string(track_obj, "url"), allocator) or_return
			set_string(&track.name, get_string(track_obj, "name"), allocator) or_return
		}
	}
	return nil
}

@(private, require_results)
parse_video_into :: proc(v: ^Video, obj: Object, allocator: runtime.Allocator) -> mem.Allocator_Error {
	buf: [24]u8
	set_string(&v.id, get_id(obj, "id", buf[:]), allocator) or_return
	set_string(&v.title, get_string(obj, "title"), allocator) or_return
	set_string(&v.fulltitle, get_string(obj, "fulltitle"), allocator) or_return
	set_string(&v.description, get_string(obj, "description"), allocator) or_return
	set_string(&v.uploader, get_string(obj, "uploader"), allocator) or_return
	set_string(&v.uploader_id, get_string(obj, "uploader_id"), allocator) or_return
	set_string(&v.uploader_url, get_string(obj, "uploader_url"), allocator) or_return
	set_string(&v.channel, get_string(obj, "channel"), allocator) or_return
	set_string(&v.channel_id, get_string(obj, "channel_id"), allocator) or_return
	page := get_string(obj, "webpage_url")
	if len(page) == 0 && get_string(obj, "_type") == "url" {
		// Flat playlist entries only carry `url`.
		page = get_string(obj, "url")
	}
	set_string(&v.webpage_url, page, allocator) or_return
	set_string(&v.original_url, get_string(obj, "original_url"), allocator) or_return
	set_string(&v.extractor, get_string(obj, "extractor"), allocator) or_return
	set_string(&v.extractor_key, get_string(obj, "extractor_key"), allocator) or_return
	set_string(&v.ext, get_string(obj, "ext"), allocator) or_return
	set_string(&v.format_id, get_string(obj, "format_id"), allocator) or_return
	set_string(&v.upload_date, get_string(obj, "upload_date"), allocator) or_return
	set_string(&v.license, get_string(obj, "license"), allocator) or_return
	set_string(&v.filename, get_string(obj, "filepath"), allocator) or_return
	v.duration = get_f64(obj, "duration")
	v.timestamp = get_i64(obj, "timestamp")
	v.view_count = get_i64(obj, "view_count")
	v.like_count = get_i64(obj, "like_count")
	v.comment_count = get_i64(obj, "comment_count")
	v.width = get_int(obj, "width")
	v.height = get_int(obj, "height")
	v.fps = get_f64(obj, "fps")
	v.age_limit = get_int(obj, "age_limit")
	v.playlist_index = get_int(obj, "playlist_index")
	v.is_live = get_bool(obj, "is_live")
	v.was_live = get_bool(obj, "was_live")

	if arr, ok := get_array(obj, "tags"); ok {
		v.tags = make([]string, count_strings(arr), allocator) or_return
		j := 0
		for item in arr {
			if s, is_string := item.(json.String); is_string && len(s) > 0 {
				v.tags[j] = strings.clone(s, allocator) or_return
				j += 1
			}
		}
	}
	if arr, ok := get_array(obj, "categories"); ok {
		v.categories = make([]Category, count_strings(arr), allocator) or_return
		j := 0
		for item in arr {
			if s, is_string := item.(json.String); is_string && len(s) > 0 {
				v.categories[j].name = strings.clone(s, allocator) or_return
				j += 1
			}
		}
	}
	if arr, ok := get_array(obj, "formats"); ok {
		v.formats = make([]Format, count_objects(arr), allocator) or_return
		j := 0
		for item in arr {
			if item_obj, is_obj := item.(json.Object); is_obj {
				parse_format_into(&v.formats[j], item_obj, allocator) or_return
				j += 1
			}
		}
	}
	if arr, ok := get_array(obj, "thumbnails"); ok {
		v.thumbnails = make([]Thumbnail, count_objects(arr), allocator) or_return
		j := 0
		for item in arr {
			if item_obj, is_obj := item.(json.Object); is_obj {
				parse_thumbnail_into(&v.thumbnails[j], item_obj, allocator) or_return
				j += 1
			}
		}
	}
	if arr, ok := get_array(obj, "comments"); ok {
		v.comments = make([]Comment, count_objects(arr), allocator) or_return
		j := 0
		for item in arr {
			if item_obj, is_obj := item.(json.Object); is_obj {
				parse_comment_into(&v.comments[j], item_obj, allocator) or_return
				j += 1
			}
		}
	}
	parse_languages(&v.subtitles, obj, "subtitles", allocator) or_return
	parse_languages(&v.automatic_captions, obj, "automatic_captions", allocator) or_return
	return nil
}

// ---------------------------------------------------------------------------
// Documents and collections
// ---------------------------------------------------------------------------

// Reports whether the text nests deeper than `MAX_JSON_DEPTH`. Strings are skipped.
@(private)
json_too_deep :: proc(data: []byte) -> bool {
	depth := 0
	in_string := false
	escaped := false
	for c in data {
		if in_string {
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				in_string = false
			}
			continue
		}
		switch c {
		case '"':
			in_string = true
		case '[', '{':
			depth += 1
			if depth > MAX_JSON_DEPTH {
				return true
			}
		case ']', '}':
			depth -= 1
		}
	}
	return false
}

@(private)
is_playlist_object :: proc(obj: Object) -> bool {
	if get_string(obj, "_type") == "playlist" {
		return true
	}
	_, has_entries := get_array(obj, "entries")
	return has_entries
}

@(private, require_results)
append_video :: proc(videos: ^[dynamic]Video, obj: Object, allocator: runtime.Allocator) -> mem.Allocator_Error {
	video: Video
	if err := parse_video_into(&video, obj, allocator); err != nil {
		video_destroy(&video, allocator)
		return err
	}
	if _, err := append(videos, video); err != nil {
		video_destroy(&video, allocator)
		return err
	}
	return nil
}

@(private, require_results)
collect_entries :: proc(videos: ^[dynamic]Video, obj: Object, depth: int, allocator: runtime.Allocator) -> mem.Allocator_Error {
	if is_playlist_object(obj) {
		if depth >= MAX_PLAYLIST_DEPTH {
			return nil
		}
		entries, _ := get_array(obj, "entries")
		for item in entries {
			if entry, ok := item.(json.Object); ok {
				collect_entries(videos, entry, depth + 1, allocator) or_return
			}
			// `null` entries are videos that could not be extracted. Skip them.
		}
		return nil
	}
	return append_video(videos, obj, allocator)
}

/*
Decodes the output of a metadata probe or the lines written by
`--print-to-file ...%()j`.

The input holds JSON objects, normally one per line. Whitespace between them
and lines that do not start with `{` (stray log text) are ignored. An object
that is incomplete or not valid JSON is an error, so truncated output is never
taken for a result.

Playlists are flattened: `videos` holds every entry in order, nested playlists
included. `id`, `title`, `webpage_url` and `is_playlist` describe the playlist if
there was exactly one document and it was a playlist.

The result is owned by the caller. Release it with `video_collection_destroy`.
*/
@(require_results)
parse_metadata :: proc(output: []byte, allocator := context.allocator) -> (collection: Video_Collection, err: Error) {
	videos := make([dynamic]Video, 0, 16, allocator) or_return
	err = parse_metadata_into(&collection, &videos, output, allocator)
	// Hand the videos over in every case, so that the destroy below frees them.
	collection.videos = videos[:]
	if err != nil {
		video_collection_destroy(&collection, allocator)
	}
	return
}

// Result of looking for the end of one JSON object.
@(private)
Scan_Result :: enum {
	Complete,
	Truncated,
	Too_Deep,
}

// Finds the closing brace of the object that starts at `data[0]`.
@(private)
scan_object :: proc(data: []byte) -> (end: int, result: Scan_Result) {
	depth := 0
	in_string := false
	escaped := false
	for c, i in data {
		if in_string {
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				in_string = false
			}
			continue
		}
		switch c {
		case '"':
			in_string = true
		case '[', '{':
			depth += 1
			if depth > MAX_JSON_DEPTH {
				return i, .Too_Deep
			}
		case ']', '}':
			depth -= 1
			if depth == 0 {
				return i + 1, .Complete
			}
		}
	}
	return len(data), .Truncated
}

@(private, require_results)
parse_metadata_into :: proc(c: ^Video_Collection, videos: ^[dynamic]Video, output: []byte, allocator: runtime.Allocator) -> Error {
	documents := 0
	pos := 0
	for pos < len(output) {
		ch := output[pos]
		if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
			pos += 1
			continue
		}
		if ch != '{' {
			// Stray text, such as a log line. Skip the rest of the line.
			for pos < len(output) && output[pos] != '\n' {
				pos += 1
			}
			continue
		}
		length, scan := scan_object(output[pos:])
		switch scan {
		case .Too_Deep:
			return Metadata_Parse_Failed{reason = "JSON is nested too deeply"}
		case .Truncated:
			return Metadata_Parse_Failed{reason = "JSON is incomplete"}
		case .Complete:
		}
		document := output[pos:pos + length]
		pos += length

		value, parse_err := json.parse(document, .JSON5, true, allocator)
		if parse_err != nil {
			json.destroy_value(value, allocator)
			return Metadata_Parse_Failed{reason = "invalid JSON"}
		}
		obj, is_obj := value.(json.Object)
		if !is_obj {
			json.destroy_value(value, allocator)
			return Metadata_Parse_Failed{reason = "JSON document is not an object"}
		}
		documents += 1
		if documents == 1 && is_playlist_object(obj) {
			buf: [24]u8
			c.is_playlist = true
			if err := set_string(&c.id, get_id(obj, "id", buf[:]), allocator); err != nil {
				json.destroy_value(value, allocator)
				return err
			}
			if err := set_string(&c.title, get_string(obj, "title"), allocator); err != nil {
				json.destroy_value(value, allocator)
				return err
			}
			if err := set_string(&c.webpage_url, get_string(obj, "webpage_url"), allocator); err != nil {
				json.destroy_value(value, allocator)
				return err
			}
		} else if documents > 1 {
			// Several documents: the playlist description no longer applies.
			delete(c.id, allocator)
			delete(c.title, allocator)
			delete(c.webpage_url, allocator)
			c.id, c.title, c.webpage_url = "", "", ""
			c.is_playlist = c.is_playlist || is_playlist_object(obj)
		}
		collect_err := collect_entries(videos, obj, 0, allocator)
		json.destroy_value(value, allocator)
		if collect_err != nil {
			return collect_err
		}
	}
	if documents == 0 {
		return Metadata_Parse_Failed{reason = "no JSON document in output"}
	}
	return nil
}
