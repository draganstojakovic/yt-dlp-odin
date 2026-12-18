package ytdlp

/*
Entities decoded from `yt-dlp` output.

Every string and slice inside these structs is owned by the struct and was
allocated with the allocator given to the procedure that produced it. Release
them with the matching `*_destroy` procedure and the same allocator.
Numeric fields that were absent or `null` in the JSON are zero, unless noted.
*/

// One downloadable format of a video.
Format :: struct {
	format_id:       string,
	format_note:     string,
	ext:             string,
	protocol:        string,
	vcodec:          string,
	acodec:          string,
	resolution:      string,
	language:        string,
	url:             string,
	width:           int,
	height:          int,
	fps:             f64,
	// Total bitrate in KBit/s.
	tbr:             f64,
	// Audio sampling rate in Hz.
	asr:             f64,
	// Exact size in bytes, or 0 when unknown.
	filesize:        i64,
	// Estimated size in bytes, or 0 when unknown.
	filesize_approx: i64,
}

// A thumbnail image of a video.
Thumbnail :: struct {
	id:         string,
	url:        string,
	width:      int,
	height:     int,
	preference: int,
}

// One subtitle file of a language, as found in the JSON metadata.
Subtitle_Track :: struct {
	ext:  string,
	url:  string,
	name: string,
}

// All subtitle tracks of one language, as found in the JSON metadata.
Subtitle_Language :: struct {
	// Language code, for example "en".
	lang:   string,
	tracks: []Subtitle_Track,
}

// One row of the `--list-subs` table.
Subtitle_List_Item :: struct {
	// Language code, for example "en".
	lang:    string,
	// Human readable name. May be empty.
	name:    string,
	// Available formats, for example "vtt" and "srt".
	formats: []string,
}

// Result of `list_subtitles`.
Subtitles :: struct {
	// Subtitles uploaded by the author.
	manual:    []Subtitle_List_Item,
	// Automatically generated captions.
	automatic: []Subtitle_List_Item,
}

// A comment on a video. Only present if comments were requested.
Comment :: struct {
	id:         string,
	parent:     string,
	text:       string,
	author:     string,
	author_id:  string,
	timestamp:  i64,
	like_count: i64,
}

// A category name of a video.
Category :: struct {
	name: string,
}

// One entry of `--list-extractors` or `--extractor-descriptions`.
Extractor :: struct {
	name:        string,
	// Empty unless descriptions were requested.
	description: string,
	// True if `yt-dlp` marked the extractor as currently broken.
	broken:      bool,
}

/*
A video, or one entry of a playlist.

A video that failed to download inside a playlist has `error` set and little
else.
*/
Video :: struct {
	id:                 string,
	title:              string,
	fulltitle:          string,
	description:        string,
	uploader:           string,
	uploader_id:        string,
	uploader_url:       string,
	channel:            string,
	channel_id:         string,
	webpage_url:        string,
	original_url:       string,
	extractor:          string,
	extractor_key:      string,
	ext:                string,
	format_id:          string,
	// Upload date as "YYYYMMDD". May be empty.
	upload_date:        string,
	license:            string,
	// Absolute or relative path of the downloaded file, if a download ran.
	filename:           string,
	// Failure text for this item, if it failed. Empty on success.
	error:              string,
	// Duration in seconds, or 0 if unknown.
	duration:           f64,
	// Unix timestamp of the upload, or 0 if unknown.
	timestamp:          i64,
	view_count:         i64,
	like_count:         i64,
	comment_count:      i64,
	width:              int,
	height:             int,
	fps:                f64,
	age_limit:          int,
	// Position inside the playlist, starting at 1, or 0 if not in a playlist.
	playlist_index:     int,
	is_live:            bool,
	was_live:           bool,
	tags:               []string,
	categories:         []Category,
	formats:            []Format,
	thumbnails:         []Thumbnail,
	subtitles:          []Subtitle_Language,
	automatic_captions: []Subtitle_Language,
	comments:           []Comment,
}

// The videos of one request. A single video is a collection of one.
Video_Collection :: struct {
	// Playlist id. Empty for a single video.
	id:          string,
	// Playlist title. Empty for a single video.
	title:       string,
	// Playlist or page URL. May be empty.
	webpage_url: string,
	// True if the source was a playlist.
	is_playlist: bool,
	videos:      []Video,
	// ERROR lines printed by `yt-dlp` that could not be matched to a video.
	errors:      []string,
}

/*
Final files written by a download, in the order `yt-dlp` reported them.

`download` fills `Video.filename` for each video. This struct is for callers
of `download_files`, which only reports paths.
*/
Download_Result :: struct {
	files:     []string,
	exit_code: int,
	// ERROR lines printed by `yt-dlp`.
	errors:    []string,
}

// Releases a `Format`.
format_destroy :: proc(f: ^Format, allocator := context.allocator) {
	delete(f.format_id, allocator)
	delete(f.format_note, allocator)
	delete(f.ext, allocator)
	delete(f.protocol, allocator)
	delete(f.vcodec, allocator)
	delete(f.acodec, allocator)
	delete(f.resolution, allocator)
	delete(f.language, allocator)
	delete(f.url, allocator)
	f^ = {}
}

// Releases a `Thumbnail`.
thumbnail_destroy :: proc(t: ^Thumbnail, allocator := context.allocator) {
	delete(t.id, allocator)
	delete(t.url, allocator)
	t^ = {}
}

// Releases a `Subtitle_Track`.
subtitle_track_destroy :: proc(t: ^Subtitle_Track, allocator := context.allocator) {
	delete(t.ext, allocator)
	delete(t.url, allocator)
	delete(t.name, allocator)
	t^ = {}
}

// Releases a `Subtitle_Language`.
subtitle_language_destroy :: proc(s: ^Subtitle_Language, allocator := context.allocator) {
	delete(s.lang, allocator)
	for &track in s.tracks {
		subtitle_track_destroy(&track, allocator)
	}
	delete(s.tracks, allocator)
	s^ = {}
}

// Releases a `Subtitle_List_Item`.
subtitle_list_item_destroy :: proc(s: ^Subtitle_List_Item, allocator := context.allocator) {
	delete(s.lang, allocator)
	delete(s.name, allocator)
	for format in s.formats {
		delete(format, allocator)
	}
	delete(s.formats, allocator)
	s^ = {}
}

// Releases a `Subtitles`.
subtitles_destroy :: proc(s: ^Subtitles, allocator := context.allocator) {
	for &item in s.manual {
		subtitle_list_item_destroy(&item, allocator)
	}
	delete(s.manual, allocator)
	for &item in s.automatic {
		subtitle_list_item_destroy(&item, allocator)
	}
	delete(s.automatic, allocator)
	s^ = {}
}

// Releases a `Comment`.
comment_destroy :: proc(c: ^Comment, allocator := context.allocator) {
	delete(c.id, allocator)
	delete(c.parent, allocator)
	delete(c.text, allocator)
	delete(c.author, allocator)
	delete(c.author_id, allocator)
	c^ = {}
}

// Releases a `Category`.
category_destroy :: proc(c: ^Category, allocator := context.allocator) {
	delete(c.name, allocator)
	c^ = {}
}

// Releases an `Extractor`.
extractor_destroy :: proc(e: ^Extractor, allocator := context.allocator) {
	delete(e.name, allocator)
	delete(e.description, allocator)
	e^ = {}
}

// Releases a slice of extractors and everything inside it.
extractors_destroy :: proc(list: []Extractor, allocator := context.allocator) {
	for &e in list {
		extractor_destroy(&e, allocator)
	}
	delete(list, allocator)
}

// Releases a `Video`.
video_destroy :: proc(v: ^Video, allocator := context.allocator) {
	delete(v.id, allocator)
	delete(v.title, allocator)
	delete(v.fulltitle, allocator)
	delete(v.description, allocator)
	delete(v.uploader, allocator)
	delete(v.uploader_id, allocator)
	delete(v.uploader_url, allocator)
	delete(v.channel, allocator)
	delete(v.channel_id, allocator)
	delete(v.webpage_url, allocator)
	delete(v.original_url, allocator)
	delete(v.extractor, allocator)
	delete(v.extractor_key, allocator)
	delete(v.ext, allocator)
	delete(v.format_id, allocator)
	delete(v.upload_date, allocator)
	delete(v.license, allocator)
	delete(v.filename, allocator)
	delete(v.error, allocator)
	for tag in v.tags {
		delete(tag, allocator)
	}
	delete(v.tags, allocator)
	for &c in v.categories {
		category_destroy(&c, allocator)
	}
	delete(v.categories, allocator)
	for &f in v.formats {
		format_destroy(&f, allocator)
	}
	delete(v.formats, allocator)
	for &t in v.thumbnails {
		thumbnail_destroy(&t, allocator)
	}
	delete(v.thumbnails, allocator)
	for &s in v.subtitles {
		subtitle_language_destroy(&s, allocator)
	}
	delete(v.subtitles, allocator)
	for &s in v.automatic_captions {
		subtitle_language_destroy(&s, allocator)
	}
	delete(v.automatic_captions, allocator)
	for &c in v.comments {
		comment_destroy(&c, allocator)
	}
	delete(v.comments, allocator)
	v^ = {}
}

// Releases a `Video_Collection` and every video in it.
video_collection_destroy :: proc(c: ^Video_Collection, allocator := context.allocator) {
	delete(c.id, allocator)
	delete(c.title, allocator)
	delete(c.webpage_url, allocator)
	for &v in c.videos {
		video_destroy(&v, allocator)
	}
	delete(c.videos, allocator)
	for line in c.errors {
		delete(line, allocator)
	}
	delete(c.errors, allocator)
	c^ = {}
}

// Releases a `Download_Result`.
download_result_destroy :: proc(r: ^Download_Result, allocator := context.allocator) {
	for path in r.files {
		delete(path, allocator)
	}
	delete(r.files, allocator)
	for line in r.errors {
		delete(line, allocator)
	}
	delete(r.errors, allocator)
	r^ = {}
}
