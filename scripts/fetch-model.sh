#!/bin/bash
# 候補を選ぶモデル（shuntelligence S9、約 8MB）を build/sentence.model に取得し、チェックサムを確かめる
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
url="https://github.com/shuntilettuce/Japanese-IME-for-HarmonyOS-next/releases/download/shuntelligence-v9/kkc_model_s9v5.bin"
sha256=38bb28a57010e73b3f45db02c40fe0527c091139f89f083d01c78f19d5999dca
model="$root/build/sentence.model"
mkdir -p "$root/build"
if ! echo "$sha256  $model" | shasum -a 256 --status -c 2>/dev/null; then
	curl -sSfL -o "$model.download" "$url"
	echo "$sha256  $model.download" | shasum -a 256 --quiet -c
	mv "$model.download" "$model"
fi
touch "$model"
