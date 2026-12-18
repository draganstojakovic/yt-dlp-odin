package ytdlp

import "base:runtime"
import "core:slice"
import "core:testing"

@(private = "file")
index_of :: proc(argv: [dynamic]string, value: string) -> int {
	for arg, i in argv {
		if arg == value {
			return i
		}
	}
	return -1
}

@(private = "file")
has :: proc(argv: [dynamic]string, value: string) -> bool {
	return index_of(argv, value) >= 0
}

@(test)
test_version_argv :: proc(t: ^testing.T) {
	argv, err := build_version_argv(Client {})
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	expected := [?]string {"--ignore-config", "--no-exec", "--no-exec-before-download", "--version"}
	testing.expect(t, slice.equal(argv[:], expected[:]))
}

@(test)
test_safety_flags_always_present :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	opts := Options {urls = urls[:], download_path = "out"}

	a1, e1 := build_download_argv(Client {}, opts, {})
	defer argv_destroy(a1)
	a2, e2 := build_metadata_argv(Client {}, opts)
	defer argv_destroy(a2)
	a3, e3 := build_subtitles_argv(Client {}, opts)
	defer argv_destroy(a3)
	a4, e4 := build_extractors_argv(Client {}, true)
	defer argv_destroy(a4)
	testing.expect(t, e1 == nil && e2 == nil && e3 == nil && e4 == nil)

	for argv in ([?][dynamic]string {a1, a2, a3, a4}) {
		testing.expect(t, has(argv, "--ignore-config"))
		testing.expect(t, has(argv, "--no-exec"))
		testing.expect(t, has(argv, "--no-exec-before-download"))
		// These come before everything else, so config cannot reorder them.
		testing.expect_value(t, argv[0], "--ignore-config")
	}
}

@(test)
test_custom_config_and_plugin_switches :: proc(t: ^testing.T) {
	argv, err := build_version_argv(Client {allow_custom_config = true, disable_plugins = true})
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, !has(argv, "--ignore-config"))
	testing.expect(t, has(argv, "--no-exec"))
	testing.expect(t, has(argv, "--no-plugin-dirs"))
}

@(test)
test_urls_follow_double_dash :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/a", "https://example.com/b?x=1&y=2"}
	argv, err := build_metadata_argv(Client {}, {urls = urls[:]})
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	n := len(argv)
	testing.expect_value(t, argv[n - 3], "--")
	testing.expect_value(t, argv[n - 2], urls[0])
	testing.expect_value(t, argv[n - 1], urls[1])
	testing.expect_value(t, index_of(argv, "--"), n - 3)
}

@(test)
test_injection_urls_rejected :: proc(t: ^testing.T) {
	attempts := [?]string {
		"--exec=touch /tmp/pwned",
		"-o",
		"-o /etc/passwd",
		"file:///etc/passwd",
		"https://example.com/ --exec=id",
		"https://example.com/\n--exec=id",
		"https://example.com/\x00--exec=id",
		"--",
	}
	for attempt in attempts {
		urls := [?]string {"https://example.com/ok", attempt}
		argv, err := build_download_argv(Client {}, {urls = urls[:], download_path = "out"}, {})
		testing.expectf(t, err != nil, "expected %q to be refused", attempt)
		testing.expect(t, len(argv) == 0)
		argv_destroy(argv)

		argv2, err2 := build_metadata_argv(Client {}, {urls = urls[:]})
		testing.expect(t, err2 != nil)
		argv_destroy(argv2)
	}
}

@(test)
test_values_are_joined_with_equals :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	opts := Options {
		urls            = urls[:],
		download_path   = "-weird dir",
		output_template = "-o %(title)s.%(ext)s",
		format          = "-f best",
		user_agent      = "-agent",
		proxy           = "http://127.0.0.1:3128",
	}
	argv, err := build_download_argv(Client {}, opts, {})
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, "--paths=home:-weird dir"))
	testing.expect(t, has(argv, "--output=-o %(title)s.%(ext)s"))
	testing.expect(t, has(argv, "--format=-f best"))
	testing.expect(t, has(argv, "--user-agent=-agent"))
	testing.expect(t, has(argv, "--proxy=http://127.0.0.1:3128"))
	// None of the dangerous values appear as standalone arguments.
	testing.expect(t, !has(argv, "-o"))
	testing.expect(t, !has(argv, "-f"))
}

@(test)
test_missing_download_path_and_urls :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	a1, e1 := build_download_argv(Client {}, {urls = urls[:]}, {})
	defer argv_destroy(a1)
	_, no_path := e1.(No_Download_Path_Provided)
	testing.expect(t, no_path)

	a2, e2 := build_download_argv(Client {}, {download_path = "out"}, {})
	defer argv_destroy(a2)
	_, no_url := e2.(No_Url_Provided)
	testing.expect(t, no_url)

	// Metadata does not need a path.
	a3, e3 := build_metadata_argv(Client {}, {urls = urls[:]})
	defer argv_destroy(a3)
	testing.expect(t, e3 == nil)
}

@(test)
test_download_progress_and_path_capture :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	files := Download_Files {paths = "/tmp/ytdlp paths.txt", info = "/tmp/ytdlp info.jsonl"}
	argv, err := build_download_argv(Client {}, {urls = urls[:], download_path = "out"}, files)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, "--no-simulate"))
	testing.expect(t, has(argv, "--newline"))
	testing.expect(t, has(argv, "--progress"))
	testing.expect(t, has(argv, "--progress-template=download:%(progress)j"))

	first := index_of(argv, "--print-to-file")
	testing.expect(t, first >= 0)
	testing.expect_value(t, argv[first + 1], "after_move:filepath")
	testing.expect_value(t, argv[first + 2], "/tmp/ytdlp paths.txt")
	testing.expect_value(t, argv[first + 3], "--print-to-file")
	testing.expect_value(t, argv[first + 4], "after_move:%()j")
	testing.expect_value(t, argv[first + 5], "/tmp/ytdlp info.jsonl")
}

@(test)
test_print_to_file_escapes_percent :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	files := Download_Files {paths = "/tmp/100%/%(title)s.txt"}
	argv, err := build_download_argv(Client {}, {urls = urls[:], download_path = "out"}, files)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	i := index_of(argv, "--print-to-file")
	testing.expect_value(t, argv[i + 2], "/tmp/100%%/%%(title)s.txt")
}

@(test)
test_skip_download_omits_path_capture :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	files := Download_Files {paths = "/tmp/p.txt", info = "/tmp/i.jsonl"}
	argv, err := build_download_argv(Client {}, {urls = urls[:], skip_download = true, write_info_json = true}, files)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, !has(argv, "after_move:filepath"))
	testing.expect(t, !has(argv, "/tmp/p.txt"))
	testing.expect(t, has(argv, "video:%()j"))
	testing.expect(t, has(argv, "--skip-download"))
	testing.expect(t, has(argv, "--write-info-json"))
}

@(test)
test_audio_extraction_and_merge :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	argv, err := build_download_argv(
		Client {},
		{
			urls = urls[:],
			download_path = "out",
			extract_audio = true,
			audio_format = "mp3",
			audio_quality = "0",
			merge_output_format = "mkv/mp4",
		},
		{},
	)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, "--extract-audio"))
	testing.expect(t, has(argv, "--audio-format=mp3"))
	testing.expect(t, has(argv, "--audio-quality=0"))
	testing.expect(t, has(argv, "--merge-output-format=mkv/mp4"))

	// Audio options are ignored when audio extraction is off.
	plain, err2 := build_download_argv(Client {}, {urls = urls[:], download_path = "out", audio_format = "mp3"}, {})
	defer argv_destroy(plain)
	testing.expect(t, err2 == nil)
	testing.expect(t, !has(plain, "--extract-audio"))
	testing.expect(t, !has(plain, "--audio-format=mp3"))
}

@(test)
test_subtitle_options :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	langs := [?]string {"en", "de.*", "-live_chat"}
	argv, err := build_download_argv(
		Client {},
		{urls = urls[:], download_path = "out", write_sub = true, write_auto_sub = true, sub_langs = langs[:], sub_format = "srt/best"},
		{},
	)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, "--write-subs"))
	testing.expect(t, has(argv, "--write-auto-subs"))
	testing.expect(t, has(argv, "--sub-langs=en,de.*,-live_chat"))
	testing.expect(t, has(argv, "--sub-format=srt/best"))

	all, err2 := build_download_argv(Client {}, {urls = urls[:], download_path = "out", all_subs = true, sub_langs = langs[:]}, {})
	defer argv_destroy(all)
	testing.expect(t, err2 == nil)
	testing.expect(t, has(all, "--write-subs"))
	testing.expect(t, has(all, "--sub-langs=all"))
	testing.expect(t, !has(all, "--sub-langs=en,de.*,-live_chat"))
}

@(test)
test_playlist_options :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/list"}
	cases := [?]struct {
		mode: Playlist_Mode,
		flag: string,
	} {
		{.Default, ""},
		{.No_Playlist, "--no-playlist"},
		{.Yes_Playlist, "--yes-playlist"},
	}
	for c in cases {
		argv, err := build_metadata_argv(Client {}, {urls = urls[:], playlist_mode = c.mode, flat_playlist = true, playlist_items = "1:3,7"})
		testing.expect(t, err == nil)
		testing.expect(t, has(argv, "--flat-playlist"))
		testing.expect(t, has(argv, "--playlist-items=1:3,7"))
		testing.expect(t, has(argv, "--no-playlist") == (c.flag == "--no-playlist"))
		testing.expect(t, has(argv, "--yes-playlist") == (c.flag == "--yes-playlist"))
		argv_destroy(argv)
	}
}

@(test)
test_metadata_modes :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	single, e1 := build_metadata_argv(Client {}, {urls = urls[:]})
	defer argv_destroy(single)
	each, e2 := build_metadata_argv(Client {}, {urls = urls[:]}, per_entry = true)
	defer argv_destroy(each)
	testing.expect(t, e1 == nil && e2 == nil)
	testing.expect(t, has(single, "--dump-single-json"))
	testing.expect(t, !has(single, "--dump-json"))
	testing.expect(t, has(each, "--dump-json"))
	testing.expect(t, !has(each, "--dump-single-json"))
	// A probe must not download or write anything.
	testing.expect(t, !has(single, "--no-simulate"))
	testing.expect(t, !has(single, "--print-to-file"))
}

@(test)
test_subtitle_listing_and_extractors :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	subs, e1 := build_subtitles_argv(Client {}, {urls = urls[:]})
	defer argv_destroy(subs)
	testing.expect(t, e1 == nil)
	testing.expect(t, has(subs, "--list-subs"))

	plain, e2 := build_extractors_argv(Client {}, false)
	defer argv_destroy(plain)
	desc, e3 := build_extractors_argv(Client {}, true)
	defer argv_destroy(desc)
	testing.expect(t, e2 == nil && e3 == nil)
	testing.expect(t, has(plain, "--list-extractors"))
	testing.expect(t, has(desc, "--extractor-descriptions"))
}

@(test)
test_limits_network_and_misc :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	argv, err := build_download_argv(
		Client {},
		{
			urls = urls[:],
			download_path = "out",
			min_filesize = "50k",
			max_filesize = "44.6M",
			socket_timeout = 2.5,
			cookies_path = "/home/u/cookies.txt",
			continue_download = .Off,
			write_comments = true,
		},
		{},
	)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, "--min-filesize=50k"))
	testing.expect(t, has(argv, "--max-filesize=44.6M"))
	testing.expect(t, has(argv, "--socket-timeout=2.5"))
	testing.expect(t, has(argv, "--cookies=/home/u/cookies.txt"))
	testing.expect(t, has(argv, "--no-continue"))
	testing.expect(t, has(argv, "--write-comments"))
	testing.expect(t, !has(argv, "--continue"))
}

@(test)
test_extra_args_checked_and_placed_before_double_dash :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	good := [?]string {"--limit-rate", "1M"}
	argv, err := build_metadata_argv(Client {}, {urls = urls[:], extra_args = good[:]})
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	rate := index_of(argv, "--limit-rate")
	testing.expect(t, rate >= 0)
	testing.expect(t, rate < index_of(argv, "--"))

	bad := [?]string {"--exec=id"}
	argv2, err2 := build_metadata_argv(Client {}, {urls = urls[:], extra_args = bad[:]})
	defer argv_destroy(argv2)
	testing.expect(t, err2 != nil)
	testing.expect_value(t, len(argv2), 0)

	nul := [?]string {"--x\x00"}
	argv3, err3 := build_metadata_argv(Client {}, {urls = urls[:], extra_args = nul[:]})
	defer argv_destroy(argv3)
	testing.expect(t, err3 != nil)
}

@(test)
test_unicode_and_windows_paths :: proc(t: ^testing.T) {
	urls := [?]string {"https://example.com/v"}
	files := Download_Files {paths = `C:\Temp\ytdlp\päths 日本.txt`}
	argv, err := build_download_argv(Client {}, {urls = urls[:], download_path = `D:\Videos\Mjuzik čšž`}, files)
	defer argv_destroy(argv)
	testing.expect(t, err == nil)
	testing.expect(t, has(argv, `--paths=home:D:\Videos\Mjuzik čšž`))
	i := index_of(argv, "--print-to-file")
	testing.expect_value(t, argv[i + 2], `C:\Temp\ytdlp\päths 日本.txt`)
}

@(test)
test_argv_build_does_not_leak_on_allocation_failure :: proc(t: ^testing.T) {
	// Run with a limited arena-backed allocator that fails after N allocations.
	urls := [?]string {"https://example.com/v"}
	opts := Options {urls = urls[:], download_path = "out", sub_langs = {"en", "de"}, write_sub = true}
	for budget in 0 ..< 60 {
		state := Failing_Allocator {
			budget = budget,
			backing = context.allocator,
		}
		allocator := failing_allocator(&state)
		argv, err := build_download_argv(Client {}, opts, {paths = "/tmp/p%.txt", info = "/tmp/i.txt"}, allocator)
		if err != nil {
			testing.expect_value(t, len(argv), 0)
		}
		argv_destroy(argv)
		testing.expect_value(t, state.live, 0)
	}
}

@(test)
test_argv_with_explicit_heap_allocator :: proc(t: ^testing.T) {
	heap := runtime.heap_allocator()
	urls := [?]string {"https://example.com/v"}
	files := Download_Files {paths = "/tmp/a%b.txt", info = "/tmp/i.jsonl"}
	opts := Options {urls = urls[:], download_path = "out", write_sub = true, sub_langs = {"en", "de"}, extract_audio = true, audio_format = "mp3"}
	argv, err := build_download_argv(Client {}, opts, files, heap)
	testing.expect(t, err == nil)
	argv_destroy(argv)
	meta, err2 := build_metadata_argv(Client {}, opts, true, heap)
	testing.expect(t, err2 == nil)
	argv_destroy(meta)
	cmd, err3 := build_command(Client {bin_path = "/x/yt-dlp"}, {"--version"}, false, heap)
	testing.expect(t, err3 == nil)
	argv_destroy(cmd)
}
