/// 声に出した形で打った数字と英字を読み取る。「にせんごひゃく」→「2500」、「まるいち」→「①」、「えぬえいちけー」→「NHK」
enum Spoken {
    typealias Item = (length: Int, text: String)

    private static let digits = table([
        ("いち", 1), ("いっ", 1), ("に", 2), ("さん", 3), ("よん", 4), ("よ", 4), ("し", 4), ("ご", 5), ("ろく", 6), ("ろっ", 6),
        ("なな", 7), ("しち", 7), ("はち", 8), ("はっ", 8), ("きゅう", 9), ("く", 9),
    ])
    private static let units = table([
        ("じゅう", 10), ("じゅっ", 10), ("じっ", 10), ("ひゃく", 100), ("びゃく", 100), ("ぴゃく", 100),
        ("ひゃっ", 100), ("びゃっ", 100), ("ぴゃっ", 100), ("せん", 1_000), ("ぜん", 1_000),
    ])
    private static let tenThousand = Array("まん".unicodeScalars)
    private static let circle = Array("まる".unicodeScalars)
    private static let circled = Array("①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳㉑㉒㉓㉔㉕㉖㉗㉘㉙㉚㉛㉜㉝㉞㉟㊱㊲㊳㊴㊵㊶㊷㊸㊹㊺㊻㊼㊽㊾㊿")
    private static let letters = table([
        ("えー", "A"), ("びー", "B"), ("しー", "C"), ("でぃー", "D"), ("いー", "E"), ("えふ", "F"), ("じー", "G"), ("えいち", "H"), ("えっち", "H"),
        ("あい", "I"), ("じぇー", "J"), ("じぇい", "J"), ("けー", "K"), ("けい", "K"), ("える", "L"), ("えむ", "M"), ("えぬ", "N"), ("おー", "O"),
        ("ぴー", "P"), ("きゅー", "Q"), ("あーる", "R"), ("えす", "S"), ("てぃー", "T"), ("ゆー", "U"), ("ぶい", "V"), ("だぶりゅー", "W"),
        ("えっくす", "X"), ("わい", "Y"), ("ぜっと", "Z"),
    ])

    private static func table<Value>(_ items: [(String, Value)]) -> [(reading: [Unicode.Scalar], value: Value)] {
        items.map { (Array($0.0.unicodeScalars), $0.1) }
    }

    /// start から始まる 1 億未満の数。「にせんご」なら 2、2000、2005 のように、区切れる長さごとに返す
    static func numbers(in text: [Unicode.Scalar], from start: Int) -> [Item] {
        var found: [Int: Int] = [:]
        /// upper は万の位から上、lower はその下で読み終えた数。位は unit より小さいものだけが続く
        func read(from index: Int, upper: Int, lower: Int, below unit: Int) {
            if upper + lower > 0 { found[index - start] = upper + lower }
            if upper == 0, lower > 0, text[index...].starts(with: tenThousand) {
                read(from: index + tenThousand.count, upper: lower * 10_000, lower: 0, below: 10_000)
            }
            for next in units where next.value < unit && text[index...].starts(with: next.reading) {
                read(from: index + next.reading.count, upper: upper, lower: lower + next.value, below: next.value)
            }
            guard unit > 1 else { return }
            for digit in digits where text[index...].starts(with: digit.reading) {
                let end = index + digit.reading.count
                read(from: end, upper: upper, lower: lower + digit.value, below: 1)
                // 「いっせん」とは言うが「いちじゅう」とは言わない
                for next in units where next.value < unit && (digit.value > 1 || next.value == 1_000) && text[end...].starts(with: next.reading) {
                    read(from: end + next.reading.count, upper: upper, lower: lower + digit.value * next.value, below: next.value)
                }
            }
        }
        read(from: start, upper: 0, lower: 0, below: 10_000)
        return found.map { (length: $0.key, text: format($0.value)) }
    }

    /// start から始まる丸数字（①〜㊿）。「まるいち」のほか「まる1」も読み取る
    static func circledNumbers(in text: [Unicode.Scalar], from start: Int) -> [Item] {
        guard text[start...].starts(with: circle) else { return [] }
        let first = start + circle.count
        let typed = String(String.UnicodeScalarView(text[first...].prefix { ("0"..."9").contains($0) }))
        let items = typed.isEmpty ? numbers(in: text, from: first) : [(length: typed.count, text: typed)]
        return items.compactMap { item in
            guard let number = Int(item.text), (1...circled.count).contains(number) else { return nil }
            return (length: circle.count + item.length, text: String(circled[number - 1]))
        }
    }

    /// 「3万2000」のように、万は漢字で書く
    private static func format(_ number: Int) -> String {
        let (upper, lower) = number.quotientAndRemainder(dividingBy: 10_000)
        return (upper > 0 ? "\(upper)万" : "") + (lower > 0 ? "\(lower)" : "")
    }

    /// start から始まる英字の並び。1 文字だけのものは普通の言葉（「あい」「わい」など）と紛らわしいので含めない
    static func letters(in text: [Unicode.Scalar], from start: Int) -> [Item] {
        var end = start, result = "", found: [Item] = []
        while let letter = letters.first(where: { text[end...].starts(with: $0.reading) }) {
            end += letter.reading.count
            result += letter.value
            if result.count > 1 { found.append((length: end - start, text: result)) }
        }
        return found
    }
}
