/*
Package ytdlp is an unofficial, dependency-free wrapper around the `yt-dlp`
command line program.

It builds a safe argument vector, starts `yt-dlp` directly (never through a
shell), streams progress, and decodes the JSON that `yt-dlp` prints into plain
Odin structs.

This package is not affiliated with or endorsed by YouTube, Google LLC or the
`yt-dlp` project. It never downloads or bundles `yt-dlp` or `ffmpeg`. You are
responsible for following copyright law and the terms of the services you use.

# Usage

	client := ytdlp.client_init()
	collection, err := ytdlp.fetch_metadata(&client, {urls = {"https://example.com/video"}})
	if err != nil {
		// handle err
		return
	}
	defer ytdlp.video_collection_destroy(&collection)

# Ownership

Every procedure that allocates takes an `allocator` argument that defaults to
`context.allocator`. Results are owned by the caller and must be released with
the matching `*_destroy` procedure, using the same allocator. Values passed in
(such as `Options`) are only borrowed for the duration of the call.

# Errors

Procedures return `(value, Error)`. Nothing in this package panics on bad
input, a missing executable, malformed JSON or a failing process. An `Error`
holds an owned string only for `Process_Failed`. Release it with
`error_destroy`.

# Layout

	options.odin       Options and Client configuration
	validate.odin      URL, path and argument checks
	argv.odin          pure argument vector builders
	process.odin       child process runner and binary lookup
	metadata.odin      JSON decoding into entities
	progress.odin      progress line decoding
	table_parser.odin  parsers for tabular yt-dlp output
	client.odin        high level API
*/
package ytdlp
