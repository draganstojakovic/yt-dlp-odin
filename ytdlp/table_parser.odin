package ytdlp

import "base:runtime"
import "core:mem"
import "core:strings"
import "core:unicode/utf8"

/*
Parsers for the plain text that `yt-dlp` prints for `--list-extractors`,
`--extractor-descriptions` and `--list-subs`.

They never fail on odd input. Lines they do not understand are skipped.
*/

@(private)
BROKEN_SUFFIX :: " (CURRENTLY BROKEN)"

// Splits text into lines and removes a trailing `\r` from each.
@(private)
text_lines :: proc(text: string, allocator: runtime.Allocator) -> []string {
	lines, _ := strings.split_lines(text, allocator)
	for &line in lines {
		line = strings.trim_right(line, "\r")
	}
	return lines
}

@(private, require_results)
add_extractor :: proc(list: ^[dynamic]Extractor, name: string, description: string, broken: bool, allocator: runtime.Allocator) -> mem.Allocator_Error {
	item: Extractor
	item.broken = broken
	item.name = strings.clone(name, allocator) or_return
	if len(description) > 0 {
		cloned, err := strings.clone(description, allocator)
		if err != nil {
			delete(item.name, allocator)
			return err
		}
		item.description = cloned
	}
	if _, err := append(list, item); err != nil {
		extractor_destroy(&item, allocator)
		return err
	}
	return nil
}

@(private)
split_broken :: proc(name: string) -> (clean: string, broken: bool) {
	if strings.has_suffix(name, BROKEN_SUFFIX) {
		return name[:len(name) - len(BROKEN_SUFFIX)], true
	}
	return name, false
}

/*
Parses the output of `--list-extractors`: one extractor name per line.

Blank lines and bracketed log lines are skipped. A ` (CURRENTLY BROKEN)`
suffix sets `broken`. Release the result with `extractors_destroy`.
*/
@(require_results)
parse_extractor_list :: proc(output: string, allocator := context.allocator) -> (result: []Extractor, err: Error) {
	list := make([dynamic]Extractor, 0, 64, allocator) or_return
	for line in text_lines(output, context.temp_allocator) {
		text := strings.trim_space(line)
		if len(text) == 0 || text[0] == '[' {
			continue
		}
		name, broken := split_broken(text)
		if add_err := add_extractor(&list, name, "", broken, allocator); add_err != nil {
			extractors_destroy(list[:], allocator)
			return nil, add_err
		}
	}
	return list[:], nil
}

/*
Parses the output of `--extractor-descriptions`: `name: description` lines.

The text is split at the first colon that is followed by a space, because
extractor names such as `youtube:tab` contain colons themselves. A line without
such a separator becomes a name with an empty description. Release the result
with `extractors_destroy`.
*/
@(require_results)
parse_extractor_descriptions :: proc(output: string, allocator := context.allocator) -> (result: []Extractor, err: Error) {
	list := make([dynamic]Extractor, 0, 64, allocator) or_return
	for line in text_lines(output, context.temp_allocator) {
		text := strings.trim_space(line)
		if len(text) == 0 || text[0] == '[' {
			continue
		}
		name, description := text, ""
		if sep := strings.index(text, ": "); sep >= 0 {
			name = strings.trim_space(text[:sep])
			description = strings.trim_space(text[sep + 2:])
		}
		clean, broken := split_broken(name)
		if len(clean) == 0 {
			continue
		}
		if add_err := add_extractor(&list, clean, description, broken, allocator); add_err != nil {
			extractors_destroy(list[:], allocator)
			return nil, add_err
		}
	}
	return list[:], nil
}

// Returns the part of `s` between two character (not byte) positions.
@(private)
rune_range :: proc(s: string, from, to: int) -> string {
	start_byte, end_byte := len(s), len(s)
	index := 0
	for i := 0; i < len(s); {
		if index == from {
			start_byte = i
		}
		if index == to {
			end_byte = i
			break
		}
		_, size := utf8.decode_rune_in_string(s[i:])
		i += size
		index += 1
	}
	if from > index {
		return ""
	}
	if start_byte > end_byte {
		return ""
	}
	return s[start_byte:end_byte]
}

@(private, require_results)
add_subtitle_row :: proc(
	list: ^[dynamic]Subtitle_List_Item,
	row: string,
	name_col, formats_col: int,
	allocator: runtime.Allocator,
) -> mem.Allocator_Error {
	item: Subtitle_List_Item
	lang, name, formats: string
	if name_col >= 0 {
		lang = strings.trim_space(rune_range(row, 0, name_col))
		name = strings.trim_space(rune_range(row, name_col, formats_col))
	} else {
		lang = strings.trim_space(rune_range(row, 0, formats_col))
	}
	formats = strings.trim_space(rune_range(row, formats_col, 1 << 30))
	if len(lang) == 0 || len(formats) == 0 {
		return nil
	}
	item.lang = strings.clone(lang, allocator) or_return
	if len(name) > 0 {
		cloned, err := strings.clone(name, allocator)
		if err != nil {
			subtitle_list_item_destroy(&item, allocator)
			return err
		}
		item.name = cloned
	}
	parts := strings.split(formats, ",", context.temp_allocator)
	count := 0
	for part in parts {
		if len(strings.trim_space(part)) > 0 {
			count += 1
		}
	}
	if count > 0 {
		item.formats = make([]string, count, allocator) or_else nil
		if item.formats == nil {
			subtitle_list_item_destroy(&item, allocator)
			return .Out_Of_Memory
		}
		j := 0
		for part in parts {
			trimmed := strings.trim_space(part)
			if len(trimmed) == 0 {
				continue
			}
			cloned, err := strings.clone(trimmed, allocator)
			if err != nil {
				subtitle_list_item_destroy(&item, allocator)
				return err
			}
			item.formats[j] = cloned
			j += 1
		}
	}
	if _, err := append(list, item); err != nil {
		subtitle_list_item_destroy(&item, allocator)
		return err
	}
	return nil
}

/*
Parses the output of `--list-subs`.

The text has up to two sections, introduced by `[info] Available subtitles for`
and `[info] Available automatic captions for`, each followed by a table whose
header names the columns (`Language`, `Name`, `Formats`). Columns are found
through the header, so names with spaces and non-ASCII letters work. Older
versions without a `Name` column are handled as well.

If the output covers several videos, the rows are collected into one list.
Release the result with `subtitles_destroy`.
*/
@(require_results)
parse_subtitle_list :: proc(output: string, allocator := context.allocator) -> (result: Subtitles, err: Error) {
	manual := make([dynamic]Subtitle_List_Item, 0, 8, allocator) or_return
	automatic, auto_err := make([dynamic]Subtitle_List_Item, 0, 8, allocator)
	if auto_err != nil {
		delete(manual)
		return {}, auto_err
	}

	Section :: enum {
		None,
		Manual,
		Automatic,
	}
	section := Section.None
	name_col, formats_col := -1, -1
	in_table := false
	fail: mem.Allocator_Error

	for line in text_lines(output, context.temp_allocator) {
		trimmed_right := strings.trim_right_space(line)
		if len(trimmed_right) == 0 {
			in_table = false
			continue
		}
		if strings.has_prefix(trimmed_right, "[") {
			in_table = false
			switch {
			case strings.contains(trimmed_right, "Available automatic captions for"):
				section = .Automatic
			case strings.contains(trimmed_right, "Available subtitles for"):
				section = .Manual
			}
			continue
		}
		if strings.has_suffix(trimmed_right, "has no automatic captions") || strings.has_suffix(trimmed_right, "has no subtitles") {
			section = .None
			in_table = false
			continue
		}
		if strings.has_prefix(trimmed_right, "Language") {
			lower := strings.to_lower(trimmed_right, context.temp_allocator)
			name_col = strings.index(lower, "name")
			formats_col = strings.index(lower, "formats")
			in_table = section != .None && formats_col > 0
			continue
		}
		if !in_table {
			continue
		}
		target := &manual if section == .Manual else &automatic
		if fail = add_subtitle_row(target, trimmed_right, name_col, formats_col, allocator); fail != nil {
			break
		}
	}
	if fail != nil {
		result = Subtitles {manual = manual[:], automatic = automatic[:]}
		subtitles_destroy(&result, allocator)
		return {}, fail
	}
	return Subtitles {manual = manual[:], automatic = automatic[:]}, nil
}
