#!/usr/bin/env bash
# Starts Helix with this checkout's kreate grammar and queries, without changing the user's
# Helix config.
#
# Helix reads its config from $XDG_CONFIG_HOME/helix. This script builds a config there under
# target/helix/: links to the user's config files and runtime files, the user's
# languages.toml with the kreate language appended, the grammar built from src/, and a link
# to queries/, so query edits show on the next start. Arguments go to `hx` unchanged.

set -euo pipefail

grammar_root="$(cd "$(dirname "$0")/.." && pwd)"
user_config="${XDG_CONFIG_HOME:-$HOME/.config}/helix"
config_home="$grammar_root/target/helix/config"
config="$config_home/helix"

if ! command -v hx >/dev/null; then
  echo "error: hx (Helix) is not on the PATH" >&2
  exit 1
fi

# Rebuilt on every start; it holds only links and generated files.
rm -rf "$config"
mkdir -p "$config/runtime/grammars" "$config/runtime/queries"

# The user's config files (config.toml, themes, ...), except the two this script makes.
if [ -d "$user_config" ]; then
  for entry in "$user_config"/* "$user_config"/.[!.]*; do
    [ -e "$entry" ] || continue
    case "$(basename "$entry")" in
      languages.toml | runtime) continue ;;
    esac
    ln -s "$entry" "$config/"
  done
fi

# The user's own runtime files (grammars, queries, themes), linked one by one, so kreate's
# can be added beside them.
if [ -d "$user_config/runtime" ]; then
  for kind in "$user_config"/runtime/*; do
    [ -d "$kind" ] || continue
    mkdir -p "$config/runtime/$(basename "$kind")"
    for entry in "$kind"/*; do
      [ -e "$entry" ] || continue
      ln -s "$entry" "$config/runtime/$(basename "$kind")/"
    done
  done
fi

# This checkout's grammar and queries replace any kreate files the user has.
rm -rf "$config/runtime/queries/kreate" "$config/runtime/grammars/kreate.so"
ln -s "$grammar_root/queries" "$config/runtime/queries/kreate"
tree-sitter build --output "$config/runtime/grammars/kreate.so" "$grammar_root" >/dev/null

{
  if [ -f "$user_config/languages.toml" ]; then
    cat "$user_config/languages.toml"
    echo
  fi
  cat <<EOF
# Added by tree-sitter-kreate/scripts/helix.sh.
[[language]]
name = "kreate"
scope = "source.kreate"
injection-regex = "^(kreate|krt)$"
file-types = ["krt", "kreate"]
comment-token = "//"
indent = { tab-width = 4, unit = "    " }
soft-wrap = { enable = true }
grammar = "kreate"

[[grammar]]
name = "kreate"
source = { path = "$grammar_root" }
EOF
} >"$config/languages.toml"

exec env XDG_CONFIG_HOME="$config_home" hx "$@"
