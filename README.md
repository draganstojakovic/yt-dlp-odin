# odin-ytdlp

An unofficial wrapper library for the [`yt-dlp`](https://github.com/yt-dlp/yt-dlp)
command line program, written in [Odin](https://odin-lang.org). The Odin
package is called `ytdlp`.

It builds a safe argument list, starts `yt-dlp` as a child process (never
through a shell), streams progress, and decodes the JSON output into plain
structs. It uses only `base:` and `core:`. There are no third-party
dependencies.

> **Not affiliated.** This project is not affiliated with, authorized by or
> endorsed by YouTube, Google LLC or the `yt-dlp` project. It does not include
> or download `yt-dlp`, `ffmpeg` or any other program. You are solely
> responsible for obeying copyright law and the terms of the services you
> access. See [Legal](#legal).

## Features

- `Client` and `Options` are plain structs. Build them with compound literals.
- `version`, `fetch_metadata`, `download`, `download_files`, `list_extractors`
  and `list_subtitles`.
- Metadata for single videos and playlists, including formats, thumbnails,
  subtitles, automatic captions, comments and categories. Unknown or missing
  fields never cause a panic.
- Live progress as typed `Progress_Event` values, read from JSON lines instead
  of the console progress bar.
- Final file paths of downloads, also with spaces and Unicode.
- Timeout, cancellation through a flag, and no pipe deadlocks on large output.
- A `Runner_Proc` hook to replace process execution, for tests or sandboxes.
- Safe defaults (see [Security](#security-defaults)).

## Requirements

- Odin `dev-2026-12` or newer. The library uses `core:os` (not `core:os/old`).
- `yt-dlp` on `PATH`, or a path you give in `Client.bin_path`. A common way to
  install it is `pipx install yt-dlp`.
- Optional: `ffmpeg`, which `yt-dlp` needs to merge formats or extract audio.
  This library never needs it at compile time. Without it, `yt-dlp` reports an
  error that you get back as `Process_Failed`.

## Install

Download the `.tar.gz` (Linux and macOS) or the `.zip` (Windows) from the
releases page and unpack it. Both contain one folder, `odin-ytdlp-<tag>/`.

```sh
tar xzf odin-ytdlp-v0.1.1.tar.gz
```

```sh
odin build my_app -collection:lib=odin-ytdlp-v0.1.1
```

In your code:

```odin
import "lib:ytdlp"
```

You can also copy the `ytdlp/` folder into your own project and import it by
path. Verify the download with `SHA256SUMS.txt`.

## Usage

```odin
package main

import "core:fmt"
import "lib:ytdlp"

main :: proc() {
	client := ytdlp.client_init()

	// Metadata only. Nothing is written to disk.
	urls := []string{"https://example.com/some/video"}
	collection, err := ytdlp.fetch_metadata(&client, ytdlp.Options{urls = urls})
	if err != nil {
		text := ytdlp.error_string(err)
		defer delete(text)
		fmt.eprintln("failed:", text)
		ytdlp.error_destroy(&err)
		return
	}
	defer ytdlp.video_collection_destroy(&collection)

	for video in collection.videos {
		fmt.println(video.id, video.title, video.duration)
	}
}
```

Downloading with progress:

```odin
client := ytdlp.client_init()
client.timeout = 30 * time.Minute
client.progress_proc = proc(data: rawptr, event: ytdlp.Progress_Event) {
	if event.status == .Downloading && event.total_bytes > 0 {
		fmt.printfln("%d / %d", event.downloaded_bytes, event.total_bytes)
	}
}

collection, err := ytdlp.download(&client, ytdlp.Options{
	urls            = urls,
	download_path   = "downloads",
	output_template = "%(title)s [%(id)s].%(ext)s",
	format          = "bestvideo+bestaudio/best",
	playlist_mode   = .No_Playlist,
})
```

If a playlist partly fails, `download` and `fetch_metadata` still succeed.
The failed items have `Video.error` set, and unmatched error lines are in
`Video_Collection.errors`. If nothing succeeded you get `Process_Failed`.

Other calls:

```odin
version, _ := ytdlp.version(&client)                      // delete(version)
list, _    := ytdlp.list_extractors(&client, true)        // extractors_destroy(list)
subs, _    := ytdlp.list_subtitles(&client, opts)         // subtitles_destroy(&subs)
```

A runnable demo is in [`example_app`](example_app/main.odin):

```sh
odin run example_app -collection:lib=. -- version
odin run example_app -collection:lib=. -- info <url>
```

## Ownership and allocators

- Every procedure that allocates takes `allocator := context.allocator`.
- Results belong to the caller. Release them with the matching destroy
  procedure and the same allocator: `video_collection_destroy`,
  `video_destroy`, `subtitles_destroy`, `extractors_destroy`,
  `download_result_destroy`, `argv_destroy`, `run_result_destroy`.
- `Options` and `Client` are only borrowed. The library never keeps or frees
  your strings.
- An `Error` owns memory only in the `Process_Failed` case (a stderr excerpt).
  `error_destroy(&err)` is always safe to call.
- Strings in a `Progress_Event` are valid only inside the callback.
- Nothing panics on bad input, a missing binary, malformed JSON or a failing
  process. Every failure comes back as an `Error`.

## Errors

`Error` is a union: `No_Url_Provided`, `No_Download_Path_Provided`,
`Executable_Not_Found`, `Invalid_Argument`, `Invalid_Url`, `Invalid_Path`,
`Timeout`, `Process_Start_Failed`, `Process_Failed` (exit code and stderr
excerpt), `Metadata_Parse_Failed`, `File_Error`, `Cancelled`, plus
`mem.Allocator_Error` and `os.Error`.

## Security defaults

See [SECURITY.md](SECURITY.md) for the full threat model. In short:

- The child is started from an argument list. No shell is ever used.
- `--ignore-config`, `--no-exec` and `--no-exec-before-download` are always
  passed. `Client.allow_custom_config` removes `--ignore-config` and is unsafe.
- URLs come after `--`, and must be `http` or `https` unless you set
  `Client.allow_non_http_urls`.
- Values are passed as `--name=value`. NUL bytes and control characters are
  rejected. `Options.extra_args` is checked against a list of options that run
  programs or load code.
- `cookies_path` is passed as a path. The file is never read or logged.

## Development

```sh
make check        # type check library and example with all vet flags
make test         # offline unit tests, no network and no yt-dlp needed
make test-asan    # the same tests with AddressSanitizer
make test-live    # opt-in: runs the real yt-dlp for --version and extractors
make package      # builds dist/ archives from committed files
```

`make test-live` sets `YTDLP_LIVE_TEST=1`. It asks `yt-dlp` only about itself.
Set `YTDLP_LIVE_URL` yourself if you also want it to probe one URL. No URLs of
third-party media are stored in this repository, and the tests use only
made-up data.

## Legal

This is a thin wrapper. It is not designed to get around DRM, paywalls, access
controls or geo-restrictions, and it does not document how to do so. Using
`yt-dlp` on content you have no right to copy may be against the law or the
terms of the service. That responsibility is yours.

The API is modeled on the capabilities of
[`norkunas/youtube-dl-php`](https://github.com/norkunas/youtube-dl-php)
(MIT), used only as a reference for what such a wrapper offers. No code was
copied from it. `yt-dlp` is a separate project, used only through its command
line.

## License

MIT. See [LICENSE](LICENSE).
