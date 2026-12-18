package ytdlp

// Kind of a progress event.
Progress_Status :: enum {
	Unknown,
	// Bytes are being transferred.
	Downloading,
	// A file finished downloading.
	Finished,
	// The download of a file failed.
	Error,
	// A post-processor (merge, audio extraction, ...) started.
	Postprocess_Started,
	// A post-processor finished.
	Postprocess_Finished,
}

/*
One decoded progress line.

Numeric fields that `yt-dlp` did not report are -1. Strings borrow from a
temporary buffer: copy them if you need them after the callback returns.
*/
Progress_Event :: struct {
	status:                Progress_Status,
	downloaded_bytes:      i64,
	total_bytes:           i64,
	total_bytes_estimate:  i64,
	// Bytes per second.
	speed:                 f64,
	// Seconds remaining.
	eta:                   f64,
	// Seconds since the download started.
	elapsed:               f64,
	fragment_index:        int,
	fragment_count:        int,
	filename:              string,
	// Name of the post-processor for the two `Postprocess_*` statuses.
	postprocessor:         string,
}
