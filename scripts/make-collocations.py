#!/usr/bin/env python3
"""「写真 を 撮る」のような言葉の相性を、日本語ウェブコーパス 2010 の 3-gram から集計する。

結果の collocations.tsv.gz はリポジトリに入れてあるので、作り直すときだけ実行する（約 234MB をダウンロードする）。
出力は 名詞、助詞、漢字で始まる語の漢字部分、点数（大きいほど一緒に使われやすい）。
"""
import gzip, lzma, math, re, subprocess
from collections import Counter
from multiprocessing import Pool
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "build/nwc2010"
OUTPUT = ROOT / "Sources/DictionaryBuilder/collocations.tsv.gz"
URL = "https://s3-ap-northeast-1.amazonaws.com/nwc2010-ngrams/word/over99/3gms/3gm-000[0-5].xz"
PARTICLES = {"を", "が", "に", "で", "は", "も", "と", "の", "へ", "から", "まで"}
NOUN = re.compile("[一-龥々ァ-ヺー]+")
KANJI = re.compile("[一-龥々]+")
MINIMUM = 1000  # これより少ない組は使わない
WEIGHT = 200  # 相性（相互情報量）を変換のコストに直す倍率。0〜600 で測って、200〜250 が一番良かった


def count(path):
    result = Counter()
    with lzma.open(path, "rt", encoding="utf-8") as lines:
        for line in lines:
            words, _, number = line.rstrip("\n").partition("\t")
            words = words.split(" ")
            if len(words) == 3 and words[1] in PARTICLES and NOUN.fullmatch(words[0]) and (kanji := KANJI.match(words[2])):
                result[words[0], words[1], kanji[0][:4]] += int(number)
    return result


if __name__ == "__main__":
    CACHE.mkdir(parents=True, exist_ok=True)
    checksums = ["shasum", "-a", "256", "--status", "-c", str(ROOT / "scripts/nwc2010.sha256")]
    if subprocess.run(checksums, cwd=CACHE).returncode != 0:
        subprocess.run(["curl", "-fsS", "--parallel", "--remote-name-all", URL], cwd=CACHE, check=True)
        subprocess.run(checksums, cwd=CACHE, check=True)
    with Pool(6) as pool:
        total = sum(pool.map(count, sorted(CACHE.glob("3gm-*.xz"))), Counter())
    pairs = {key: number for key, number in total.items() if number >= MINIMUM}
    left, right = Counter(), Counter()
    for (noun, particle, kanji), number in pairs.items():
        left[noun, particle] += number
        right[particle, kanji] += number
    everything = sum(pairs.values())
    rows = []
    for (noun, particle, kanji), number in sorted(pairs.items()):
        score = round(WEIGHT * math.log(number * everything / (left[noun, particle] * right[particle, kanji])))
        # 「は」は話題を示すだけで、直後の言葉と関係ないことが多い（「この機能は来週…」が「昨日は来…」に引かれる）
        if score > 0 and particle != "は":
            rows.append(f"{noun}\t{particle}\t{kanji}\t{score}\n")
    with open(OUTPUT, "wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as file:
        file.write("".join(rows).encode())
    print(f"{len(rows)} 組 → {OUTPUT.name}（{OUTPUT.stat().st_size / 1_000_000:.1f}MB）")
