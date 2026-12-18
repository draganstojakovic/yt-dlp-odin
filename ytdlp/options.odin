package ytdlp

import "core:time"

// How `yt-dlp` treats a URL that may refer to both a video and a playlist.
Playlist_Mode :: enum {
	// Let `yt-dlp` decide.
	Default,
	// Download only the video (`--no-playlist`).
	No_Playlist,
	// Download the whole playlist (`--yes-playlist`).
	Yes_Playlist,
}

// A three way switch for flags whose default is decided by `yt-dlp`.
Toggle :: enum {
	// Do not pass any flag.
	Default,
	// Pass the positive flag.
	On,
	// Pass the negative flag.
	Off,
}

/*
Per-call options. A plain value: build it with a compound literal.

	opts := ytdlp.Options{
		urls          = {"https://example.com/video"},
		download_path = "downloads",
		format        = "bestvideo+bestaudio/best",
	}

Everything is borrowed. The library never keeps or frees these strings.
The zero value of every field means "do not pass this to yt-dlp".
*/
Options :: struct {
	// URLs to process. At least one is required. Validated against the
	// http/https allowlist unless `Client.allow_non_http_urls` is set.
	urls:                []string,
	// Directory for downloaded files. Required by `download`.
	download_path:       string,
	// Output filename template (`--output`), for example "%(title)s.%(ext)s".
	output_template:     string,
	// Format selector (`--format`), for example "bestaudio".
	format:              string,
	// Container used when merging video and audio, for example "mkv".
	merge_output_format: string,
	// Extract audio only. Needs `ffmpeg` at runtime.
	extract_audio:       bool,
	// Audio format used with `extract_audio`, for example "mp3".
	audio_format:        string,
	// Audio quality used with `extract_audio`: "0" (best) to "10", or "128K".
	audio_quality:       string,
	// Write subtitles uploaded by the author.
	write_sub:           bool,
	// Write automatically generated captions.
	write_auto_sub:      bool,
	// Write all available subtitles.
	all_subs:            bool,
	// Subtitle languages, for example {"en", "de"}.
	sub_langs:           []string,
	// Preferred subtitle format, for example "srt/best".
	sub_format:          string,
	// Collect metadata and subtitles but do not download the media.
	skip_download:       bool,
	playlist_mode:       Playlist_Mode,
	// List playlist entries without resolving each one.
	flat_playlist:       bool,
	// Playlist items to process, for example "1:3,7,-5::2".
	playlist_items:      string,
	// Resume partial downloads. `Default` keeps the `yt-dlp` default.
	continue_download:   Toggle,
	// Minimum file size, for example "50k" or "44.6M".
	min_filesize:        string,
	// Maximum file size, for example "50k" or "44.6M".
	max_filesize:        string,
	// Proxy URL, for example "socks5://127.0.0.1:1080". An empty string
	// passes nothing.
	proxy:               string,
	// Socket timeout in seconds. 0 passes nothing.
	socket_timeout:      f64,
	// Path to a Netscape cookies file. Only the path is handed to `yt-dlp`.
	// The library never reads or logs the contents. Note that `yt-dlp` itself
	// may write the updated cookie jar back to this file.
	cookies_path:        string,
	user_agent:          string,
	// Write a `.info.json` file next to each download.
	write_info_json:     bool,
	// Also fetch comments. This can be slow.
	write_comments:      bool,
	// Opt-in raw arguments appended before `--`. Checked for NUL bytes and
	// for options that run programs or load code. See `validate_extra_args`.
	extra_args:          []string,
}

// Receives live progress. See `Progress_Event` for the lifetime of strings.
Progress_Proc :: #type proc(data: rawptr, event: Progress_Event)

// Receives every line `yt-dlp` prints. `is_stderr` tells the stream.
// The line is only valid during the call. Lines longer than
// `MAX_LINE_LENGTH` are cut. Metadata probes print their whole JSON result as
// one line, so expect long lines. Lines may hold whatever you passed in, such
// as URLs, so do not log them where that would be a problem.
Debug_Proc :: #type proc(data: rawptr, line: string, is_stderr: bool)

/*
Configuration of the `yt-dlp` runner. Create it with `client_init`.

Pass it by pointer to the API procedures. All strings are borrowed and must
outlive the client.
*/
Client :: struct {
	// Path of the `yt-dlp` executable. Empty means "search `PATH`".
	bin_path:            string,
	// Optional Python interpreter. If set, it runs `bin_path` (or
	// `-m yt_dlp` when `bin_path` is empty).
	python_path:         string,
	// Replaces the built-in process runner when set. Useful for tests.
	runner:              Runner_Proc,
	runner_data:         rawptr,
	progress_proc:       Progress_Proc,
	progress_data:       rawptr,
	debug_proc:          Debug_Proc,
	debug_data:          rawptr,
	// Maximum run time per `yt-dlp` call. 0 means no limit.
	timeout:             time.Duration,
	// Polled during a run. Set it to true from another thread to cancel.
	cancel_flag:         ^bool,
	// UNSAFE: do not pass `--ignore-config`. Ambient configuration files can
	// then add arbitrary options.
	allow_custom_config: bool,
	// UNSAFE: skip the denylist check of `Options.extra_args`.
	allow_unsafe_args:   bool,
	// Accept URL schemes other than http and https.
	allow_non_http_urls: bool,
	// Pass `--no-plugin-dirs`. Needs a recent `yt-dlp`.
	disable_plugins:     bool,
}
