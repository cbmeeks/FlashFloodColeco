#!/usr/bin/env bash
# Usage: tools/build.sh <file-open-in-editor> [make target]
# Finds the project folder (the nearest folder with a Makefile, below the
# workspace root) that contains the file, and runs make there.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
file="${1:-}"
target="${2:-}"

if [[ -z "$file" ]]; then
	echo "Open a file from the project you want to build first." >&2
	exit 1
fi

dir="$(cd "$(dirname "$file")" 2>/dev/null && pwd)" || { echo "No such folder: $file" >&2; exit 1; }
while [[ "$dir" != "$root" && "$dir" == "$root"/* ]]; do
	if [[ -f "$dir/Makefile" && "$dir" != "$root/common" && "$dir" != "$root/template" ]]; then
		echo "== $(basename "$dir") =="
		exec make -C "$dir" --no-print-directory $target
	fi
	dir="$(dirname "$dir")"
done

echo "The open file isn't inside a project folder (e.g. flash-flood/). Open one of its files and try again." >&2
exit 1
