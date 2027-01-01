import Foundation
import Testing
@testable import KanaKanjiCore

/// キーを順に送り、確定した文字列をつなげて返す。
/// ␣ スペース、⇧␣ は "_"、⏎ 確定、⎋ 取り消し、⌫ 削除、← → ↑ ↓ 矢印、"<" ">" は Shift+← →、⌥ は ⌥X
private func press(_ keys: String, _ session: inout InputSession) -> String {
    var committed = ""
    for key in keys {
        let response = switch key {
        case "␣": session.handle(.space)
        case "_": session.handle(.shiftSpace)
        case "⏎": session.handle(.enter)
        case "⎋": session.handle(.escape)
        case "⌫": session.handle(.backspace)
        case "←": session.handle(.left)
        case "→": session.handle(.right)
        case "↑": session.handle(.up)
        case "⌥": session.handle(.katakana)
        case "↓": session.handle(.down)
        case "<": session.handle(.shiftLeft)
        case ">": session.handle(.shiftRight)
        default: session.handle(.character(key))
        }
        committed += response.commit ?? ""
        // アプリに渡したスペースや文字も、入力されたものとして数える
        if !response.handled { committed += key == "␣" || key == "_" ? " " : key == "⏎" ? "\n" : String(key) }
    }
    return committed
}

@Suite(.enabled(if: canConvert, "辞書かモデルがありません。make dictionary model で用意できます"))
struct InputSessionTests {
    var session: InputSession

    init() throws { session = InputSession(converter: try makeConverter()) }

    private var text: String { session.parts.map(\.text).joined() }

    @Test(arguments: [
        ("kyouha⏎", "きょうは"), ("kyouhaiitenkidesune␣⏎", "今日はいい天気ですね"),
        ("␣", " "), ("GitHub␣", "GitHub "), ("3␣", "3 "), ("a_i⏎", "あ い"),
        ("gakkouniiku␣_", "学校に行く "), ("gakkouniiku␣kyou⏎", "学校に行くきょう"),
        ("kyouha␣,⏎", "今日は、"), ("kyouha␣(a⏎", "今日は（あ"), ("kyouha␣!⏎", "今日は！"), ("kyouha␣@", "今日は@"), ("kyouha␣3⏎", "今日は3"),
        ("kyouha⎋", ""), ("kyouha␣⎋⏎", "きょうは"), ("kyouha␣⌫⌫⏎", "きょう"),
        ("⏎", "\n"), ("@", "@"),
    ])
    mutating func 打った結果が確定する(keys: String, expected: String) {
        #expect(press(keys, &session) == expected)
    }

    @Test mutating func 前の文は変換を始めるときだけ読む() {
        var count = 0
        func handle(_ key: InputSession.Key) { _ = session.handle(key, context: { count += 1; return "近所の医者に" }) }
        for key in "mitemoratta" { handle(.character(key)) }
        #expect(count == 0)
        handle(.space)
        #expect(count == 1 && text == "診てもらった")
        for key in [InputSession.Key.space, .up, .left, .shiftRight, .enter] { handle(key) }
        #expect(count == 1)
    }

    @Test mutating func 候補ウィンドウは2回目のスペースで出る() {
        _ = press("kyouhayamaninobotteshashinwototta␣", &session)
        #expect(session.isConverting && session.candidatePage == nil)
        _ = press("␣", &session)
        #expect(session.candidatePage?.selected == 1)
        #expect(session.candidatePage?.items.count == InputSession.pageSize)
        #expect(session.candidatePage?.allItems.contains("きょうはやまにのぼってしゃしんをとった") == false)
        let allItems = session.candidatePage?.allItems
        _ = press("↑↑", &session)
        #expect(session.candidatePage?.page == session.candidatePage?.pageCount)
        #expect(session.candidatePage?.allItems == allItems)
    }

    @Test mutating func 候補が出ていても数字は次の入力になる() {
        _ = press("kyouhayamaninobotteshashinwototta␣␣", &session)
        let selected = session.candidatePage?.items[1]
        #expect(press("3", &session) == selected)
        #expect(press("⏎", &session) == "3")
    }

    @Test mutating func 辞書に無い言葉もカタカナにできる() {
        #expect(press("nyoropagu␣⌥⏎", &session) == "ニョロパグ")
    }

    @Test mutating func 矢印で文節ごとに変換できる() {
        _ = press("kyouhayamaninobotteshashinwototta␣→", &session)
        #expect(session.parts.map(\.text) == ["今日は", "山に", "登って", "写真を", "撮った"])
        #expect(session.parts.map(\.isFocused) == [true, false, false, false, false])
        _ = press("→→→→", &session)
        while session.parts[4].text != "取った" {
            _ = press("␣", &session)
            if session.candidatePage?.selected == 0 { break }
        }
        #expect(press("⏎", &session) == "今日は山に登って写真を取った")
    }

    @Test mutating func 左の矢印は最後の文節から始まる() {
        _ = press("kyouhayamaninobotteshashinwototta␣←", &session)
        #expect(session.parts.map(\.isFocused) == [false, false, false, false, true])
        #expect(session.focusOffset == 11)
    }

    @Test mutating func 変換する範囲を変えても読みは変わらない() {
        _ = press("kyouhaiitenkidesune␣<", &session)
        #expect(session.parts.first?.isFocused == true)
        for keys in ["<", "<", "<<<<<", ">>>", "→>", "<<", ">>>>>>>>>>>>>>>>>>>>"] {
            _ = press(keys, &session)
            #expect(session.parts.filter(\.isFocused).count == 1)
        }
        #expect(press("⎋⏎", &session) == "きょうはいいてんきですね")
    }

    @Test(arguments: [
        ("maru", ["○", "●", "◎"]), ("sankaku", ["△", "▲", "▽", "▼"]), ("shikaku", ["□", "■"]), ("hoshi", ["☆", "★"]), ("yajirushi", ["→", "←", "↑", "↓"]),
        ("yuubin", ["〒"]), ("kakeru", ["×"]), ("waru", ["÷"]),
    ])
    mutating func 記号は1ページ目の最後に出る(keys: String, marks: [String]) {
        _ = press(keys + "␣␣", &session)
        #expect(session.candidatePage?.items.suffix(marks.count) == marks[...])
        #expect(session.candidatePage?.page == 1)
        #expect(press("↑⏎", &session) != marks[0])
    }

    @Test(arguments: ["koushou", "kyouhayamaninobotteshashinwototta", "nyoropagu", "a", "kakko"])
    mutating func 候補は4ページまで(keys: String) {
        _ = press(keys + "␣␣", &session)
        #expect((1...4).contains(session.candidatePage?.pageCount ?? 0))
        _ = press("→", &session) // 文節ごとの候補も同じ
        _ = press("␣", &session)
        #expect((1...4).contains(session.candidatePage?.pageCount ?? 0))
    }

    @Test(arguments: [
        ("[⏎", "「"), ("[␣⏎", "『"), ("[␣␣⏎", "（"), ("[␣␣␣⏎", "【"), ("[␣␣␣␣⏎", "["), ("[␣␣␣␣␣⏎", "「"), ("]␣⏎", "』"),
        ("(⏎", "（"), ("(␣⏎", "「"), ("(␣␣␣␣␣⏎", "("), (")␣⏎", "」"), (",⏎", "、"), (",␣⏎", ","), (".⏎", "。"), (".␣⏎", "."), ("...␣⏎", "…"), ("...⏎", "。。。"), ("...␣⌥⏎", "。。。"), ("..␣⏎", "。。"), ("soudesune...␣⏎", "そうですね…"), ("!⏎", "！"), ("!␣⏎", "!"), ("?⏎", "？"), ("?␣⏎", "?"), ("maruichi␣⏎", "①"), ("komejirushi␣⏎", "※"), ("purasumainasu␣⏎", "±"), ("nottoiko-ru␣⏎", "≠"), ("marude␣⏎", "まるで"), ("marunijuu␣⏎", "⑳"), ("maru1␣⏎", "①"), ("marugoto␣⏎", "丸ごと"), ("marunisuru␣⏎", "丸にする"), (":⏎", "："), (":␣⏎", ":"), ("~⏎", "〜"), ("~␣⏎", "~"), ("/⏎", "・"), ("/␣⏎", "／"), ("/␣␣⏎", "/"), ("toukyou/oosaka␣⏎", "東京・大阪"), ("toukyou/oosaka␣→<→␣⏎", "東京／大阪"), ("12/30ni␣⏎", "12/30に"), ("10ji~12ji␣⏎", "10時〜12時"), ("toukyou~oosaka␣⏎", "東京〜大阪"), ("nichiji:10:30␣⏎", "日時：10:30"), ("kyouha␣:⏎", "今日は："),
        ("()⏎", "（）"), ("()␣⏎", "「」"), ("()␣␣⏎", "『』"), ("()␣␣␣⏎", "【】"), ("()␣␣␣␣⏎", "[]"), ("[]␣⏎", "『』"), ("()␣␣␣␣␣⏎", "()"), ("()␣⎋⌫⏎", "（"), ("yuugenngaisha␣⏎", "有限会社"),
        ("[␣⎋⏎", "「"), ("[⌫", ""), ("[kyou]␣⏎", "「今日」"), ("[kyou]␣→␣⏎", "『今日」"),
    ])
    mutating func 記号も変換できる(keys: String, expected: String) {
        #expect(press(keys, &session) == expected)
        #expect(session.isEmpty)
    }

    @Test mutating func 記号は1回目のスペースで候補ウィンドウが出る() {
        _ = press("[␣", &session)
        #expect(session.candidatePage?.items == ["「", "『", "（", "【", "["])
        #expect(session.candidatePage?.selected == 1)
    }

    @Test(arguments: [
        ("jidou⌥⏎", "ジドウ"), ("jidou␣⌥⏎", "ジドウ"), ("jidou␣⌥⌥⏎", "じどう"), ("jidou⌥␣⏎", "自動"), ("jidou␣␣⌥␣⏎", "児童"),
        ("jidou⌥⎋⏎", "じどう"), ("jidou⌥desu⏎", "ジドウです"), ("kyouhayamaninobotteshashinwototta␣→⌥⏎", "キョウハ山に登って写真を撮った"), ("kyouhayamaninobotteshashinwototta␣←⌥⌥⏎", "今日は山に登って写真をとった"),
        ("tesuto␣⏎", "テスト"), ("tesuto␣⌥⏎", "テスト"), ("tesuto␣⌥⌥⏎", "てすと"), ("hon⌥⏎", "ホン"), ("⌥", "⌥"),
    ])
    mutating func カタカナとひらがなにできる(keys: String, expected: String) {
        #expect(press(keys, &session) == expected)
    }

    @Test(arguments: [("kara", "", "空"), ("noti", "予約の", "後"), ("noti", "予約した", "後"), ("made", "", "迄")])
    mutating func かなが1番目でも漢字の候補を出す(keys: String, context: String, expected: String) {
        _ = press(keys, &session)
        _ = session.handle(.space, context: { context })
        _ = press("␣", &session)
        #expect(session.candidatePage?.items.contains(expected) == true)
    }

    @Test mutating func 不自然な候補は出さない() {
        _ = press("jidou␣␣", &session)
        #expect(session.candidatePage?.items == ["自動", "児童"])
    }

    @Test func 波ダッシュは1種類だけ() throws {
        let data = try Data(contentsOf: dictionaryURL)
        #expect(data.range(of: Data("\u{FF5E}".utf8)) == nil)
        #expect(data.range(of: Data("\u{301C}".utf8)) != nil)
    }
}

@Test func 辞書が無くてもかなとカタカナは選べる() {
    var session = InputSession(converter: nil)
    #expect(press("kana␣⏎", &session) == "かな")
    #expect(press("kana␣␣⌥⏎", &session) == "カナ")
    #expect(press("kana␣<>→←⏎", &session) == "かな")
}
