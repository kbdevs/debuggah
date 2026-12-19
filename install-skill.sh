#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
source_dir="$repo/skills/debuggah"
target="${CODEX_HOME:-$HOME/.codex}/skills/debuggah"
test -f "$source_dir/SKILL.md"
mkdir -p "$(dirname "$target")"
if [ -L "$target" ] && [ "$(readlink "$target")" = "$source_dir" ]; then
    printf 'Debuggah is already installed at %s\n' "$target"
    exit 0
fi
if [ -e "$target" ] || [ -L "$target" ]; then
    printf 'An existing skill occupies %s. No files changed.\n' "$target" >&2
    exit 1
fi
ln -s "$source_dir" "$target"
printf 'Installed Debuggah at %s. Open a new Codex session to use it.\n' "$target"
