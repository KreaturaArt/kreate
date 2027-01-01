#!/usr/bin/env bash
# Prints the path of a `ziggy` command built from the Ziggy that kreate pins: the `.ziggy`
# dependency of ../kreate/build.zig.zon, KreaturaArt's fork (spec decision 85). The fork has
# no releases, so check-data can't install it as a tool; one pin serves both.
#
# The package is fetched into Zig's package folder ($ZIG_LOCAL_PKG_DIR, which mise sets and
# CI caches), and built once per hash under target/ziggy/HASH/; a later call only prints the
# path. What the build writes goes there and to Zig's caches, never into the package. It is a
# Debug build, in seconds rather than a minute and a half: checking a few files is its only use.

set -euo pipefail

grammar_root="$(cd "$(dirname "$0")/.." && pwd)"
manifest="$(dirname "$grammar_root")/kreate/build.zig.zon"

# The dependency's two lines: `.url = "…"` and `.hash = "…"` after `.ziggy = .{`.
entry="$(sed -n '/^ *\.ziggy = \.{/,/^ *},/p' "$manifest")"
url="$(printf '%s\n' "$entry" | sed -n 's/^ *\.url = "\(.*\)",$/\1/p')"
hash="$(printf '%s\n' "$entry" | sed -n 's/^ *\.hash = "\(.*\)",$/\1/p')"
if [ -z "$url" ] || [ -z "$hash" ]; then
  echo "ziggy.sh: no .ziggy url and hash in $manifest" >&2
  exit 1
fi

prefix="$grammar_root/target/ziggy/$hash"
command="$prefix/bin/ziggy"
if [ -x "$command" ]; then
  echo "$command"
  exit 0
fi

fetched="$(zig fetch "$url")"
if [ "$fetched" != "$hash" ]; then
  echo "ziggy.sh: $url is $fetched, but build.zig.zon pins $hash" >&2
  exit 1
fi
package="${ZIG_LOCAL_PKG_DIR:?ziggy.sh: ZIG_LOCAL_PKG_DIR is unset; run it through mise}/$hash"
(cd "$package" && zig build --prefix "$prefix" >&2)
echo "$command"
