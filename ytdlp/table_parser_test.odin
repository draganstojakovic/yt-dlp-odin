package ytdlp

import "core:strings"
import "core:testing"

@(test)
test_extractor_list :: proc(t: ^testing.T) {
	text := "Alpha\nbeta:tab\r\nGamma (CURRENTLY BROKEN)\n\n[debug] noise\n  Delta  \n"
	list, err := parse_extractor_list(text)
	defer extractors_destroy(list)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(list), 4)
	if len(list) != 4 {
		return
	}
	testing.expect_value(t, list[0].name, "Alpha")
	testing.expect_value(t, list[1].name, "beta:tab")
	testing.expect_value(t, list[2].name, "Gamma")
	testing.expect(t, list[2].broken)
	testing.expect(t, !list[0].broken)
	testing.expect_value(t, list[3].name, "Delta")
	testing.expect_value(t, list[0].description, "")
}

@(test)
test_extractor_list_empty :: proc(t: ^testing.T) {
	list, err := parse_extractor_list("")
	defer extractors_destroy(list)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(list), 0)

	list2, err2 := parse_extractor_list("\n\n  \r\n")
	defer extractors_destroy(list2)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, len(list2), 0)
}

@(test)
test_extractor_descriptions :: proc(t: ^testing.T) {
	text := "Alpha: A made up site\nbeta:tab: Tabs: of beta\nGamma (CURRENTLY BROKEN): Old thing\nNoDescription\n: orphan\n"
	list, err := parse_extractor_descriptions(text)
	defer extractors_destroy(list)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(list), 4)
	if len(list) != 4 {
		return
	}
	testing.expect_value(t, list[0].name, "Alpha")
	testing.expect_value(t, list[0].description, "A made up site")
	testing.expect_value(t, list[1].name, "beta:tab")
	testing.expect_value(t, list[1].description, "Tabs: of beta")
	testing.expect_value(t, list[2].name, "Gamma")
	testing.expect(t, list[2].broken)
	testing.expect_value(t, list[2].description, "Old thing")
	testing.expect_value(t, list[3].name, "NoDescription")
	testing.expect_value(t, list[3].description, "")
}

@(test)
test_extractor_large_list :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 5000 {
		strings.write_string(&b, "Name\n")
	}
	list, err := parse_extractor_list(strings.to_string(b))
	defer extractors_destroy(list)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(list), 5000)
}

@(private = "file")
SUBS_BOTH :: `[info] Available automatic captions for synth123:
Language Name              Formats
de       German            vtt, srt, ttml
en-orig  English (Original) vtt, srt
ja       日本語                vtt
[info] Available subtitles for synth123:
Language Name    Formats
en       English vtt, srt
fr       Français vtt
`

@(test)
test_subtitle_table_with_both_sections :: proc(t: ^testing.T) {
	s, err := parse_subtitle_list(SUBS_BOTH)
	defer subtitles_destroy(&s)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(s.automatic), 3)
	testing.expect_value(t, len(s.manual), 2)
	if len(s.automatic) != 3 || len(s.manual) != 2 {
		return
	}
	testing.expect_value(t, s.automatic[0].lang, "de")
	testing.expect_value(t, s.automatic[0].name, "German")
	testing.expect_value(t, len(s.automatic[0].formats), 3)
	testing.expect_value(t, s.automatic[0].formats[2], "ttml")
	testing.expect_value(t, s.automatic[1].lang, "en-orig")
	testing.expect_value(t, s.automatic[1].name, "English (Original)")
	testing.expect_value(t, s.automatic[2].lang, "ja")
	testing.expect_value(t, s.automatic[2].name, "日本語")
	testing.expect_value(t, s.manual[0].lang, "en")
	testing.expect_value(t, s.manual[1].name, "Français")
	testing.expect_value(t, s.manual[1].formats[0], "vtt")
}

@(test)
test_subtitle_table_no_subtitles :: proc(t: ^testing.T) {
	text := "[youtube] synth: Downloading webpage\nsynth has no automatic captions\n[info] Available subtitles for synth:\nLanguage Name Formats\nen       English vtt\n"
	s, err := parse_subtitle_list(text)
	defer subtitles_destroy(&s)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(s.automatic), 0)
	testing.expect_value(t, len(s.manual), 1)

	s2, err2 := parse_subtitle_list("synth has no subtitles\nsynth has no automatic captions\n")
	defer subtitles_destroy(&s2)
	testing.expect(t, err2 == nil)
	testing.expect_value(t, len(s2.manual), 0)
	testing.expect_value(t, len(s2.automatic), 0)
}

@(test)
test_subtitle_table_old_layout_without_name :: proc(t: ^testing.T) {
	text := "[info] Available subtitles for synth:\nLanguage formats\nen       vtt, srt\nde       vtt\n"
	s, err := parse_subtitle_list(text)
	defer subtitles_destroy(&s)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(s.manual), 2)
	testing.expect_value(t, s.manual[0].lang, "en")
	testing.expect_value(t, s.manual[0].name, "")
	testing.expect_value(t, len(s.manual[0].formats), 2)
}

@(test)
test_subtitle_table_crlf_and_short_rows :: proc(t: ^testing.T) {
	text := "[info] Available subtitles for synth:\r\nLanguage Name    Formats\r\nen       English vtt\r\nxx\r\n\r\ntrailing text\r\n"
	s, err := parse_subtitle_list(text)
	defer subtitles_destroy(&s)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(s.manual), 1)
	testing.expect_value(t, s.manual[0].lang, "en")
}

@(test)
test_subtitle_table_garbage :: proc(t: ^testing.T) {
	inputs := [?]string {
		"",
		"\n\n\n",
		"Language Name Formats\nen English vtt\n",
		"[info] Available subtitles for x:\nLanguage\nen\n",
		"[info] Available subtitles for x:\nLanguage Name Formats\n\xff\xfe\n",
		"random\ntext\nwithout\ntables",
	}
	for input, i in inputs {
		s, err := parse_subtitle_list(input)
		testing.expectf(t, err == nil, "case %d", i)
		subtitles_destroy(&s)
	}
}

@(test)
test_table_parsers_allocation_failures_do_not_leak :: proc(t: ^testing.T) {
	for budget in 0 ..< 120 {
		state := Failing_Allocator {
			budget  = budget,
			backing = context.allocator,
		}
		allocator := failing_allocator(&state)

		s, err := parse_subtitle_list(SUBS_BOTH, allocator)
		if err == nil {
			subtitles_destroy(&s, allocator)
		}
		testing.expect_value(t, state.live, 0)

		list, err2 := parse_extractor_descriptions("A: one\nB: two\n", allocator)
		if err2 == nil {
			extractors_destroy(list, allocator)
		}
		testing.expect_value(t, state.live, 0)

		list2, err3 := parse_extractor_list("A\nB\n", allocator)
		if err3 == nil {
			extractors_destroy(list2, allocator)
		}
		testing.expect_value(t, state.live, 0)
	}
}
