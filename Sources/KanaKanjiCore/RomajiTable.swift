/// ローマ字とかなの対応表。
enum RomajiTable {
    /// ローマ字 → かな
    static let kana: [String: String] = build()

    /// 続きを打てばかなになりうる、途中のローマ字（"k"、"ky" など）
    static let prefixes: Set<String> = {
        var result = Set<String>()
        for key in kana.keys {
            for length in 1..<max(key.count, 1) { result.insert(String(key.prefix(length))) }
        }
        return result
    }()

    private static func build() -> [String: String] {
        var table: [String: String] = [:]

        func row(_ consonant: String, _ vowels: String, _ kana: String) {
            for (vowel, value) in zip(vowels, kana.split(separator: " ")) {
                table[consonant + String(vowel)] = String(value)
            }
        }

        row("", "aiueo", "あ い う え お")
        row("k", "aiueo", "か き く け こ")
        row("s", "aiueo", "さ し す せ そ")
        row("t", "aiueo", "た ち つ て と")
        row("n", "aiueo", "な に ぬ ね の")
        row("h", "aiueo", "は ひ ふ へ ほ")
        row("m", "aiueo", "ま み む め も")
        row("y", "aiueo", "や い ゆ いぇ よ")
        row("r", "aiueo", "ら り る れ ろ")
        row("w", "aiueo", "わ うぃ う うぇ を")
        row("g", "aiueo", "が ぎ ぐ げ ご")
        row("z", "aiueo", "ざ じ ず ぜ ぞ")
        row("d", "aiueo", "だ ぢ づ で ど")
        row("b", "aiueo", "ば び ぶ べ ぼ")
        row("p", "aiueo", "ぱ ぴ ぷ ぺ ぽ")
        row("c", "aiueo", "か し く せ こ")
        row("f", "aiueo", "ふぁ ふぃ ふ ふぇ ふぉ")
        row("j", "aiueo", "じゃ じ じゅ じぇ じょ")
        row("q", "aiueo", "くぁ くぃ く くぇ くぉ")
        row("v", "aiueo", "ゔぁ ゔぃ ゔ ゔぇ ゔぉ")

        let youon = [
            "ky": "き", "gy": "ぎ", "sy": "し", "zy": "じ", "jy": "じ", "ty": "ち", "cy": "ち", "dy": "ぢ",
            "ny": "に", "hy": "ひ", "by": "び", "py": "ぴ", "my": "み", "ry": "り", "fy": "ふ", "vy": "ゔ",
        ]
        for (consonant, base) in youon {
            row(consonant, "aiueo", "\(base)ゃ \(base)ぃ \(base)ゅ \(base)ぇ \(base)ょ")
        }
        row("sh", "aiueo", "しゃ し しゅ しぇ しょ")
        row("ch", "aiueo", "ちゃ ち ちゅ ちぇ ちょ")
        row("ts", "aiueo", "つぁ つぃ つ つぇ つぉ")
        row("th", "aiueo", "てゃ てぃ てゅ てぇ てょ")
        row("dh", "aiueo", "でゃ でぃ でゅ でぇ でょ")
        row("wh", "aiueo", "うぁ うぃ う うぇ うぉ")
        row("tw", "aiueo", "とぁ とぃ とぅ とぇ とぉ")
        row("dw", "aiueo", "どぁ どぃ どぅ どぇ どぉ")
        row("kw", "aiueo", "くぁ くぃ くぅ くぇ くぉ")
        row("gw", "aiueo", "ぐぁ ぐぃ ぐぅ ぐぇ ぐぉ")

        for small in ["x", "l"] {
            row(small, "aiueo", "ぁ ぃ ぅ ぇ ぉ")
            row(small + "y", "aiueo", "ゃ ぃ ゅ ぇ ょ")
            table[small + "tu"] = "っ"
            table[small + "tsu"] = "っ"
            table[small + "wa"] = "ゎ"
            table[small + "ka"] = "ヵ"
            table[small + "ke"] = "ヶ"
        }
        table["nn"] = "ん"
        table["n'"] = "ん"
        table["xn"] = "ん"

        // z と組み合わせる矢印
        table["zh"] = "←"
        table["zj"] = "↓"
        table["zk"] = "↑"
        table["zl"] = "→"
        return table
    }

    /// 日本語の文章用に全角にする記号。ここに無い記号・英数字はすべて半角のまま
    static let punctuation: [Character: String] = [
        ",": "、", ".": "。", "-": "ー", "[": "「", "]": "」", "(": "（", ")": "）", "!": "！", "?": "？", ":": "：", "~": "〜", "/": "／",
    ]
}
