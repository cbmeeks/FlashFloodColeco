#!/usr/bin/env bash
# Usage: tools/new-project.sh <folder-name> [rom-name]
#   tools/new-project.sh space-dig space_dig
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
folder="${1:?usage: tools/new-project.sh <folder-name> [rom-name]}"
name="${2:-${folder//-/_}}"
dest="$root/$folder"
[[ -e "$dest" ]] && { echo "$dest already exists" >&2; exit 1; }
cp -r "$root/template" "$dest"
sed -i "s/^NAME = .*/NAME = $name/" "$dest/Makefile"
echo "Created $dest (ROM: build/$name.col)"
