package ytdlp

import "core:strings"
import "core:testing"

@(test)
test_url_accepts_http_and_https :: proc(t: ^testing.T) {
	good := [?]string {
		"http://example.com",
		"https://example.com/watch?v=abc&t=3",
		"HTTPS://Example.COM/path",
		"https://user:pw@example.com:8080/a#frag",
		"https://münchen.example/ü",
		"https://[::1]:8000/x",
	}
	for url in good {
		testing.expect_value(t, url_problem(url), "")
		testing.expect(t, validate_url(url) == nil, url)
	}
}

@(test)
test_url_rejects_bad_input :: proc(t: ^testing.T) {
	bad := [?]string {
		"",
		"-o",
		"--exec=id",
		"-https://example.com",
		"file:///etc/passwd",
		"ftp://example.com/x",
		"javascript:alert(1)",
		"example.com",
		"://example.com",
		"http:example.com",
		"http:///path",
		"https://",
		"https://:80/",
		"https://exa mple.com",
		" https://example.com",
		"https://example.com ",
		"https://example.com/\n",
		"https://example.com/\r\nHeader: x",
		"https://example.com/\ttab",
		"https://example.com/\x00",
		"https://example.com/\x7f",
		"https://example.com/\u2028",
		"https://example.com/\u00a0x",
		"https://example.com/\xff",
		"ht!tp://example.com",
	}
	for url in bad {
		reason := url_problem(url)
		testing.expectf(t, reason != "", "expected %q to be rejected", url)
		_, is_url := validate_url(url).(Invalid_Url)
		testing.expectf(t, is_url, "expected Invalid_Url for %q", url)
	}
}

@(test)
test_url_length_limit :: proc(t: ^testing.T) {
	long := strings.repeat("a", MAX_URL_LENGTH, context.temp_allocator)
	url := strings.concatenate({"https://example.com/", long}, context.temp_allocator)
	testing.expect_value(t, url_problem(url), "too long")
}

@(test)
test_url_non_http_opt_in :: proc(t: ^testing.T) {
	testing.expect_value(t, url_problem("file:///etc/passwd", true), "")
	testing.expect_value(t, url_problem("ftp://example.com/x", true), "")
	// Still rejected even with the opt-in.
	testing.expect(t, url_problem("-x:y", true) != "")
	testing.expect(t, url_problem("ftp://exa mple", true) != "")
	testing.expect(t, url_problem("", true) != "")
	testing.expect(t, url_problem("no scheme", true) != "")
}

@(test)
test_validate_urls_list :: proc(t: ^testing.T) {
	_, none := validate_urls({}).(No_Url_Provided)
	testing.expect(t, none)

	urls := [?]string {"https://example.com/a", "https://example.com/b", "--exec=id"}
	err := validate_urls(urls[:])
	invalid, ok := err.(Invalid_Url)
	testing.expect(t, ok)
	testing.expect_value(t, invalid.index, 2)

	testing.expect(t, validate_urls(urls[:2]) == nil)
}

@(test)
test_validate_path :: proc(t: ^testing.T) {
	good := [?]string {
		"downloads",
		"/tmp/my videos",
		`C:\Users\Jörg\Videos`,
		"/tmp/日本語/ディレクトリ",
		"-dash-dir",
		"~/not-expanded",
	}
	for path in good {
		testing.expectf(t, validate_path("p", path) == nil, "expected %q to pass", path)
	}
	bad := [?]string {"", "a\x00b", "a\nb", "a\x1bb", "bad\xffutf8"}
	for path in bad {
		_, ok := validate_path("p", path).(Invalid_Path)
		testing.expectf(t, ok, "expected %q to fail", path)
	}
}

@(test)
test_contains_nul :: proc(t: ^testing.T) {
	testing.expect(t, contains_nul("a\x00b"))
	testing.expect(t, !contains_nul("ab"))
	testing.expect(t, !contains_nul(""))
}

@(test)
test_filesize_and_playlist_items :: proc(t: ^testing.T) {
	for good in ([?]string {"", "50k", "44.6M", "1.5GiB", "100"}) {
		testing.expectf(t, validate_filesize("f", good) == nil, "expected %q to pass", good)
	}
	for bad in ([?]string {"k", "-5", "5 k", "5k;rm", "1e5\x00", "999999999999999999999"}) {
		testing.expectf(t, validate_filesize("f", bad) != nil, "expected %q to fail", bad)
	}
	for good in ([?]string {"", "1", "1:3,7,-5::2", "2-4"}) {
		testing.expectf(t, validate_playlist_items(good) == nil, "expected %q to pass", good)
	}
	for bad in ([?]string {"a", "1 2", "1;2", "$(id)", "1\n2"}) {
		testing.expectf(t, validate_playlist_items(bad) != nil, "expected %q to fail", bad)
	}
}

@(test)
test_unsafe_extra_args_denylist :: proc(t: ^testing.T) {
	unsafe := [?]string {
		"--exec",
		"--exec=touch /tmp/x",
		"--exec-before-download",
		"--exe=id",
		"--config-locations",
		"--config-location=/tmp/x",
		"--ignore-config",
		"--no-ignore-config",
		"--plugin-dirs=/tmp/p",
		"--external-downloader",
		"--external-downloader-args=x",
		"--downloader=curl",
		"--netrc-cmd=id",
		"--ffmpeg-location=/tmp/evil",
		"--js-runtimes=node:/tmp/evil",
		"--cookies=/etc/passwd",
		"--cookies-from-browser=firefox",
		"--batch-file=/etc/passwd",
		"--load-info-json=x",
		"--update",
		"--update-to=nightly",
		"--alias",
		"--use-postprocessor=X",
		"--paths=/",
		"--output=/etc/x",
		"--print-to-file",
		"-a",
		"-U",
		"-o",
		"-P",
		"-oFOO",
		"--",
	}
	for arg in unsafe {
		args := [?]string {arg}
		testing.expectf(t, validate_extra_args(args[:]) != nil, "expected %q to be refused", arg)
	}
	safe := [?]string {"--limit-rate", "1M", "--retries=3", "--no-mtime", "--write-thumbnail", "--embed-metadata", "5", "--no-exec"}
	testing.expect(t, validate_extra_args(safe[:]) == nil)
}

@(test)
test_unsafe_extra_args_opt_in_and_nul :: proc(t: ^testing.T) {
	args := [?]string {"--exec=true"}
	testing.expect(t, validate_extra_args(args[:], true) == nil)

	// NUL and control characters are refused even with the opt-in.
	for bad in ([?]string {"--x\x00y", "--limit-rate\n", "a\x1bb"}) {
		list := [?]string {bad}
		testing.expectf(t, validate_extra_args(list[:], true) != nil, "expected %q to fail", bad)
	}
	// A bare `--` ends option parsing and is never allowed.
	dashdash := [?]string {"--"}
	testing.expect(t, validate_extra_args(dashdash[:], true) != nil)
}

@(test)
test_validate_options_fields :: proc(t: ^testing.T) {
	url := [?]string {"https://example.com/v"}
	ok := Options {urls = url[:], download_path = "out"}
	testing.expect(t, validate_options(ok, .Download) == nil)

	// Missing URLs.
	_, no_url := validate_options({download_path = "out"}, .Download).(No_Url_Provided)
	testing.expect(t, no_url)

	// Missing download path.
	_, no_path := validate_options({urls = url[:]}, .Download).(No_Download_Path_Provided)
	testing.expect(t, no_path)

	// skip_download and metadata need no download path.
	testing.expect(t, validate_options({urls = url[:], skip_download = true}, .Download) == nil)
	testing.expect(t, validate_options({urls = url[:]}, .Metadata) == nil)
	testing.expect(t, validate_options({urls = url[:]}, .Subtitles) == nil)

	// Individual field failures.
	cases := [?]Options {
		{urls = url[:], download_path = "a\x00b"},
		{urls = url[:], download_path = "out", cookies_path = "c\x00"},
		{urls = url[:], download_path = "out", output_template = "a\x00"},
		{urls = url[:], download_path = "out", format = "best\n"},
		{urls = url[:], download_path = "out", user_agent = "x\r\nInjected: 1"},
		{urls = url[:], download_path = "out", merge_output_format = "mkv;rm"},
		{urls = url[:], download_path = "out", audio_format = "mp3 x"},
		{urls = url[:], download_path = "out", audio_quality = "-1"},
		{urls = url[:], download_path = "out", sub_format = "srt\x00"},
		{urls = url[:], download_path = "out", min_filesize = "big"},
		{urls = url[:], download_path = "out", max_filesize = "5m;"},
		{urls = url[:], download_path = "out", playlist_items = "1,a"},
		{urls = url[:], download_path = "out", proxy = "--exec=x"},
		{urls = url[:], download_path = "out", proxy = "http://a b"},
		{urls = url[:], download_path = "out", socket_timeout = -1},
		{urls = url[:], download_path = "out", socket_timeout = 1e9},
	}
	for c, i in cases {
		testing.expectf(t, validate_options(c, .Download) != nil, "case %d should fail", i)
	}

	empty_lang := [?]string {"en", ""}
	comma_lang := [?]string {"en,de"}
	space_lang := [?]string {"e n"}
	testing.expect(t, validate_options({urls = url[:], download_path = "o", sub_langs = empty_lang[:]}, .Download) != nil)
	testing.expect(t, validate_options({urls = url[:], download_path = "o", sub_langs = comma_lang[:]}, .Download) != nil)
	testing.expect(t, validate_options({urls = url[:], download_path = "o", sub_langs = space_lang[:]}, .Download) != nil)
}

@(test)
test_validate_options_client_switches :: proc(t: ^testing.T) {
	urls := [?]string {"ftp://example.com/x"}
	opts := Options {urls = urls[:], download_path = "out"}
	testing.expect(t, validate_options(opts, .Download) != nil)
	testing.expect(t, validate_options(opts, .Download, Client {allow_non_http_urls = true}) == nil)

	url := [?]string {"https://example.com/v"}
	args := [?]string {"--exec=id"}
	with_args := Options {urls = url[:], download_path = "out", extra_args = args[:]}
	testing.expect(t, validate_options(with_args, .Download) != nil)
	testing.expect(t, validate_options(with_args, .Download, Client {allow_unsafe_args = true}) == nil)
}
