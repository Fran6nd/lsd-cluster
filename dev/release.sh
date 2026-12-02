#!/bin/sh
# dev/release.sh -- cut a release: version, commit, tag, push
#
# Versions are the date plus a counter, as lsd-docker's: 2026.12.03.1.
# Pushing the tag is what makes CI test and publish the image
# (.github/workflows/ci.yml).
set -eu
cd "$(dirname "$0")/.."

[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "release from main" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "commit or stash your changes first" >&2; exit 1; }

git fetch --tags --quiet origin
today=$(date +%Y.%m.%d)
n=1
while git rev-parse -q --verify "refs/tags/v$today.$n" >/dev/null; do
	n=$((n + 1))
done
version=$today.$n

printf '%s\n' "$version" > VERSION
git add VERSION
git commit -q -m "release $version"
git tag -a "v$version" -m "lsd-cluster $version"
git push -q origin main "v$version"
echo "released $version: CI publishes the image"
