package ytdlp

import "core:os"
import "core:testing"

// Live checks against the real yt-dlp on this machine. They never run in a
// normal `odin test`. Enable them with `YTDLP_LIVE_TEST=1`.
//
// They only ask yt-dlp about itself (`--version`, `--list-extractors`,
// `--extractor-descriptions`). A URL is probed only if you pass one at run
// time in `YTDLP_LIVE_URL`. No URL is written into this repository.

@(private = "file")
live_enabled :: proc() -> bool {
	value, found := os.lookup_env("YTDLP_LIVE_TEST", context.temp_allocator)
	return found && value == "1"
}

@(test)
test_live_version :: proc(t: ^testing.T) {
	if !live_enabled() {
		return
	}
	client := client_init()
	v, err := version(&client)
	defer delete(v)
	testing.expect(t, err == nil)
	testing.expect(t, len(v) > 0)
}

@(test)
test_live_list_extractors :: proc(t: ^testing.T) {
	if !live_enabled() {
		return
	}
	client := client_init()
	plain, err := list_extractors(&client)
	defer extractors_destroy(plain)
	testing.expect(t, err == nil)
	testing.expect(t, len(plain) > 100)

	described, err2 := list_extractors(&client, true)
	defer extractors_destroy(described)
	testing.expect(t, err2 == nil)
	testing.expect(t, len(described) > 100)
	with_text := 0
	for e in described {
		if len(e.description) > 0 {
			with_text += 1
		}
	}
	testing.expect(t, with_text > 50)
}

@(test)
test_live_probe_user_supplied_url :: proc(t: ^testing.T) {
	if !live_enabled() {
		return
	}
	url, found := os.lookup_env("YTDLP_LIVE_URL", context.temp_allocator)
	if !found || len(url) == 0 {
		return
	}
	client := client_init()
	urls := [?]string {url}
	c, err := fetch_metadata(&client, {urls = urls[:]})
	defer video_collection_destroy(&c)
	testing.expect(t, err == nil)
	testing.expect(t, len(c.videos) > 0)
}
