# EiderIME

日常の入力で使う機能だけに絞った、軽くてシンプルな macOS 用日本語 IME です。名前の由来は、軽い羽毛で知られるケワタガモ（Eider）です。英数字とスペースは常に半角で入力されます。

## インストール

1. `make install`
2. 初回だけ、ログアウトしてログインし直す
3. 「システム設定 > キーボード > 入力ソース」で「日本語（EiderIME）」を追加

## 操作

| 操作 | 機能 |
|---|---|
| Option+X | カタカナにする、もう一度でひらがな |
| `zh` `zj` `zk` `zl` | ← ↓ ↑ → |
| ← → | 変換中に文節を移動 |
| Shift+← → | 変換する範囲を変える |
| Shift+英字 | 英字のまま入力（例：`GitHub`） |
| `(` や `「` の後にスペース | ほかの括弧に変える |
| `...` の後にスペース | … |

## 変換の仕組み

1. [Mozc](https://github.com/google/mozc) の辞書から、読みに合う単語を集め、見込みのあるものに絞る
2. 前の文も含めた文全体の自然さ（[shunti IME](https://github.com/shuntilettuce/Japanese-IME-for-HarmonyOS-next) の小さなモデル S9）から、単語ごとに点を付け、一番良い文を組み立てる
3. 言葉の相性（[日本語ウェブコーパス 2010](https://www.s-yata.jp/corpus/nwc2010/ngrams/) の集計）も見て、一番目を決める

すべて Mac の中で処理し、入力した文字を外部に送ることはありません。前の文は、変換を始めるときに同じ段落の 20 文字までを読むだけで、保存もしません。

| 速さ | メモリ | アプリの大きさ | 精度 |
|---|---|---|---|
| 20 文字で約 0.9ms | 約 25MB | 約 56MB | 614 問中 522 問正解（Mozc は 467 問） |

Apple M4 で測定。精度は [Mozc の評価用データ](https://github.com/google/mozc/blob/83e3c2bc7dd937cdfaeefc12dffce68a1e4a58bb/src/data/dictionary_oss/evaluation.tsv)で、数字を半角にそろえて採点しています。

仕組みを順に足すと、次のように変わります。

| 仕組み | 正解（614 問） | 20 文字の速さ |
|---|---|---|
| Mozc の辞書だけ | 457 | 約 0.04ms |
| ＋ 文全体の自然さ（S9） | 519 | 約 0.9ms |
| ＋ 言葉の相性（コーパス） | 522 | 約 0.9ms |

## 開発

| コマンド | 内容 |
|---|---|
| `make test` | テスト |
| `make try` | 小さなウィンドウで実際に入力してみる |
| `make convert` | 変換をコマンドで試す |
| `make bench` | 変換の速さ・メモリ・精度を測る |

## ライセンス

[MIT License](LICENSE) です。使っているデータとモデルのライセンスは [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) にあり、アプリにも同梱しています。
