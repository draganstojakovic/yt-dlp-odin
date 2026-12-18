# Security policy and threat model

`odin-ytdlp` is a thin wrapper that launches the `yt-dlp` command line tool as
a child process. This document describes what the library does to keep that
safe, and what it deliberately leaves to the caller.

## Reporting a vulnerability

Please open a private security advisory with the repository host, or contact
the maintainer by email. Do not post exploit details in public issues.

## Assets and trust boundaries

- **Caller-supplied values** (URLs, paths, templates, format selectors, extra
  arguments) may come from untrusted input such as a web form or a chat
  command. The library treats them as untrusted.
- **The `yt-dlp` executable and its Python environment** are trusted. The
  library does not download, verify or update them.
- **Remote servers** that `yt-dlp` contacts are untrusted. The library parses
  their JSON output defensively, but it does not sandbox `yt-dlp` itself.

## What the library enforces

1. **No shell, ever.** The child is started directly from an argument vector
   through `core:os`. No `sh -c`, `cmd /c` or PowerShell is involved, so shell
   metacharacters in values have no special meaning.
2. **No ambient configuration.** `--ignore-config` is always passed, so a
   user or system `yt-dlp.conf` cannot add `--exec` or other options. Setting
   `Client.allow_custom_config` removes it. That switch is documented as
   unsafe.
3. **No command execution hooks.** `--no-exec` and `--no-exec-before-download`
   are always passed.
4. **Option termination.** `--` is placed immediately before the URL operands,
   so a URL that starts with `-` cannot become an option.
5. **Joined option values.** Caller-supplied values are passed as
   `--name=value` so a value that begins with `-` cannot be read as another
   option.
6. **URL allowlist.** URLs must be `http://` or `https://` with a host. Empty
   strings, whitespace, control characters, a leading `-` and other schemes
   (for example `file://`) are rejected. `Client.allow_non_http_urls` is an
   explicit opt-in.
7. **NUL rejection.** NUL bytes are rejected in every path, binary override,
   template and argument.
8. **Unsafe `extra_args` are blocked.** Raw extra arguments are validated
   against a denylist of options that run programs or load code (`--exec`,
   `--config-locations`, `--plugin-dirs`, `--external-downloader`,
   `--netrc-cmd`, `--ffmpeg-location` and others). Abbreviated spellings are
   caught as well. `Client.allow_unsafe_args` disables the check.
9. **Secrets stay out of the library.** `cookies_path` is only a path that is
   handed to `yt-dlp`. The file is never read, copied or logged by this
   library. Debug output contains the lines `yt-dlp` printed, so enable
   `debug_proc` with care if your arguments contain credentials.
10. **No network access of its own.** The library does not open sockets, and
    it does not download or bundle `yt-dlp`, `ffmpeg` or any JavaScript runtime.

## Known limits

- `yt-dlp` may load plugins from its default plugin directories. Set
  `Client.disable_plugins` to add `--no-plugin-dirs`. It needs a recent
  `yt-dlp`.
- Output templates and download paths decide where files are written. Validate
  them yourself if they come from untrusted users, for example by forcing a
  fixed download directory.
- A malicious `yt-dlp` binary or a malicious `PATH` entry can do anything. Set
  `Client.bin_path` to an absolute path in hostile environments.
- Windows behaviour is covered by cross-compilation checks and CI. It has not
  been run by the maintainer on a Windows machine.

## Responsible use

This is an unofficial wrapper. It has no affiliation with YouTube, Google LLC
or the `yt-dlp` project. It is not designed to bypass DRM, paywalls, access
controls or geo-restrictions. You are responsible for complying with copyright
law and the terms of the services you access.
