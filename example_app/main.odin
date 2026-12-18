// A small command line demo of the `ytdlp` package.
//
// Build and run from the repository root:
//
//	odin run example_app -collection:lib=. -- version
//	odin run example_app -collection:lib=. -- extractors
//	odin run example_app -collection:lib=. -- info <url>
//	odin run example_app -collection:lib=. -- download <url> <directory>
//
// Pass only URLs you are allowed to access and download.
package main

import "core:fmt"
import "core:os"
import "lib:ytdlp"

USAGE :: `usage:
  example_app version
  example_app extractors
  example_app info <url>
  example_app download <url> <directory>

Needs the yt-dlp program in PATH (for example installed with pipx).`

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln(USAGE)
		os.exit(2)
	}

	client := ytdlp.client_init()
	client.progress_proc = print_progress

	ok := false
	switch os.args[1] {
	case "version":
		ok = run_version(&client)
	case "extractors":
		ok = run_extractors(&client)
	case "info":
		if len(os.args) == 3 {
			ok = run_info(&client, os.args[2])
		} else {
			fmt.eprintln(USAGE)
			os.exit(2)
		}
	case "download":
		if len(os.args) == 4 {
			ok = run_download(&client, os.args[2], os.args[3])
		} else {
			fmt.eprintln(USAGE)
			os.exit(2)
		}
	case:
		fmt.eprintln(USAGE)
		os.exit(2)
	}
	if !ok {
		os.exit(1)
	}
}

// Prints an error and releases it.
report :: proc(what: string, err: ytdlp.Error) {
	err := err
	text := ytdlp.error_string(err)
	fmt.eprintfln("%s failed: %s", what, text)
	delete(text)
	ytdlp.error_destroy(&err)
}

// The progress callback. Strings in the event are only valid during the call.
print_progress :: proc(data: rawptr, event: ytdlp.Progress_Event) {
	#partial switch event.status {
	case .Downloading:
		if event.total_bytes > 0 {
			percent := f64(event.downloaded_bytes) * 100 / f64(event.total_bytes)
			fmt.printf("\r%5.1f%%  %d / %d bytes", percent, event.downloaded_bytes, event.total_bytes)
		} else {
			fmt.printf("\r%d bytes", event.downloaded_bytes)
		}
	case .Finished:
		fmt.println()
	case .Postprocess_Started:
		fmt.printfln("post-processing: %s", event.postprocessor)
	}
}

run_version :: proc(client: ^ytdlp.Client) -> bool {
	version, err := ytdlp.version(client)
	if err != nil {
		report("version", err)
		return false
	}
	defer delete(version)
	fmt.printfln("yt-dlp %s", version)
	return true
}

run_extractors :: proc(client: ^ytdlp.Client) -> bool {
	list, err := ytdlp.list_extractors(client, false)
	if err != nil {
		report("list extractors", err)
		return false
	}
	defer ytdlp.extractors_destroy(list)
	fmt.printfln("%d extractors, first ten:", len(list))
	for extractor in list[:min(10, len(list))] {
		fmt.printfln("  %s", extractor.name)
	}
	return true
}

run_info :: proc(client: ^ytdlp.Client, url: string) -> bool {
	urls := []string{url}
	collection, err := ytdlp.fetch_metadata(client, ytdlp.Options{urls = urls})
	if err != nil {
		report("metadata", err)
		return false
	}
	defer ytdlp.video_collection_destroy(&collection)

	if collection.is_playlist {
		fmt.printfln("playlist: %s (%d videos)", collection.title, len(collection.videos))
	}
	for video in collection.videos {
		if len(video.error) > 0 {
			fmt.printfln("%s: failed: %s", video.id, video.error)
			continue
		}
		fmt.printfln("%s: %s (%.0f s, %d formats)", video.id, video.title, video.duration, len(video.formats))
	}
	return true
}

run_download :: proc(client: ^ytdlp.Client, url: string, directory: string) -> bool {
	urls := []string{url}
	options := ytdlp.Options {
		urls            = urls,
		download_path   = directory,
		output_template = "%(title)s [%(id)s].%(ext)s",
	}
	collection, err := ytdlp.download(client, options)
	if err != nil {
		report("download", err)
		return false
	}
	defer ytdlp.video_collection_destroy(&collection)

	for video in collection.videos {
		if len(video.error) > 0 {
			fmt.eprintfln("%s: failed: %s", video.id, video.error)
		} else {
			fmt.printfln("saved: %s", video.filename)
		}
	}
	return true
}
