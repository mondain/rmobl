#!/usr/bin/env bash
# Fails unless the tag is "v" plus the pubspec.yaml version without its build number.
set -euo pipefail

tag="${1:?usage: check_release_tag.sh TAG}"
pubspec="$(dirname "$0")/../pubspec.yaml"
line="$(grep -E '^version:' "$pubspec" | tr -d '\r')"

pattern='^version:[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?)\+[1-9][0-9]*[[:space:]]*$'
if [[ ! "$line" =~ $pattern ]]; then
    echo "pubspec.yaml version must be MAJOR.MINOR.PATCH+BUILD, got: $line" >&2
    exit 1
fi

expected="v${BASH_REMATCH[1]}"
if [[ "$tag" != "$expected" ]]; then
    echo "Tag $tag does not match pubspec.yaml, expected $expected" >&2
    exit 1
fi
