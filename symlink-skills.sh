#!/usr/bin/env bash
# Symlinks every skill in this repo's skills/ folder into ~/.claude/skills.
#
# Safe to rerun:
#   - Already-correct symlinks are left alone.
#   - Stale symlinks (pointing elsewhere) are replaced.
#   - Real files/dirs at the destination cause an error; remove them manually first.
#
# Usage: bash symlink-skills.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$SCRIPT_DIR/skills"
DST_DIR="$HOME/.claude/skills"

mkdir -p "$DST_DIR"

echo "Linking skills from $SRC_DIR into $DST_DIR..."
for src in "$SRC_DIR"/*/; do
  src="${src%/}"
  dst="$DST_DIR/$(basename "$src")"

  if [ -L "$dst" ]; then
    current="$(readlink "$dst")"
    if [ "$current" = "$src" ]; then
      echo "  ok (already linked): $dst"
      continue
    fi
    echo "  replacing stale symlink: $dst -> $current"
    rm "$dst"
  elif [ -e "$dst" ]; then
    echo "  ERROR: $dst exists and is not a symlink; remove it manually first"
    exit 1
  fi

  ln -s "$src" "$dst"
  echo "  linked: $dst -> $src"
done
echo "Done."
