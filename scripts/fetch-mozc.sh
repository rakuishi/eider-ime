#!/bin/bash
# Mozc の公開辞書を build/mozc に取得する。内容が変わらないよう版を固定し、チェックサムを確かめる
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
revision=83e3c2bc7dd937cdfaeefc12dffce68a1e4a58bb
base="https://raw.githubusercontent.com/google/mozc/$revision/src/data"
mkdir -p "$root/build/mozc"
cd "$root/build/mozc"
if ! shasum -a 256 --status -c "$root/scripts/mozc.sha256" 2>/dev/null; then
	curl -sSf --parallel --remote-name-all \
		"$base"/dictionary_oss/dictionary0[0-9].txt \
		"$base"/dictionary_oss/{connection_single_column.txt,id.def,evaluation.tsv,aux_dictionary.tsv,dictionary_filter.tsv,README.txt} \
		"$base"/rules/boundary.def
	shasum -a 256 --quiet -c "$root/scripts/mozc.sha256"
fi
touch .fetched
