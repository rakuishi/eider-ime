/// 入力から変換、確定までの流れ。画面には依存せず、キーを受け取って「何を表示し、何を確定するか」を決める。
public struct InputSession: Sendable {
    public enum Key: Sendable, Equatable {
        case character(Character)
        case space, shiftSpace, enter, escape, backspace, forwardDelete
        case left, right, shiftLeft, shiftRight, up, down
        /// カタカナにする（もう一度でひらがな）
        case katakana
        /// 扱わないキー
        case other
    }

    public struct Response: Sendable, Equatable {
        /// false ならアプリにキーを渡す
        public var handled: Bool
        /// 確定する文字列
        public var commit: String?
    }

    /// 未確定の文字列のうち、同じ見た目で表示するひとかたまり
    public struct Part: Sendable, Equatable {
        public let text: String
        /// 変換の対象になっているか
        public let isFocused: Bool
    }

    public struct CandidatePage: Sendable, Equatable {
        public let items: [String]
        public let selected: Int
        public let page: Int
        public let pageCount: Int
        /// 全ページの候補。ページをめくっても枠の幅が変わらないようにするために使う
        public let allItems: [String]
    }

    public static let pageSize = 5
    /// 候補は 4 ページまで
    static let candidateLimit = pageSize * 4
    /// 1 番目の候補よりコストがこれを超えて大きい候補は出さない（「きかい」→「木会」など、不自然なものが増える境目）
    private static let costMargin = 5_000
    /// 「から」「のち」などはかなが自然すぎて「空」「後」が costMargin に収まらないので、一番良い漢字の候補からこの差までは出す
    private static let kanjiCostMargin = 2_500

    /// 記号の候補。先頭は打ったままの記号
    private static let symbols: [String: [String]] = [
        "「": ["「", "『", "（", "【", "["], "」": ["」", "』", "）", "】", "]"],
        "（": ["（", "「", "『", "【", "[", "("], "）": ["）", "」", "』", "】", "]", ")"],
        "「」": ["「」", "『』", "（）", "【】", "[]"], "（）": ["（）", "「」", "『』", "【】", "[]", "()"],
        "、": ["、", ","], "。": ["。", "."], "！": ["！", "!"], "？": ["？", "?"], "：": ["：", ":"], "〜": ["〜", "~"], "・": ["・", "／", "/"],
    ]

    /// 読みで出す記号。その読みだけを変換したときに、1 ページ目の最後に並べる
    private static let marks: [String: [String]] = [
        "まる": ["○", "●", "◎"], "さんかく": ["△", "▲", "▽", "▼"], "しかく": ["□", "■"], "ほし": ["☆", "★"],
        "やじるし": ["→", "←", "↑", "↓"],
        "ゆうびん": ["〒"], "ばつ": ["×"], "かける": ["×"], "わる": ["÷"],
        "こめじるし": ["※"], "ぷらすまいなす": ["±"], "のっといこーる": ["≠"],
    ]
    /// 漢字で書くことがほとんど無く、記号を 1 番目に出す読み
    private static let marksFirst: Set = ["こめじるし", "ぷらすまいなす", "のっといこーる"]

    private let converter: Converter?
    private var composition = Composition()
    private var conversion: Conversion?

    public init(converter: Converter?) { self.converter = converter }

    // MARK: - 表示

    public var isEmpty: Bool { composition.isEmpty }
    public var isConverting: Bool { conversion != nil }

    public var parts: [Part] {
        guard let conversion else { return isEmpty ? [] : [Part(text: composition.display, isFocused: false)] }
        return conversion.segments.enumerated().map { Part(text: $1.text, isFocused: $0 == conversion.focus) }
    }

    /// カーソルの位置（UTF-16 単位）
    public var cursor: Int { conversion.map { $0.text.utf16.count } ?? composition.cursor }

    /// 変換の対象が始まる位置（UTF-16 単位）。候補ウィンドウをここに出す
    public var focusOffset: Int {
        guard let conversion else { return 0 }
        return conversion.segments[..<conversion.focus].reduce(0) { $0 + $1.text.utf16.count }
    }

    /// 候補ウィンドウに出す内容。出さないときは nil
    public var candidatePage: CandidatePage? {
        guard let conversion, conversion.showsCandidates else { return nil }
        let segment = conversion.segments[conversion.focus]
        let page = segment.selected / Self.pageSize
        let start = page * Self.pageSize
        return CandidatePage(
            items: segment.choices[start..<min(start + Self.pageSize, segment.choices.count)].map(\.text),
            selected: segment.selected - start, page: page + 1,
            pageCount: (segment.choices.count + Self.pageSize - 1) / Self.pageSize,
            allItems: segment.choices.map(\.text)
        )
    }

    // MARK: - キー操作

    /// context は、入力している場所の前にある文を返す。変換を始めるときだけ呼ぶ
    public mutating func handle(_ key: Key, context: () -> String = { "" }) -> Response {
        if conversion != nil { return handleConverting(key) }
        return isEmpty ? handleEmpty(key) : handleComposing(key, context)
    }

    /// 今の内容をすべて確定する。何も無ければ nil
    public mutating func commitAll() -> String? {
        guard !isEmpty else { return nil }
        let text = conversion?.text ?? composition.committed
        conversion = nil
        composition.clear()
        return text
    }

    /// 未入力のとき。スペースや記号など、入力を始めない文字はアプリにそのまま渡す（常に半角になる）
    private mutating func handleEmpty(_ key: Key) -> Response {
        guard case .character(let character) = key else { return Response(handled: false) }
        guard Composition.canStart(with: character) else { return Response(handled: false) }
        composition.insert(character)
        return Response(handled: true)
    }

    private mutating func handleComposing(_ key: Key, _ context: () -> String) -> Response {
        switch key {
        case .character(let character): composition.insert(character)
        case .space:
            // 英数字だけなら変換するものが無いので、確定してスペースを入れる
            let reading = composition.committed
            if reading.allSatisfy(\.isASCII) { return Response(handled: true, commit: (commitAll() ?? "") + " ") }
            startConversion(reading, after: context())
        case .shiftSpace: composition.insertSpace()
        case .enter: return Response(handled: true, commit: commitAll())
        case .escape: composition.clear()
        case .backspace: composition.deleteBackward()
        case .forwardDelete: composition.deleteForward()
        case .left: composition.moveLeft()
        case .right: composition.moveRight()
        case .katakana:
            conversion = Conversion(context: context(), segments: [Segment(reading: composition.committed, choices: [], isComplete: false)])
            toggleKana()
        case .shiftLeft, .shiftRight, .up, .down, .other: break
        }
        return Response(handled: true)
    }

    private mutating func handleConverting(_ key: Key) -> Response {
        switch key {
        case .space, .down: select { $0 + 1 }
        case .up: select { $0 - 1 }
        case .left: moveFocus(by: -1)
        case .right: moveFocus(by: 1)
        case .shiftLeft: resizeFocus(by: -1)
        case .shiftRight: resizeFocus(by: 1)
        case .katakana: toggleKana()
        case .enter: return Response(handled: true, commit: commitAll())
        case .shiftSpace: return Response(handled: true, commit: (commitAll() ?? "") + " ")
        case .escape, .backspace: conversion = nil
        case .forwardDelete, .other: break
        case .character(let character):
            // 続きを打ち始めたら、変換を確定して次の入力にする
            let committed = commitAll() ?? ""
            let next = handleEmpty(key)
            // 入力を始めない記号は、確定と一緒に入れる（アプリに渡すと順序が入れ替わるおそれがある）
            return Response(handled: true, commit: committed + (next.handled ? "" : String(character)))
        }
        return Response(handled: true)
    }

    // MARK: - 変換

    /// 候補 1 つ。文節の区切りも持つ
    private struct Choice: Sendable {
        let text: String
        let phrases: [Converter.Word]
    }

    private struct Segment: Sendable {
        let reading: String
        /// 候補。まだ調べていなければ 1 番目だけか、（かなにしただけなら）空
        var choices: [Choice]
        var selected = 0
        /// すべての候補を調べ終えたか。2 番目以降は、必要になるまで調べない
        var isComplete: Bool
        /// .katakana で選んだひらがなかカタカナ。候補より優先する
        var kana: Choice?
        var current: Choice { kana ?? choices[selected] }
        var text: String { current.text }
    }

    private struct Conversion: Sendable {
        /// 変換する文字列の前にある文
        let context: String
        var segments: [Segment]
        var focus = 0
        /// 全体をひとまとまりとして変換しているか。← → を押すと文節ごとになる
        var isWhole = true
        var showsCandidates = false
        var text: String { segments.map(\.text).joined() }
        /// 変換の対象の前にある文。前の文節も含む
        var focusContext: String { context + segments[..<focus].map(\.text).joined() }
    }

    private mutating func startConversion(_ reading: String, after context: String) {
        conversion = Conversion(context: context, segments: [Segment(reading: reading, choices: choices(for: reading, after: context), isComplete: true)])
        // 記号だけなら 1 番目は打ったままなので、すぐ次の候補に進む
        if Self.symbols[reading] != nil { select { $0 + 1 } }
    }

    /// 1 番目の候補
    private func best(for reading: String, after context: String) -> Choice {
        guard let candidate = converter?.convert(reading, after: context).first else {
            return Choice(text: reading, phrases: [.init(reading: reading, surface: reading)])
        }
        return Choice(text: candidate.text, phrases: candidate.phrases)
    }

    /// 読みの候補。すでに出している first があれば先頭に置く。かなだけの候補は .katakana で出せるので、1 番目のとき以外は入れない
    private func choices(for reading: String, after context: String, first: Choice? = nil) -> [Choice] {
        if let symbols = Self.symbols[reading] {
            return symbols.map { Choice(text: $0, phrases: [.init(reading: reading, surface: $0)]) }
        }
        var result = first.map { [$0] } ?? []
        var seen = Set(result.map(\.text))
        let candidates = converter?.convert(reading, after: context, limit: Self.candidateLimit) ?? []
        let kana = [reading, KanaCode.katakana(reading)]
        let bestCost = candidates.map(\.cost).min() ?? 0
        let bestKanjiCost = candidates.filter { !kana.contains($0.text) }.map(\.cost).min() ?? bestCost
        let worstCost = max(bestCost + Self.costMargin, bestKanjiCost + Self.kanjiCostMargin)
        for (index, candidate) in candidates.enumerated() where index == 0 || (candidate.cost <= worstCost && !kana.contains(candidate.text)) {
            if seen.insert(candidate.text).inserted { result.append(Choice(text: candidate.text, phrases: candidate.phrases)) }
        }
        if result.isEmpty { result = [best(for: reading, after: context)] }
        if let marks = Self.marks[reading] {
            let index = first == nil && Self.marksFirst.contains(reading) ? 0 : min(result.count, Self.pageSize - marks.count)
            result.insert(contentsOf: marks.map { Choice(text: $0, phrases: [.init(reading: reading, surface: $0)]) }, at: index)
        }
        return Array(result.prefix(Self.candidateLimit))
    }

    /// 変換の対象をカタカナにする。もう一度でひらがなになる
    private mutating func toggleKana() {
        guard var conversion else { return }
        let segment = conversion.segments[conversion.focus]
        let katakana = KanaCode.katakana(segment.reading)
        let text = segment.kana?.text == katakana ? segment.reading : katakana
        conversion.segments[conversion.focus].kana = Choice(text: text, phrases: [.init(reading: segment.reading, surface: text)])
        conversion.showsCandidates = false
        self.conversion = conversion
    }

    private mutating func select(_ next: (Int) -> Int) {
        guard var conversion else { return }
        var segment = conversion.segments[conversion.focus]
        if !segment.isComplete {
            segment.choices = choices(for: segment.reading, after: conversion.focusContext, first: segment.choices.first)
            segment.isComplete = true
        }
        let count = segment.choices.count
        // かなにした後は、元の候補に戻る
        if segment.kana == nil { segment.selected = (next(segment.selected) + count) % count }
        segment.kana = nil
        conversion.segments[conversion.focus] = segment
        conversion.showsCandidates = true
        self.conversion = conversion
    }

    private func segments(from phrases: [Converter.Word]) -> [Segment] {
        phrases.map { Segment(reading: $0.reading, choices: [Choice(text: $0.surface, phrases: [$0])], isComplete: false) }
    }

    /// 全体の変換を、文節ごとの変換に分ける
    private mutating func split(focusingLast: Bool) {
        guard var conversion, conversion.isWhole else { return }
        let whole = conversion.segments[0]
        conversion.segments = segments(from: whole.current.phrases)
        conversion.focus = focusingLast ? conversion.segments.count - 1 : 0
        conversion.isWhole = false
        conversion.showsCandidates = false
        self.conversion = conversion
    }

    private mutating func moveFocus(by offset: Int) {
        guard let current = conversion else { return }
        if current.isWhole { return split(focusingLast: offset < 0) }
        conversion?.focus = min(max(current.focus + offset, 0), current.segments.count - 1)
        conversion?.showsCandidates = false
    }

    /// 変換の対象を 1 文字ずつ広げる・縮める。対象より後ろは区切り直して変換する
    private mutating func resizeFocus(by offset: Int) {
        guard let current = conversion else { return }
        if current.isWhole {
            // 全体から始めるときは、まず先頭の文節まで縮める
            return offset < 0 ? split(focusingLast: false) : ()
        }
        let focus = current.focus
        let length = current.segments[focus].reading.count + offset
        let rest = current.segments[focus...].map(\.reading).joined()
        guard length >= 1, length <= rest.count else { return }
        let target = String(rest.prefix(length)), following = String(rest.dropFirst(length))
        let context = current.focusContext, surface = best(for: target, after: context).text
        var updated = current
        updated.segments.removeSubrange(focus...)
        updated.segments += segments(from: [.init(reading: target, surface: surface)])
        if !following.isEmpty { updated.segments += segments(from: best(for: following, after: context + surface).phrases) }
        updated.showsCandidates = false
        conversion = updated
    }
}
