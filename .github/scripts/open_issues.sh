#!/bin/bash
# Opens an issue for each finding of engine/tools/protocolwatch that has none yet:
# open_issues.sh <findings.json>. It needs GITHUB_TOKEN and GITHUB_REPOSITORY.
set -euo pipefail
findings=$1
titles=$(gh issue list --repo "$GITHUB_REPOSITORY" --state all --label protocol-change --limit 1000 --json title --jq '.[].title')
body=$(mktemp)
trap 'rm -f "$body"' EXIT

count=$(jq length "$findings")
for ((i = 0; i < count; i++)); do
	key=$(jq -r ".[$i].key" "$findings")
	if grep --quiet --fixed-strings "($key)" <<<"$titles"; then
		echo "$key is reported already"
		continue
	fi
	labels=$(jq -r ".[$i].labels[]" "$findings")
	while read -r label; do
		gh label create "$label" --repo "$GITHUB_REPOSITORY" --color D4A017 --force
	done <<<"$labels"
	jq -r ".[$i].body" "$findings" >"$body"
	gh issue create --repo "$GITHUB_REPOSITORY" --title "$(jq -r ".[$i].title" "$findings")" \
		--label "$(paste -sd, - <<<"$labels")" --body-file "$body"
done
