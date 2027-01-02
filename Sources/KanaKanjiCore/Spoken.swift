/// 声に出した形で打った数字と英字を読み取る。「にせんごひゃく」→「2500」、「ごてんに」→「5.2」、「ごぜんさんじ」→「午前3時」、「まるいち」→「①」、「えぬえいちけー」→「NHK」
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
    /// 小数点の前後で使う読み。「してん（支店）」「くてん（句点）」と紛らわしい短い読みは、小数では普通使わないので除く
    private static let decimalDigits = digits.filter { !["し", "よ", "く"].contains(String(String.UnicodeScalarView($0.reading))) }
    private static let zeros = table([("れい", 0), ("ぜろ", 0)])
    private static let point = Array("てん".unicodeScalars)
    private static let halfDays = table([("ごぜん", "午前"), ("ごご", "午後")])
    /// 「しじ（指示）」と紛らわしいので、4 時は「よじ」だけにする
    private static let hourDigits = digits.filter { String(String.UnicodeScalarView($0.reading)) != "し" }
    private static let hours = table([("じ", "時"), ("じはん", "時半")])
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
    static func numbers(in text: [Unicode.Scalar], from start: Int) -> [Item] { numbers(in: text, from: start, digits: digits) }

    private static func numbers(in text: [Unicode.Scalar], from start: Int, digits: [(reading: [Unicode.Scalar], value: Int)]) -> [Item] {
        var found: [Int: Int] = [:]
        /// upper は万の位から上、lower はその下で読み終えた数。位は unit より小さいものだけが続く
        func read(from index: Int, upper: Int, lower: Int, below unit: Int) {
            if upper + lower > 0 { found[index - start] = upper + lower }
            if upper == 0, lower > 0, text[index...].starts(with: tenThousand) {
                read(from: index + tenThousand.count, upper: lower * 10_000, lower: 0, below: 10_000)
            }
            for next in units where next.value < unit && follows(next.reading, nil) && text[index...].starts(with: next.reading) {
                read(from: index + next.reading.count, upper: upper, lower: lower + next.value, below: next.value)
            }
            guard unit > 1 else { return }
            for digit in digits where text[index...].starts(with: digit.reading) {
                let end = index + digit.reading.count
                read(from: end, upper: upper, lower: lower + digit.value, below: 1)
                // 「いっせん」とは言うが「いちじゅう」とは言わない
                for next in units where next.value < unit && (digit.value > 1 || next.value == 1_000) && follows(next.reading, digit) && text[end...].starts(with: next.reading) {
                    read(from: end + next.reading.count, upper: upper, lower: lower + digit.value * next.value, below: next.value)
                }
            }
        }
        read(from: start, upper: 0, lower: 0, below: 10_000)
        return found.map { (length: $0.key, text: format($0.value)) }
    }

    /// 位の読みが、直前の数字（無ければ nil）に続く形か。「ぜん」「びゃく」は 3 だけ、「ぴゃく」は 6 と 8 だけに続く。「ごぜん（午前）」は 5000 ではない
    private static func follows(_ unit: [Unicode.Scalar], _ digit: (reading: [Unicode.Scalar], value: Int)?) -> Bool {
        switch unit[0] {
        case "ぜ", "び": digit?.value == 3
        case "ぴ": digit?.value == 6 || digit?.value == 8
        default: true
        }
    }

    /// start から始まる小数。「さんてんいちよん」なら 3.1、3.14 のように、区切れる長さごとに返す
    static func decimals(in text: [Unicode.Scalar], from start: Int) -> [Item] {
        let zero = zeros.filter { text[start...].starts(with: $0.reading) }.map { (length: $0.reading.count, text: "0") }
        var found: [Item] = []
        for whole in numbers(in: text, from: start, digits: decimalDigits) + zero where !whole.text.hasSuffix("万") && text[(start + whole.length)...].starts(with: point) {
            var end = start + whole.length + point.count, result = whole.text + "."
            while let digit = (decimalDigits + zeros).first(where: { text[end...].starts(with: $0.reading) }) {
                end += digit.reading.count
                result += "\(digit.value)"
                found.append((length: end - start, text: result))
            }
        }
        return found
    }

    /// start から始まる、午前か午後の付いた時刻。「御前参事」のような、辞書では出やすい組み合わせに負けないよう、ひとまとまりで読み取る
    static func times(in text: [Unicode.Scalar], from start: Int) -> [Item] {
        guard let half = halfDays.first(where: { text[start...].starts(with: $0.reading) }) else { return [] }
        let first = start + half.reading.count
        let zero = zeros.filter { text[first...].starts(with: $0.reading) }.map { (length: $0.reading.count, text: "0") }
        return (numbers(in: text, from: first, digits: hourDigits) + zero).flatMap { item -> [Item] in
            guard let number = Int(item.text), number <= 12 else { return [] }
            return hours.filter { text[(first + item.length)...].starts(with: $0.reading) }.map {
                (length: half.reading.count + item.length + $0.reading.count, text: "\(half.value)\(number)\($0.value)")
            }
        }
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
