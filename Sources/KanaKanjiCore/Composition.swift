/// 入力中（未確定）の文字列。カーソルの前後のかなと、まだかなになっていないローマ字を持つ。
public struct Composition: Sendable, Equatable {
    private var before = ""
    private var pending = ""
    private var after = ""
    /// Shift+英字で始めた英字入力の最中か。文字列が空になるまで続く
    private var isLatin = false

    public init() {}

    public var isEmpty: Bool { before.isEmpty && pending.isEmpty && after.isEmpty }
    /// 画面に出す文字列
    public var display: String { before + pending + after }
    /// カーソルの位置（UTF-16 単位。AppKit に渡すため）
    public var cursor: Int { before.utf16.count + pending.utf16.count }
    /// 確定する文字列。残った "n" は「ん」にする
    public var committed: String { before + Self.flushed(pending) + after }

    /// 未入力の状態から入力を始められる文字か（英数字と、変換できる記号）
    public static func canStart(with character: Character) -> Bool {
        "-,.!?:~/[]()".contains(character) || (character.isASCII && (character.isLetter || character.isNumber))
    }

    /// 表示できる ASCII 1 文字を受け取る
    public mutating func insert(_ character: Character) {
        if character.isUppercase { isLatin = true }
        if isLatin {
            flushPending()
            before.append(character)
            return
        }

        let candidate = pending + String(character)
        if let kana = RomajiTable.kana[candidate] {
            pending = ""
            before += kana
        } else if RomajiTable.prefixes.contains(candidate) {
            pending = candidate
        } else if pending.isEmpty {
            appendLiteral(character)
        } else if pending == String(character), character.isLetter {
            // "tt" → っ + t
            before += "っ"
        } else if pending == "t", character == "c" {
            // "tch" → っ + ch（matcha など）
            before += "っ"
            pending = "c"
        } else {
            // "nk" → ん + k。それ以外の打ち間違いは英字のまま残し、新しく読み直す
            flushPending()
            insert(character)
        }
    }

    /// 入力中に半角スペースを入れる
    public mutating func insertSpace() {
        flushPending()
        before += " "
    }

    public mutating func deleteBackward() {
        if !pending.isEmpty {
            pending.removeLast()
        } else if !before.isEmpty {
            before.removeLast()
        }
        resumePending()
        if isEmpty { isLatin = false }
    }

    public mutating func deleteForward() {
        flushPending()
        if !after.isEmpty { after.removeFirst() }
        if isEmpty { isLatin = false }
    }

    public mutating func moveLeft() {
        flushPending()
        if let character = before.popLast() { after.insert(character, at: after.startIndex) }
    }

    public mutating func moveRight() {
        flushPending()
        if !after.isEmpty { before.append(after.removeFirst()) }
    }

    public mutating func clear() { self = Composition() }

    // MARK: -

    private static func flushed(_ pending: String) -> String { pending == "n" ? "ん" : pending }

    private mutating func flushPending() {
        before += Self.flushed(pending)
        pending = ""
    }

    private mutating func appendLiteral(_ character: Character) {
        if character.isNumber { restoreNumberSeparator() }
        before += RomajiTable.punctuation[character] ?? String(character)
    }

    /// "3。1" や "10：30" のように数字に挟まれた記号は、小数点、桁区切り、時刻、日付とみなして半角に戻す
    private mutating func restoreNumberSeparator() {
        let halfWidth: [Character: Character] = ["。": ".", "、": ",", "ー": "-", "：": ":", "・": "/"]
        guard let last = before.last, let separator = halfWidth[last],
              let previous = before.dropLast().last, previous.isASCII, previous.isNumber else { return }
        before.removeLast()
        before.append(separator)
    }

    /// 打ち間違いを消したとき、残った英字からローマ字入力を続けられるようにする（"ks" で s を消し "a" → か）
    private mutating func resumePending() {
        guard pending.isEmpty, !isLatin else { return }
        let letters = before.reversed().prefix { $0.isASCII && $0.isLowercase }.reversed()
        for start in letters.indices {
            let tail = String(letters[start...])
            if RomajiTable.prefixes.contains(tail) {
                before.removeLast(tail.count)
                pending = tail
                return
            }
        }
    }
}
