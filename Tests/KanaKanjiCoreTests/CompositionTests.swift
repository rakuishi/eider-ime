import Testing
@testable import KanaKanjiCore

/// "<" は 1 文字削除、"{" "}" は左右の移動、"_" は入力中の半角スペース
private func type(_ keys: String) -> Composition {
    var composition = Composition()
    for key in keys {
        switch key {
        case "<": composition.deleteBackward()
        case "{": composition.moveLeft()
        case "}": composition.moveRight()
        case "_": composition.insertSpace()
        default: composition.insert(key)
        }
    }
    return composition
}

@Test(arguments: [
    ("aiueo", "あいうえお"), ("nihongo", "にほんご"), ("konnnichiha", "こんにちは"), ("kon'ya", "こんや"),
    ("hon", "ほん"), ("honn", "ほん"), ("kannji", "かんじ"), ("sanpo", "さんぽ"), ("nyuuryoku", "にゅうりょく"),
    ("gakkou", "がっこう"), ("matcha", "まっちゃ"), ("maccha", "まっちゃ"), ("zasshi", "ざっし"), ("ittsui", "いっつい"),
    ("shashin", "しゃしん"), ("chotto", "ちょっと"), ("tsuzuku", "つずく"), ("tuduku", "つづく"),
    ("fairu", "ふぁいる"), ("vaiorin", "ゔぁいおりん"), ("pa-thi-", "ぱーてぃー"), ("dhisuku", "でぃすく"),
    ("xtu", "っ"), ("ltu", "っ"), ("lya", "ゃ"), ("wo", "を"),
])
func ローマ字がかなになる(keys: String, expected: String) {
    #expect(type(keys).committed == expected)
}

@Test(arguments: [
    ("sou,desu.", "そう、です。"), ("[hai]", "「はい」"), ("e!?", "え！？"), ("a:", "あ："), ("1~2", "1〜2"), ("A~", "A~"), ("a/", "あ／"), ("2026/12/30", "2026/12/30"), ("TCP/IP", "TCP/IP"), ("10:30", "10:30"), ("A:", "A:"),
    ("3gatsu", "3がつ"), ("a1b", "あ1b"), ("a(1/2)", "あ（1/2）"), ("F(x)", "F(x)"),
    ("3.14", "3.14"), ("1,000en", "1,000えん"), ("2026-12", "2026-12"), ("3.", "3。"),
    ("zh", "←"), ("zj", "↓"), ("zk", "↑"), ("zl", "→"),
])
func 英数字は半角で日本語の記号だけ全角(keys: String, expected: String) {
    #expect(type(keys).committed == expected)
}

@Test func 大文字で始めると英字のまま入る() {
    #expect(type("Swiftnokoto").committed == "Swiftnokoto")
    #expect(type("kyouhaGitHub").committed == "きょうはGitHub")
    #expect(type("A<ka").committed == "か")
}

@Test func スペースは半角で入る() {
    #expect(type("ai_ue").committed == "あい うえ")
    #expect(type("hon_a").committed == "ほん あ")
}

@Test func 打ち間違いを消した後に続きから打てる() {
    #expect(type("ks<a").committed == "か")
    #expect(type("kyt<a").committed == "きゃ")
    #expect(type("ka<ki").committed == "き")
}

@Test func カーソルを動かして途中に入力できる() {
    let composition = type("aue{{i")
    #expect(composition.display == "あいうえ")
    #expect(composition.cursor == 2)
    #expect(type("ai{{{<").display == "あい")
    #expect(type("ai{}}u").display == "あいう")
}

@Test func 未確定のローマ字も表示される() {
    let composition = type("aky")
    #expect(composition.display == "あky")
    #expect(composition.cursor == 3)
}

@Test func 全部消すと空になる() {
    #expect(type("ka<").isEmpty)
    #expect(type("k<").isEmpty)
    #expect(type("<").isEmpty)
}

@Test func 入力を始められる文字() {
    #expect("-,.!?:~/[]()".allSatisfy { Composition.canStart(with: $0) })
    #expect(Composition.canStart(with: "a") && Composition.canStart(with: "3") && Composition.canStart(with: "-"))
    #expect(!Composition.canStart(with: "@") && !Composition.canStart(with: " "))
}

@Test func キー入力の処理は十分に速い() {
    let keys = Array("kyouhaiitenkidesune")
    var composition = Composition()
    let count = 20_000
    let elapsed = ContinuousClock().measure {
        for index in 0..<count {
            composition.insert(keys[index % keys.count])
            if index % 200 == 199 { composition.clear() }
        }
    }
    let perKey = elapsed / count
    print("1 キーあたり \(perKey)")
    #expect(perKey < .milliseconds(1))
}
