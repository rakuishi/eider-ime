/// 「写真を撮る」「薬が効く」のような言葉の相性に点を付ける。同じ読みの漢字を選び分けるのに使う。
struct Collocation {
    private static let longestNoun = 12
    private static let longestKanji = 4

    let dictionary: SystemDictionary

    /// 文中の「名詞 + 助詞 + 漢字」の相性の合計。大きいほど相性が良い
    func score(of text: [Unicode.Scalar]) -> Int {
        var total = 0
        var start = 0
        while start < text.count {
            guard Self.isNoun(text[start]) else { start += 1; continue }
            var end = start
            while end < text.count, Self.isNoun(text[end]) { end += 1 }
            if end - start <= Self.longestNoun, let particle = Self.particleLength(text, at: end) {
                total += score(text, noun: start..<end, kanji: end + particle)
            }
            start = end
        }
        return total
    }

    /// 複合語や活用があるので、名詞は後ろ側、動詞は前側が一致する一番長い組を使う
    private func score(_ text: [Unicode.Scalar], noun: Range<Int>, kanji: Int) -> Int {
        var end = kanji
        while end < text.count, end - kanji < Self.longestKanji, Self.isKanji(text[end]) { end += 1 }
        guard end > kanji else { return 0 }
        for start in noun {
            if let score = score(text[start..<kanji], text[kanji..<end]) { return score }
        }
        return 0
    }

    private func score(_ nounAndParticle: ArraySlice<Unicode.Scalar>, _ kanji: ArraySlice<Unicode.Scalar>) -> Int? {
        var hash = CollocationHash()
        for scalar in nounAndParticle { hash.combine(scalar) }
        var score: Int?
        for scalar in kanji {
            hash.combine(scalar)
            score = dictionary.collocationScore(hash) ?? score
        }
        return score
    }

    /// 「は」は話題を示すだけで、直後の言葉と関係ないことが多いので使わない
    private static func particleLength(_ text: [Unicode.Scalar], at index: Int) -> Int? {
        guard index < text.count else { return nil }
        switch text[index] {
        case "を", "が", "に", "で", "も", "と", "の", "へ": return 1
        case "か": return index + 1 < text.count && text[index + 1] == "ら" ? 2 : nil
        case "ま": return index + 1 < text.count && text[index + 1] == "で" ? 2 : nil
        default: return nil
        }
    }

    private static func isKanji(_ scalar: Unicode.Scalar) -> Bool { (0x4E00...0x9FA5).contains(scalar.value) || scalar == "々" }
    /// 漢字かカタカナ
    private static func isNoun(_ scalar: Unicode.Scalar) -> Bool { isKanji(scalar) || isKatakana(scalar) || scalar == "ー" }
    private static func isKatakana(_ scalar: Unicode.Scalar) -> Bool { (0x30A1...0x30FA).contains(scalar.value) }
}
