import Foundation
import Testing
@testable import KanaKanjiCore

/// `make dictionary` で作った辞書
let dictionaryURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../build/eider.dic").standardizedFileURL

/// `make model` で取得したモデル
let modelURL = dictionaryURL.deletingLastPathComponent().appendingPathComponent("sentence.model")

/// 辞書かモデルが無ければ、変換のテストは飛ばす
let canConvert = [dictionaryURL, modelURL].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }

func makeConverter() throws -> Converter {
    Converter(dictionary: try SystemDictionary(contentsOf: dictionaryURL), model: try SentenceModel(contentsOf: modelURL))
}

@Suite(.enabled(if: canConvert, "辞書かモデルがありません。make dictionary model で用意できます"))
struct ConverterTests {
    let converter: Converter

    init() throws { converter = try makeConverter() }

    /// 誤変換を見つけたら、ここに読みと正しい変換を足す
    @Test(arguments: [
        ("きょうはいいてんきですね", "今日はいい天気ですね"),
        ("あしたのかいぎのしりょうをおくります", "明日の会議の資料を送ります"),
        ("がっこうにいく", "学校に行く"),
        ("このきのうはらいしゅうのりりーすにふくめるよていです。", "この機能は来週のリリースに含める予定です。"),
        ("よろしくおねがいします", "よろしくお願いします"),
    ])
    func 文を一括で変換できる(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test(arguments: [
        ("しゃしんをとった", "写真を撮った"), ("きょかをとった", "許可を取った"), ("くすりがきく", "薬が効く"),
        ("ふくをきる", "服を着る"), ("ぜいきんをおさめる", "税金を納める"),
        ("いえにかえる", "家に帰る"),
        // 名詞の一部だけの一致はしない
        ("ぜんたいをはなす", "全体を話す"),
        ("きょうはやまにのぼってしゃしんをとった", "今日は山に登って写真を撮った"),
    ])
    func 言葉の相性で漢字を選び分ける(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test(arguments: [
        ("へんかんのせいど", "変換の精度"), ("くにのせいど", "国の制度"), ("せいどがひくい", "精度が低い"),
        ("きょうはたなかさんにあう", "今日は田中さんに会う"), ("いろがあう", "色が合う"),
        ("おんがくをきいています", "音楽を聴いています"), ("かじをとる", "舵を取る"), ("かぜをひいた", "風邪を引いた"),
        ("このおちゃはあつい", "このお茶は熱い"), ("ことしのなつはあつい", "今年の夏は暑い"),
        ("せんぽうのごいこうをかくにんしてからすすめます。", "先方のご意向を確認してから進めます。"),
        ("せんだいしからやまがたけんへぬけるみち。", "仙台市から山形県へ抜ける道。"), ("しこうのいっぱいだとひょうばんのみせだ", "至高の一杯だと評判の店だ"),
    ])
    func 文全体を見て漢字を選び分ける(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test(arguments: [
        ("みてもらった。", "近所の医者に", "診てもらった。"), ("かんせんした。", "スタジアムへ行って、プロ野球を", "観戦した。"),
        ("こうえんにいった。", "天気がよかったので、子供と散歩がてら", "公園に行った。"),
    ])
    func 前の文を見て漢字を選び分ける(reading: String, context: String, expected: String) {
        #expect(converter.convert(reading, after: context).first?.text == expected)
        #expect(converter.convert(reading).first?.text != expected)
    }

    @Test func 前の文や読みが長くても変換できる() {
        let long = String(repeating: "今日は天気が良い。", count: 50)
        #expect(converter.convert("みてもらった。", after: long + "近所の医者に").first?.text == "診てもらった。")
        let reading = String(repeating: "きょうはいいてんきですね。", count: 14)
        #expect(converter.convert(reading, after: long).first?.words.map(\.reading).joined() == reading)
    }

    @Test(arguments: [
        ("8がつ31にち", "8月31日"), ("3.14はえんしゅうりつです", "3.14は円周率です"),
        ("GitHubにぷっしゅした", "GitHubにプッシュした"), ("iPhone17をかう", "iPhone17を買う"),
    ])
    func 英数字は半角のまま残る(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test(arguments: [
        ("にせんごねんくがつにじゅうろくにち", "2005年9月26日"), ("さんびゃくごじゅうめーとる", "350メートル"), ("さんまんにせんえん", "3万2000円"),
        ("えぬえいちけーをみる", "NHKを見る"), ("てぃーしゃつをきる", "Tシャツを着る"),
        // 数字や英字を含まない言葉はそのまま
        ("いっしょにいく", "一緒に行く"), ("ふたりではなす", "二人で話す"), ("しちごさん", "七五三"), ("だいさんしゃ", "第三者"), ("いちばんすき", "一番好き"),
    ])
    func 声に出した形の数字と英字は半角にする(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test(arguments: [
        ("ごぜんくじにあつまる", "午前9時に集まる"), ("ごぜんじゅうじ", "午前10時"), ("ごぜんさんじにおきた", "午前3時に起きた"), ("ごごいちじはんのかいぎ", "午後1時半の会議"), ("ごごしちじ", "午後7時"),
        ("たいおんはさんじゅうろくてんごどです", "体温は36.5度です"),
        ("えんしゅうりつはさんてんいちよんです", "円周率は3.14です"), ("きんりはれいてんにごぱーせんとです", "金利は0.25パーセントです"),
        // 時刻や小数と紛らわしい言葉はそのまま
        ("ごごしじをだす", "午後指示を出す"), ("ごごにじむしょにいく", "午後に事務所に行く"), ("ごごいちじかんやすむ", "午後1時間休む"),
        ("ごてんにいく", "御殿に行く"), ("してんにいく", "支店に行く"), ("はってんごのせかい", "発展後の世界"), ("いってんにしゅうちゅうする", "一点に集中する"),
        ("じゅってんにする", "10点にする"), ("さんてんにまとめる", "3点にまとめる"), ("にてんさんてんする", "二転三転する"),
    ])
    func 時刻や小数を読み取る(reading: String, expected: String) {
        #expect(converter.convert(reading).first?.text == expected)
    }

    @Test func スペースは半角のまま残る() {
        #expect(converter.convert("がっこう きょうと").first?.text == "学校 京都")
    }

    @Test func 二番目以降の候補はコスト順で重複しない() {
        let candidates = converter.convert("きょうはやまにのぼってしゃしんをとった", limit: 9)
        #expect(candidates.count == 9)
        #expect(Set(candidates.map(\.text)).count == 9)
        #expect(candidates.dropFirst().map(\.cost) == candidates.dropFirst().map(\.cost).sorted())
        #expect(candidates.contains { $0.text == "今日は山に登って写真を撮った" })
    }

    @Test(arguments: ["きょうはいいてんきですね", "3がつ、「はな」がさく！", "ぁゎっっっんー", "→kたの@@ 1.2.3"])
    func 一番目の候補は求め方によらず同じで読みを取りこぼさない(reading: String) {
        let best = converter.convert(reading).first
        #expect(best?.cost == converter.convert(reading, limit: 5).first?.cost)
        #expect(best?.words.map(\.reading).joined() == reading)
    }

    @Test func 空の読みや長い読みでも落ちない() {
        #expect(converter.convert("").isEmpty)
        #expect(converter.convert("あ", limit: 0).isEmpty)
        let long = String(repeating: "きょうはいいてんきですね", count: 50)
        #expect(converter.convert(long, limit: 3).count == 3)
    }
}

@Test(.enabled(if: canConvert)) func 途中で切れたモデルは開かない() throws {
    let model = try Data(contentsOf: modelURL)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    for count in [0, 4, 40, 60_000, model.count / 2, model.count - 100] {
        try model.prefix(count).write(to: url)
        #expect(throws: SentenceModel.LoadError.self) { try SentenceModel(contentsOf: url) }
    }
}

@Test(arguments: [
    ("にせんご", ["2", "2000", "2005"]), ("ひゃくにじゅう", ["100", "102", "120"]), ("さんまんにせん", ["3", "3万", "3万2", "3万2000"]),
    ("せんきゅうひゃく", ["1000", "1009", "1900"]), ("ごにじゅう", ["5"]), ("まん", []), ("かき", []),
    ("さんぜん", ["3", "3000"]), ("ごぜんく", ["5"]), ("ぜんいん", []), ("ろっぴゃく", ["6", "600"]), ("ごびゃく", ["5"]),
])
func 数の読みを読み取る(reading: String, expected: [String]) {
    #expect(Spoken.numbers(in: Array(reading.unicodeScalars), from: 0).sorted { $0.length < $1.length }.map(\.text) == expected)
}

@Test(arguments: [
    ("さんてんいちよん", ["3.1", "3.14"]), ("れいてんぜろご", ["0.0", "0.05"]), ("じゅうにてんご", ["12.5"]), ("さんまんてんご", []),
    ("してんご", []), ("くてんご", []), ("ごてん", []), ("ごてんを", []), ("てんご", []),
])
func 小数を読み取る(reading: String, expected: [String]) {
    #expect(Spoken.decimals(in: Array(reading.unicodeScalars), from: 0).sorted { $0.length < $1.length }.map(\.text) == expected)
}

@Test(arguments: [
    ("ごぜんさんじ", ["午前3時"]), ("ごごじゅうにじはん", ["午後12時", "午後12時半"]), ("ごぜんれいじ", ["午前0時"]), ("ごごよじ", ["午後4時"]),
    ("ごごしじ", []), ("ごごじゅうさんじ", []), ("ごごじ", []), ("さんじ", []), ("ごぜん", []),
])
func 時刻を読み取る(reading: String, expected: [String]) {
    #expect(Spoken.times(in: Array(reading.unicodeScalars), from: 0).sorted { $0.length < $1.length }.map(\.text) == expected)
}

@Test func 辞書でないファイルは開かない() {
    let notDictionary = URL(fileURLWithPath: #filePath)
    #expect(throws: SystemDictionary.LoadError.self) { try SystemDictionary(contentsOf: notDictionary) }
    #expect(throws: SentenceModel.LoadError.self) { try SentenceModel(contentsOf: notDictionary) }
    #expect(throws: SystemDictionary.LoadError.self) { try SystemDictionary(contentsOf: notDictionary.appendingPathExtension("none")) }
}

@Test(arguments: [("まるいち", ["①"]), ("まるごじゅう", ["⑤", "㊿"]), ("まる50", ["㊿"]), ("まる51", []), ("まるごじゅういち", ["⑤", "㊿"]), ("まる0", []), ("まるく", ["⑨"]), ("いち", [])])
func 丸数字を読み取る(reading: String, expected: [String]) {
    #expect(Spoken.circledNumbers(in: Array(reading.unicodeScalars), from: 0).sorted { $0.length < $1.length }.map(\.text) == expected)
}
