package ytdlp

import "core:math"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

// Longest URL accepted, in bytes.
MAX_URL_LENGTH :: 8192

// Longest path, template or other free-form string accepted, in bytes.
MAX_STRING_LENGTH :: 32768

// Options that run programs, load code or read files and are therefore not
// accepted in `Options.extra_args` unless `Client.allow_unsafe_args` is set.
// Names are written without the leading dashes. A user argument is refused if
// it equals, abbreviates or extends one of them.
@(private)
UNSAFE_OPTION_NAMES := [?]string {
	"exec",
	"config",
	"ignore-config",
	"no-ignore-config",
	"plugin-dirs",
	"external-downloader",
	"downloader",
	"netrc",
	"ffmpeg-location",
	"js-runtimes",
	"cookies",
	"batch-file",
	"load-info-json",
	"update",
	"alias",
	"use-postprocessor",
	"paths",
	"output",
	"print-to-file",
}

// Short options that are refused in `Options.extra_args`.
@(private)
UNSAFE_SHORT_OPTIONS := [?]string {"-a", "-U", "-P", "-o"}

/*
Reports whether a string contains a NUL byte.
*/
@(require_results)
contains_nul :: proc(s: string) -> bool {
	return strings.index_byte(s, 0) >= 0
}

// Reports whether a rune is a control or line-breaking character.
@(private)
is_control_rune :: proc(r: rune) -> bool {
	return r < 0x20 || r == 0x7f || (r >= 0x80 && r <= 0x9f) || r == 0x2028 || r == 0x2029
}

// Reports whether the string has a control character or invalid UTF-8.
@(private)
has_control_or_bad_utf8 :: proc(s: string) -> bool {
	for i := 0; i < len(s); {
		r, size := utf8.decode_rune_in_string(s[i:])
		if r == utf8.RUNE_ERROR && size <= 1 {
			return true
		}
		if is_control_rune(r) {
			return true
		}
		i += size
	}
	return false
}

// Reports whether the string has whitespace, control characters or bad UTF-8.
@(private)
has_space_or_control :: proc(s: string) -> bool {
	for i := 0; i < len(s); {
		r, size := utf8.decode_rune_in_string(s[i:])
		if r == utf8.RUNE_ERROR && size <= 1 {
			return true
		}
		if is_control_rune(r) || unicode.is_space(r) {
			return true
		}
		i += size
	}
	return false
}

/*
Returns "" if the URL is acceptable, otherwise a static reason.

Rules: not empty, not too long, no control characters or whitespace, no
leading `-`, and a scheme. The scheme must be `http` or `https` with a
non-empty host unless `allow_non_http` is true.
*/
@(require_results)
url_problem :: proc(url: string, allow_non_http := false) -> string {
	if len(url) == 0 {
		return "empty"
	}
	if len(url) > MAX_URL_LENGTH {
		return "too long"
	}
	if contains_nul(url) {
		return "contains NUL"
	}
	if has_space_or_control(url) {
		return "contains whitespace or control characters"
	}
	if url[0] == '-' {
		return "starts with '-'"
	}
	colon := strings.index_byte(url, ':')
	if colon <= 0 {
		return "missing scheme"
	}
	scheme := url[:colon]
	for c in transmute([]u8)scheme {
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'
		if !ok {
			return "malformed scheme"
		}
	}
	is_http := strings.equal_fold(scheme, "http") || strings.equal_fold(scheme, "https")
	if !is_http {
		if allow_non_http {
			return ""
		}
		return "scheme is not http or https"
	}
	rest := url[colon + 1:]
	if !strings.has_prefix(rest, "//") {
		return "missing '//' after scheme"
	}
	rest = rest[2:]
	host_end := strings.index_any(rest, "/?#")
	host := rest if host_end < 0 else rest[:host_end]
	// Strip user info before judging the host.
	if at := strings.last_index_byte(host, '@'); at >= 0 {
		host = host[at + 1:]
	}
	if len(host) == 0 || host[0] == ':' {
		return "missing host"
	}
	return ""
}

/*
Validates one URL. `index` is only used to fill the error.
*/
@(require_results)
validate_url :: proc(url: string, allow_non_http := false, index := 0) -> Error {
	if reason := url_problem(url, allow_non_http); reason != "" {
		return Invalid_Url{index = index, reason = reason}
	}
	return nil
}

/*
Validates a list of URLs. An empty list gives `No_Url_Provided`.
*/
@(require_results)
validate_urls :: proc(urls: []string, allow_non_http := false) -> Error {
	if len(urls) == 0 {
		return No_Url_Provided{}
	}
	for url, i in urls {
		validate_url(url, allow_non_http, i) or_return
	}
	return nil
}

/*
Validates a filesystem path or executable path.

The path must not be empty, too long, contain NUL or control characters.
No shell expansion happens anywhere, so `~` and `$VAR` are plain characters.
`name` is the field name used in the error and must be a static string.
*/
@(require_results)
validate_path :: proc(name: string, path: string) -> Error {
	if len(path) == 0 {
		return Invalid_Path{name = name, reason = "empty"}
	}
	if len(path) > MAX_STRING_LENGTH {
		return Invalid_Path{name = name, reason = "too long"}
	}
	if contains_nul(path) {
		return Invalid_Path{name = name, reason = "contains NUL"}
	}
	if has_control_or_bad_utf8(path) {
		return Invalid_Path{name = name, reason = "contains control characters or invalid UTF-8"}
	}
	return nil
}

// Validates a free-form text value such as a template or format selector.
@(private, require_results)
validate_text :: proc(name: string, value: string) -> Error {
	if len(value) > MAX_STRING_LENGTH {
		return Invalid_Argument{name = name, reason = "too long"}
	}
	if contains_nul(value) {
		return Invalid_Argument{name = name, reason = "contains NUL"}
	}
	if has_control_or_bad_utf8(value) {
		return Invalid_Argument{name = name, reason = "contains control characters or invalid UTF-8"}
	}
	return nil
}

// Validates a value that may only use the given ASCII bytes.
@(private, require_results)
validate_charset :: proc(name: string, value: string, allowed: string, max_len := 64) -> Error {
	if len(value) > max_len {
		return Invalid_Argument{name = name, reason = "too long"}
	}
	for c in transmute([]u8)value {
		is_alnum := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		if !is_alnum && strings.index_byte(allowed, c) < 0 {
			return Invalid_Argument{name = name, reason = "contains a character that is not allowed"}
		}
	}
	return nil
}

/*
Validates a file size such as "50k", "44.6M" or "1.5GiB".
*/
@(require_results)
validate_filesize :: proc(name: string, value: string) -> Error {
	if len(value) == 0 {
		return nil
	}
	if value[0] < '0' || value[0] > '9' {
		return Invalid_Argument{name = name, reason = "must start with a digit"}
	}
	return validate_charset(name, value, ".", 16)
}

/*
Validates a playlist item selection such as "1:3,7,-5::2".
*/
@(require_results)
validate_playlist_items :: proc(value: string) -> Error {
	if len(value) > 256 {
		return Invalid_Argument{name = "playlist_items", reason = "too long"}
	}
	for c in transmute([]u8)value {
		if (c < '0' || c > '9') && c != ',' && c != ':' && c != '-' {
			return Invalid_Argument{name = "playlist_items", reason = "contains a character that is not allowed"}
		}
	}
	return nil
}

/*
Reports whether an `extra_args` entry is refused as unsafe.

Long options are compared by name, ignoring a `=value` suffix. A name is unsafe
if it equals, abbreviates or extends an entry of the denylist, because the
option parser of `yt-dlp` accepts abbreviations.
*/
@(require_results)
is_unsafe_extra_arg :: proc(arg: string) -> bool {
	if len(arg) >= 2 && arg[0] == '-' && arg[1] != '-' {
		for short in UNSAFE_SHORT_OPTIONS {
			if strings.has_prefix(arg, short) {
				return true
			}
		}
		return false
	}
	if !strings.has_prefix(arg, "--") {
		return false
	}
	name := arg[2:]
	if eq := strings.index_byte(name, '='); eq >= 0 {
		name = name[:eq]
	}
	if len(name) == 0 {
		return true
	}
	for denied in UNSAFE_OPTION_NAMES {
		if strings.has_prefix(denied, name) || strings.has_prefix(name, denied) {
			return true
		}
	}
	return false
}

/*
Validates `Options.extra_args`.

Every entry must be free of NUL bytes and control characters and must not be a
bare `--`. Unless `allow_unsafe` is set, options that run programs, load code,
read other files or change output locations are refused.
*/
@(require_results)
validate_extra_args :: proc(args: []string, allow_unsafe := false) -> Error {
	for arg in args {
		if contains_nul(arg) {
			return Invalid_Argument{name = "extra_args", reason = "contains NUL"}
		}
		if has_control_or_bad_utf8(arg) {
			return Invalid_Argument{name = "extra_args", reason = "contains control characters or invalid UTF-8"}
		}
		if len(arg) > MAX_STRING_LENGTH {
			return Invalid_Argument{name = "extra_args", reason = "too long"}
		}
		if arg == "--" {
			return Invalid_Argument{name = "extra_args", reason = "bare '--' is not allowed"}
		}
		if !allow_unsafe && is_unsafe_extra_arg(arg) {
			return Invalid_Argument{name = "extra_args", reason = "option is on the unsafe list"}
		}
	}
	return nil
}

/*
Which operation the options are validated for.
*/
Operation :: enum {
	Download,
	Metadata,
	Subtitles,
}

/*
Validates everything in `Options` that ends up on the command line.

`Download` needs a download path unless `skip_download` is set.
`Metadata` and `Subtitles` ignore the download path.
*/
@(require_results)
validate_options :: proc(opts: Options, op: Operation, client: Client = {}) -> Error {
	validate_urls(opts.urls, client.allow_non_http_urls) or_return

	if op == .Download && !opts.skip_download {
		if len(opts.download_path) == 0 {
			return No_Download_Path_Provided{}
		}
	}
	if len(opts.download_path) > 0 {
		validate_path("download_path", opts.download_path) or_return
	}
	if len(opts.cookies_path) > 0 {
		validate_path("cookies_path", opts.cookies_path) or_return
	}
	validate_text("output_template", opts.output_template) or_return
	validate_text("format", opts.format) or_return
	validate_text("user_agent", opts.user_agent) or_return
	validate_charset("merge_output_format", opts.merge_output_format, "/") or_return
	validate_charset("audio_format", opts.audio_format, "") or_return
	validate_charset("audio_quality", opts.audio_quality, ".") or_return
	validate_charset("sub_format", opts.sub_format, "/") or_return
	validate_filesize("min_filesize", opts.min_filesize) or_return
	validate_filesize("max_filesize", opts.max_filesize) or_return
	validate_playlist_items(opts.playlist_items) or_return

	for lang in opts.sub_langs {
		if len(lang) == 0 || len(lang) > 64 {
			return Invalid_Argument{name = "sub_langs", reason = "empty or too long"}
		}
		if has_space_or_control(lang) || strings.index_byte(lang, ',') >= 0 {
			return Invalid_Argument{name = "sub_langs", reason = "contains whitespace, control characters or a comma"}
		}
	}
	if len(opts.proxy) > 0 {
		if len(opts.proxy) > 2048 || has_space_or_control(opts.proxy) || opts.proxy[0] == '-' {
			return Invalid_Argument{name = "proxy", reason = "malformed"}
		}
	}
	if opts.socket_timeout < 0 || math.is_nan(opts.socket_timeout) || math.is_inf(opts.socket_timeout) || opts.socket_timeout > 86400 {
		return Invalid_Argument{name = "socket_timeout", reason = "out of range"}
	}
	validate_extra_args(opts.extra_args, client.allow_unsafe_args) or_return
	return nil
}
