ODIN  ?= odin
FLAGS := -vet -strict-style -vet-tabs -disallow-do -warnings-as-errors
EXTRA := -vet-using-param -vet-cast -vet-style -vet-semicolon
TAG   ?= dev

LIVE_TESTS := ytdlp.test_live_version,ytdlp.test_live_list_extractors,ytdlp.test_live_probe_user_supplied_url

.PHONY: check test test-asan test-live package clean

# Type check the library and the example with every vet flag.
check:
	$(ODIN) check ytdlp $(FLAGS) $(EXTRA) -no-entry-point
	$(ODIN) check example_app $(FLAGS) $(EXTRA) -collection:lib=.

# Offline unit tests. They never need yt-dlp or a network.
test:
	$(ODIN) test ytdlp $(FLAGS)

# The same tests with AddressSanitizer (Linux and macOS).
test-asan:
	$(ODIN) test ytdlp $(FLAGS) -debug -sanitize:address

# Opt-in checks against the yt-dlp on this machine: --version and the
# extractor lists only. Set YTDLP_LIVE_URL to also probe one URL of your choice.
test-live:
	YTDLP_LIVE_TEST=1 $(ODIN) test ytdlp $(FLAGS) -define:ODIN_TEST_NAMES=$(LIVE_TESTS)

# Build release archives of the committed files into dist/.
package:
	bash scripts/package-release.sh $(TAG) dist

clean:
	rm -rf dist
