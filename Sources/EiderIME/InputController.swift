import AppKit
import Carbon
import InputMethodKit
import KanaKanjiCore

/// アプリからキー入力を受け取り、未確定の文字列を表示・確定する。入力と変換の流れは InputSession が決める。
@objc(InputController)
final class InputController: IMKInputController {
    /// 入力中の内容。macOS がコントローラーを作り直しても失われないよう、プロセスで 1 つだけ持つ
    /// （同時に入力できる場所は 1 つしかない）。IMK はメインスレッドからしか呼ばない
    static var session = InputSession(converter: nil)

    private static let noRange = NSRange(location: NSNotFound, length: 0)

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    /// true を返すとキーを処理したことになり、アプリには渡らない
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let client = sender as? IMKTextInput else { return false }

        // ショートカットと、英数・かなキーは、確定してからアプリや macOS に渡す
        let isModeKey = event.keyCode == 102 || event.keyCode == 104
        if isModeKey || !event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            if isKatakanaKey(event), !Self.session.isEmpty { return handle(.katakana, client) }
            commit(to: client)
            return false
        }
        return handle(key(for: event), client)
    }

    /// ⌥X。未入力のときはアプリにそのまま渡す
    private func isKatakanaKey(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option, .shift]) == .option && event.charactersIgnoringModifiers == "x"
    }

    private func handle(_ key: InputSession.Key, _ client: IMKTextInput) -> Bool {
        let wasEmpty = Self.session.isEmpty
        let response = Self.session.handle(key, context: { precedingText(client) })
        if let text = response.commit { insert(text, client) }
        // 確定で未確定の表示は消えるので、続きがあるときと、取り消して空になったときだけ更新する
        if !Self.session.isEmpty || (!wasEmpty && response.commit == nil) { updateMarkedText(client) }
        updateCandidates(client)
        return response.handled
    }

    private func key(for event: NSEvent) -> InputSession.Key {
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 36, 76: return .enter
        case 49: return shift ? .shiftSpace : .space
        case 51: return .backspace
        case 53: return .escape
        case 117: return .forwardDelete
        case 123: return shift ? .shiftLeft : .left
        case 124: return shift ? .shiftRight : .right
        case 125: return .down
        case 126: return .up
        default:
            // 表示できる ASCII 1 文字だけを受け取る。JIS キーボードの ¥ は \ として扱う
            guard let characters = event.characters, characters.count == 1, let character = characters.first else { return .other }
            if character == "¥" { return .character("\\") }
            guard let ascii = character.asciiValue, (0x21...0x7E).contains(ascii) else { return .other }
            return .character(character)
        }
    }

    /// 未確定の文字列の前にある、同じ段落の文。漢字を選ぶためだけに使い、保存も送信もしない。
    /// 文字を読ませないアプリでは空になる。パスワードの入力中（macOS の「安全な入力」がオンの間）は読まない
    private func precedingText(_ client: IMKTextInput) -> String {
        guard !IsSecureEventInputEnabled() else { return "" }
        let marked = client.markedRange()
        let end = marked.location != NSNotFound && marked.length > 0 ? marked.location : client.selectedRange().location
        guard end != NSNotFound, end > 0 else { return "" }
        let range = NSRange(location: max(end - SentenceModel.longestContext, 0), length: min(end, SentenceModel.longestContext))
        guard let text = client.attributedSubstring(from: range)?.string, text.utf16.count <= range.length else { return "" }
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last.map(String.init) ?? ""
    }

    // MARK: - アプリへの反映

    private func updateMarkedText(_ client: IMKTextInput) {
        let text = NSMutableAttributedString()
        for part in Self.session.parts {
            let style = !Self.session.isConverting ? kTSMHiliteRawText : part.isFocused ? kTSMHiliteSelectedConvertedText : kTSMHiliteConvertedText
            let attributes = mark(forStyle: style, at: NSRange(location: text.length, length: part.text.utf16.count)) as? [NSAttributedString.Key: Any]
            let underline: NSUnderlineStyle = part.isFocused ? .thick : .single
            text.append(NSAttributedString(string: part.text, attributes: attributes ?? [.underlineStyle: underline.rawValue]))
        }
        client.setMarkedText(text, selectionRange: NSRange(location: Self.session.cursor, length: 0), replacementRange: Self.noRange)
    }

    private func updateCandidates(_ client: IMKTextInput) {
        guard let page = Self.session.candidatePage else { return CandidateWindow.shared.hide() }
        var lineRect = NSRect.zero
        _ = client.attributes(forCharacterIndex: Self.session.focusOffset, lineHeightRectangle: &lineRect)
        CandidateWindow.shared.show(page, below: lineRect)
    }

    private func insert(_ text: String, _ client: IMKTextInput) {
        client.insertText(text, replacementRange: Self.noRange)
    }

    private func commit(to client: IMKTextInput) {
        CandidateWindow.shared.hide()
        if let text = Self.session.commitAll() { insert(text, client) }
    }

    // MARK: - IMK からの通知

    /// 別の場所をクリックしたときなど、アプリ側の都合で確定を求められたとき
    override func commitComposition(_ sender: Any!) {
        guard let client = sender as? IMKTextInput ?? self.client() else { return }
        commit(to: client)
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        super.deactivateServer(sender)
    }
}
