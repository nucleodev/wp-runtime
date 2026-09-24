#!/usr/bin/env bash

#MISE description="Run ShellCheck on all project shell scripts"

set -euo pipefail

shell_files=()

# Find all Git-tracked files and identify shell scripts by shebang or extension
while IFS= read -r -d '' file; do
    [[ -f "$PROJECT_ROOT/$file" ]] || continue

    if head -n 1 "$PROJECT_ROOT/$file" | grep -Eq '^#!.*\b(bash|sh|env bash|env sh)\b'; then
        shell_files+=("$PROJECT_ROOT/$file")
    elif [[ "$file" == *.sh ]]; then
        shell_files+=("$PROJECT_ROOT/$file")
    fi
done < <(git -C "$PROJECT_ROOT" ls-files -z)

if [[ "${#shell_files[@]}" -eq 0 ]]; then
    echo "No shell files found"
    exit 0
fi

#for file in "${shell_files[@]}"; do
#    echo "- $file"
#done

shellcheck -x "${shell_files[@]}"
