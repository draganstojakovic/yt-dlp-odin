#!/usr/bin/env bash
# Builds the release archives of odin-ytdlp.
#
# usage: scripts/package-release.sh <tag> <out-dir>
#
# Only files that are committed in git go into the archives. They are taken
# with `git archive` and an explicit allowlist, so local files that are not
# tracked can never end up in a release. Both archives unpack into a single
# top-level folder named odin-ytdlp-<tag>/.
set -euo pipefail

if [ "$#" -ne 2 ]; then
	echo "usage: $0 <tag> <out-dir>" >&2
	exit 2
fi

tag="$1"
out_arg="$2"

# A tag is used in file names and in a path prefix: keep it boring.
if ! [[ "$tag" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || [[ "$tag" == *..* ]]; then
	echo "error: invalid tag '$tag'" >&2
	exit 2
fi
if [ -z "$out_arg" ] || [[ "$out_arg" == -* ]]; then
	echo "error: invalid output directory '$out_arg'" >&2
	exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(git -C "$script_dir" rev-parse --show-toplevel)"

mkdir -p -- "$out_arg"
out_dir="$(cd "$out_arg" && pwd)"
if [ "$out_dir" = "/" ] || [ "$out_dir" = "$repo_root" ]; then
	echo "error: refusing to write into '$out_dir'" >&2
	exit 2
fi

# Use the tag if it exists, otherwise what is checked out now.
if git -C "$repo_root" rev-parse -q --verify "refs/tags/$tag^{commit}" >/dev/null; then
	ref="refs/tags/$tag"
else
	ref="HEAD"
fi

# Everything that may be released. Nothing else is ever archived.
allowlist=(ytdlp example_app LICENSE README.md SECURITY.md)

name="odin-ytdlp-$tag"
tar_path="$out_dir/$name.tar.gz"
zip_path="$out_dir/$name.zip"
rm -f -- "$tar_path" "$zip_path" "$out_dir/SHA256SUMS.txt"

git -C "$repo_root" archive --format=tar --prefix="$name/" "$ref" -- "${allowlist[@]}" | gzip -n -9 >"$tar_path"
git -C "$repo_root" archive --format=zip --prefix="$name/" -o "$zip_path" "$ref" -- "${allowlist[@]}"

# Last line of defense: every entry must sit inside the top-level folder and
# start with one of the allowlisted names. Nothing else may be archived.
listing="$(tar -tzf "$tar_path")"
while IFS= read -r entry; do
	if [ "$entry" = "$name/" ]; then
		continue
	fi
	case "$entry" in
	"$name"/*) ;;
	*)
		echo "error: entry outside $name/: $entry" >&2
		rm -f -- "$tar_path" "$zip_path"
		exit 1
		;;
	esac
	top="${entry#"$name"/}"
	top="${top%%/*}"
	allowed=0
	for item in "${allowlist[@]}"; do
		if [ "$top" = "$item" ]; then
			allowed=1
		fi
	done
	if [ "$allowed" -ne 1 ]; then
		echo "error: entry is not on the allowlist: $entry" >&2
		rm -f -- "$tar_path" "$zip_path"
		exit 1
	fi
done <<<"$listing"

# Checksums with relative file names.
cd "$out_dir"
if command -v sha256sum >/dev/null 2>&1; then
	sha256sum "$name.tar.gz" "$name.zip" >SHA256SUMS.txt
else
	shasum -a 256 "$name.tar.gz" "$name.zip" >SHA256SUMS.txt
fi

echo "wrote:"
ls -1 "$out_dir"
