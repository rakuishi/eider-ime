/// 読み全体を一括でかな漢字変換する。
///
/// 辞書の単語で読みを区切る組み合わせのうち、「単語のコスト + 品詞のつながりのコスト」の合計が最小になるものを選ぶ（ビタビ法）。
/// まず辞書のコストだけで組み合わせを調べ、見込みのある単語に文全体を見た点（SentenceModel）を付けて、その点で組み立て直す。
/// 2 番目以降の候補は、文末から逆向きに良い順でたどって求める。1 番目は、言葉の相性（Collocation）も見て決める。
public struct Converter: Sendable {
    public struct Word: Sendable, Equatable {
        public let reading: String
        public let surface: String
    }

    public struct Candidate: Sendable {
        public let words: [Word]
        /// 文節ごとにまとめた単語
        public let phrases: [Word]
        public let cost: Int
        public var text: String { words.map(\.surface).joined() }
    }

    /// Mozc の品詞番号（id.def）
    private enum POS {
        static let boundary: UInt16 = 0
        static let unknown: UInt16 = 1841 // 名詞,サ変接続
        static let properNoun: UInt16 = 1920 // 名詞,固有名詞,一般
        static let time: UInt16 = 1909 // 名詞,副詞可能
        static let hour: UInt16 = 2015 // 名詞,接尾,助数詞,時
        static let number: UInt16 = 2044 // 名詞,数,アラビア数字
        static let symbol: UInt16 = 2644 // 記号,一般
        static let period: UInt16 = 2652
        static let comma: UInt16 = 2658
        static let open: UInt16 = 2656
        static let close: UInt16 = 2655
        static let question: UInt16 = 2648
        static let exclamation: UInt16 = 2645
    }

    /// 辞書に無いかな 1 文字のコスト。辞書の単語で読めるなら必ずそちらが勝つ大きさにする
    private static let unknownCost: Int32 = 20_000
    private static let dots = "。。。"
    private static let infinity = Int32.max / 2

    private struct Node {
        var start: Int32
        var end: Int32
        /// 辞書の単語の番号。読みをそのまま使う部分は -1、数字と英字（Lattice.spoken）は -2 以下
        var entry: Int32
        var lid: UInt16
        var rid: UInt16
        var wordCost: Int32
        /// 文頭からこの単語までの最小コスト
        var total: Int32 = 0
        /// 直前の単語（文頭なら -1）
        var previous: Int32 = -1
    }

    private let dictionary: SystemDictionary
    private let model: SentenceModel

    public init(dictionary: SystemDictionary, model: SentenceModel) {
        self.dictionary = dictionary
        self.model = model
    }

    /// 言葉の相性を比べる候補の数。2〜20 個で測っても正解の差はごくわずかで、増やすほど遅くなる
    private static let comparedCount = 5
    /// 候補を求めるときに調べる組み合わせの上限。表記が同じで品詞だけ違うものが多いので、止まらなくなるのを防ぐ
    private static let searchLimit = 5_000
    /// 使ったときの文のコストが、辞書だけで選んだ文よりこれを超えて大きくなる単語は、モデルで調べない
    private static let promisingMargin: Int32 = 7_000
    /// モデルの点に足す、辞書のコストの重み。めったに使わない単語が出るのを抑える
    private static let costWeight = 0.2
    /// 声に出した形で打った数字と英字のコスト
    private static let spokenNumberCost: Int32 = 4_000, spokenTimeCost: Int32 = 5_500, spokenLettersCost: Int32 = 6_000
    /// 「10点にする」の「てんに」のように、助詞の「に」かもしれない小数に足すコスト
    private static let ambiguousDecimalCost: Int32 = 1_500
    /// 「まるいち」→「①」のコスト。単独なら 1 番目に、「丸ごと」「丸にする」では普通の言葉が前に出る大きさにする
    private static let circledNumberCost: Int32 = 4_000

    /// 表記の異なる候補を最大 limit 個返す。文全体の自然さを見たコストの小さい順で、1 番目は言葉の相性も見て選ぶ。
    /// context は読みの前にある文。「近所の医者に」の後なら「見てもらった」より「診てもらった」を選べるようになる
    public func convert(_ reading: String, after context: String = "", limit: Int = 1) -> [Candidate] {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty, limit > 0 else { return [] }
        let lattice = buildLattice(scalars)
        let draft = cheapest(lattice, reading)
        // とても長い読みはモデルで調べられないので、辞書のコストだけで選ぶ
        let (scored, scale) = rescore(lattice, reading, draft: draft.text, context: context) ?? (lattice, 1)
        var candidates = search(scored, reading, limit: max(limit, Self.comparedCount))
        // 調べきれなかったときは、コストが最小のものだけを返す
        if candidates.isEmpty { return [cheapest(scored, reading)] }
        let collocation = Collocation(dictionary: dictionary)
        let costs = candidates.prefix(Self.comparedCount).map {
            Double($0.cost) - Double(collocation.score(of: Array($0.text.unicodeScalars))) * scale
        }
        candidates.insert(candidates.remove(at: costs.indices.min { costs[$0] < costs[$1] } ?? 0), at: 0)
        return Array(candidates.prefix(limit))
    }

    /// 見込みのある単語だけを残し、文全体を見た点をコストにして組み立て直す。scale は、点の単位をコストの単位に直す倍率
    private func rescore(_ lattice: Lattice, _ reading: String, draft: String, context: String) -> (lattice: Lattice, scale: Double)? {
        let scalars = reading.unicodeScalars
        let positions = Array(scalars.indices) + [scalars.endIndex]
        var nodes = promisingNodes(in: lattice)

        // 品詞だけ違う単語が多いので、点は 1 回だけ求める
        var indices: [SentenceModel.Piece: Int] = [:], pieces: [SentenceModel.Piece] = []
        let pieceOfNode = nodes.map { node in
            let part = Substring(scalars[positions[Int(node.start)]..<positions[Int(node.end)]]).unicodeScalars
            let piece = SentenceModel.Piece(
                start: Int(node.start), end: Int(node.end), surface: surface(of: node, lattice, reading: part), cost: Int(node.wordCost),
                kind: node.entry != -1 ? .word : node.wordCost == 0 ? .literal : .kana
            )
            if let index = indices[piece] { return index }
            indices[piece] = pieces.count
            pieces.append(piece)
            return pieces.count - 1
        }
        guard let costs = model.costs(of: pieces, draft: draft, reading: Array(scalars), context: context) else { return nil }
        let scale = 1 / (model.connectionWeight + Self.costWeight)
        for index in nodes.indices { nodes[index].wordCost = Int32((costs[pieceOfNode[index]] + Self.costWeight * Double(nodes[index].wordCost)) * scale) }
        return (connect(nodes, spoken: lattice.spoken, count: scalars.count), scale)
    }

    private func cheapest(_ lattice: Lattice, _ reading: String) -> Candidate {
        var path: [Int] = []
        var index = lattice.best
        while index >= 0 {
            path.append(index)
            index = Int(lattice.nodes[index].previous)
        }
        return candidate(path.reversed(), lattice, reading, cost: lattice.bestCost)
    }

    // MARK: - 最小コストの計算

    private struct Lattice {
        var nodes: [Node] = []
        /// 辞書に無い表記の数字と英字
        var spoken: [String] = []
        /// 位置ごとの、そこで終わる単語
        var ending: [[Int32]]
        var best = -1
        var bestCost: Int32 = 0
    }

    /// 読みのどこかに一致する単語をすべて集めて、つなぐ
    private func buildLattice(_ scalars: [Unicode.Scalar]) -> Lattice {
        let codes = scalars.map { KanaCode.encode($0) ?? KanaCode.none }
        var nodes: [Node] = [], spoken: [String] = []
        nodes.reserveCapacity(scalars.count * 200)
        for start in scalars.indices {
            func add(length: Int, entry: Int, lid: UInt16, rid: UInt16, cost: Int32) {
                nodes.append(Node(start: Int32(start), end: Int32(start + length), entry: Int32(entry), lid: lid, rid: rid, wordCost: cost))
            }
            func add(spoken text: String, length: Int, lid: UInt16, rid: UInt16, cost: Int32) {
                spoken.append(text)
                add(length: length, entry: -1 - spoken.count, lid: lid, rid: rid, cost: cost)
            }
            func add(spoken text: String, length: Int, pos: UInt16, cost: Int32) { add(spoken: text, length: length, lid: pos, rid: pos, cost: cost) }

            if codes[start] == KanaCode.none {
                let (length, pos) = literal(scalars, from: start)
                add(length: length, entry: -1, lid: pos, rid: pos, cost: 0)
                continue
            }
            dictionary.forEachPrefix(of: codes, from: start) { length, range in
                for index in range {
                    let entry = dictionary.entries + index * DictionaryFormat.entryStride
                    add(length: length, entry: index, lid: entry[0], rid: entry[1], cost: Int32(entry[2]))
                }
            }
            for item in Spoken.numbers(in: scalars, from: start) { add(spoken: item.text, length: item.length, pos: POS.number, cost: Self.spokenNumberCost) }
            for item in Spoken.decimals(in: scalars, from: start) {
                let isAmbiguous = scalars[start + item.length - 1] == "に"
                add(spoken: item.text, length: item.length, pos: POS.number, cost: Self.spokenNumberCost + (isAmbiguous ? Self.ambiguousDecimalCost : 0))
            }
            for item in Spoken.times(in: scalars, from: start) { add(spoken: item.text, length: item.length, lid: POS.time, rid: POS.hour, cost: Self.spokenTimeCost) }
            for item in Spoken.circledNumbers(in: scalars, from: start) { add(spoken: item.text, length: item.length, pos: POS.symbol, cost: Self.circledNumberCost) }
            for item in Spoken.letters(in: scalars, from: start) { add(spoken: item.text, length: item.length, pos: POS.properNoun, cost: Self.spokenLettersCost) }
            add(length: 1, entry: -1, lid: POS.unknown, rid: POS.unknown, cost: Self.unknownCost)
        }
        return connect(nodes, spoken: spoken, count: scalars.count)
    }

    /// 単語ごとに、文頭からの最小コストと直前の単語を求める。nodes は start の小さい順
    private func connect(_ nodes: [Node], spoken: [String], count: Int) -> Lattice {
        let posCount = dictionary.posCount
        let connection = dictionary.connection
        var lattice = Lattice(nodes: nodes, spoken: spoken, ending: Array(repeating: [], count: count + 1))

        // 左側は rid ごとに最良の 1 つだけ見ればよいので、つなぐ計算が大きく減る
        var bestByRid = [Int32](repeating: -1, count: posCount)
        var left: [(rid: Int, total: Int32, node: Int32)] = []
        // 同じ lid の単語は最良の左側が同じなので、計算を使い回す
        var stamp = [Int32](repeating: -1, count: posCount)
        var leftCost = [Int32](repeating: 0, count: posCount)
        var leftNode = [Int32](repeating: -1, count: posCount)

        var start: Int32 = -1
        for index in nodes.indices {
            let node = nodes[index]
            if node.start != start {
                start = node.start
                left.removeAll(keepingCapacity: true)
                if start == 0 { left.append((rid: Int(POS.boundary), total: 0, node: -1)) }
                for index in lattice.ending[Int(start)] {
                    let node = lattice.nodes[Int(index)]
                    let slot = Int(bestByRid[Int(node.rid)])
                    if slot < 0 {
                        bestByRid[Int(node.rid)] = Int32(left.count)
                        left.append((rid: Int(node.rid), total: node.total, node: index))
                    } else if node.total < left[slot].total {
                        left[slot] = (rid: Int(node.rid), total: node.total, node: index)
                    }
                }
                for item in left { bestByRid[item.rid] = -1 }
            }
            // 数字の並びの途中など、ここで終わる単語が無い位置からは始めない
            if left.isEmpty { continue }

            let right = Int(node.lid)
            if stamp[right] != start {
                stamp[right] = start
                var minimum = Self.infinity
                var previous: Int32 = -1
                for item in left {
                    let value = item.total + Int32(connection[item.rid * posCount + right])
                    if value < minimum { (minimum, previous) = (value, item.node) }
                }
                if start == 0 { minimum += Int32(dictionary.prefixPenalty[right]) }
                leftCost[right] = minimum
                leftNode[right] = previous
            }
            lattice.nodes[index].total = leftCost[right] + node.wordCost
            lattice.nodes[index].previous = leftNode[right]
            lattice.ending[Int(node.end)].append(Int32(index))
        }

        lattice.bestCost = Self.infinity
        for index in lattice.ending[count] {
            let node = lattice.nodes[Int(index)]
            let total = node.total + endCost(node)
            if total < lattice.bestCost { (lattice.bestCost, lattice.best) = (total, Int(index)) }
        }
        return lattice
    }

    /// その単語を使った文の最小コストが、一番良い文から promisingMargin 以内の単語。文末から逆向きに、続きの最小コストを求めて調べる
    private func promisingNodes(in lattice: Lattice) -> [Node] {
        let nodes = lattice.nodes
        let posCount = dictionary.posCount
        let limit = lattice.bestCost + Self.promisingMargin
        /// その単語より後ろの最小コスト
        var after = [Int32](repeating: Self.infinity, count: nodes.count)
        for index in lattice.ending[lattice.ending.count - 1] { after[Int(index)] = endCost(nodes[Int(index)]) }

        var bestByLid = [Int32](repeating: -1, count: posCount)
        var right: [(lid: Int, cost: Int32)] = []
        var stamp = [Int32](repeating: -1, count: posCount)
        var rightCost = [Int32](repeating: 0, count: posCount)
        var index = nodes.count - 1
        while index >= 0, nodes[index].start > 0 {
            let start = nodes[index].start
            right.removeAll(keepingCapacity: true)
            while index >= 0, nodes[index].start == start {
                defer { index -= 1 }
                guard after[index] < Self.infinity else { continue }
                let lid = Int(nodes[index].lid), cost = nodes[index].wordCost + after[index], slot = Int(bestByLid[lid])
                if slot < 0 {
                    bestByLid[lid] = Int32(right.count)
                    right.append((lid: lid, cost: cost))
                } else if cost < right[slot].cost {
                    right[slot].cost = cost
                }
            }
            for item in right { bestByLid[item.lid] = -1 }
            if right.isEmpty { continue }

            for left in lattice.ending[Int(start)] where nodes[Int(left)].total <= limit {
                let rid = Int(nodes[Int(left)].rid)
                if stamp[rid] != start {
                    stamp[rid] = start
                    let row = dictionary.connection + rid * posCount
                    rightCost[rid] = right.reduce(Self.infinity) { min($0, $1.cost + Int32(row[$1.lid])) }
                }
                after[Int(left)] = rightCost[rid]
            }
        }
        return nodes.indices.filter { after[$0] < Self.infinity && nodes[$0].total + after[$0] <= limit }.map { nodes[$0] }
    }

    private func endCost(_ node: Node) -> Int32 {
        Int32(dictionary.connection[Int(node.rid) * dictionary.posCount + Int(POS.boundary)]) + Int32(dictionary.suffixPenalty[Int(node.rid)])
    }

    /// かな以外の文字を、変換せずそのまま残すひとまとまりにする（数字、英単語、記号 1 文字）。「。。。」だけは「…」にする
    private func literal(_ scalars: [Unicode.Scalar], from start: Int) -> (length: Int, pos: UInt16) {
        func isDigit(_ index: Int) -> Bool { index < scalars.count && (0x30...0x39).contains(scalars[index].value) }
        func isLetter(_ index: Int) -> Bool { index < scalars.count && scalars[index].isASCII && scalars[index].properties.isAlphabetic }

        var end = start
        if isDigit(start) {
            while isDigit(end) || ((scalars[safe: end] == "." || scalars[safe: end] == ",") && isDigit(end + 1)) { end += 1 }
            return (end - start, POS.number)
        }
        if isLetter(start) {
            while isLetter(end) || isDigit(end) { end += 1 }
            return (end - start, POS.properNoun)
        }
        if scalars[start...].starts(with: Self.dots.unicodeScalars) { return (Self.dots.unicodeScalars.count, POS.symbol) }
        let pos: UInt16 = switch scalars[start] {
        case "。": POS.period
        case "、": POS.comma
        case "「", "『", "（", "(", "[": POS.open
        case "」", "』", "）", ")", "]": POS.close
        case "？", "?": POS.question
        case "！", "!": POS.exclamation
        default: POS.symbol
        }
        return (1, pos)
    }

    // MARK: - 2 番目以降の候補

    private struct Partial {
        /// 文末側から見たこの単語
        var node: Int32
        /// 文末側の続き（links の番号。無ければ -1）
        var next: Int32
        /// この単語より文末側で確定したコスト（この単語のコストは含まない）
        var suffix: Int32
        /// 全体のコスト
        var total: Int32
    }

    private func search(_ lattice: Lattice, _ reading: String, limit: Int) -> [Candidate] {
        let nodes = lattice.nodes
        let posCount = dictionary.posCount
        var links: [(node: Int32, next: Int32)] = []
        var heap = Heap()
        for index in lattice.ending[lattice.ending.count - 1] {
            let suffix = endCost(nodes[Int(index)])
            heap.push(Partial(node: index, next: -1, suffix: suffix, total: nodes[Int(index)].total + suffix))
        }

        var results: [Candidate] = []
        var seen = Set<String>()
        var remaining = Self.searchLimit
        while results.count < limit, remaining > 0, let partial = heap.pop() {
            remaining -= 1
            let node = nodes[Int(partial.node)]
            if node.start == 0 {
                var path = [Int(partial.node)]
                var next = partial.next
                while next >= 0 {
                    path.append(Int(links[Int(next)].node))
                    next = links[Int(next)].next
                }
                let result = candidate(path, lattice, reading, cost: partial.total)
                if seen.insert(result.text).inserted { results.append(result) }
                continue
            }
            links.append((node: partial.node, next: partial.next))
            let link = Int32(links.count - 1)
            for index in lattice.ending[Int(node.start)] {
                let previous = nodes[Int(index)]
                let suffix = partial.suffix + node.wordCost + Int32(dictionary.connection[Int(previous.rid) * posCount + Int(node.lid)])
                heap.push(Partial(node: index, next: link, suffix: suffix, total: previous.total + suffix))
            }
        }
        return results
    }

    private func candidate(_ path: [Int], _ lattice: Lattice, _ reading: String, cost: Int32) -> Candidate {
        let scalars = reading.unicodeScalars
        var position = scalars.startIndex
        var phrases: [Word] = []
        var previous: DictionaryFormat.PhraseRole?
        let words = path.map { index -> Word in
            let node = lattice.nodes[index]
            let end = scalars.index(position, offsetBy: Int(node.end - node.start))
            let part = Substring(scalars[position..<end]).unicodeScalars
            position = end
            let word = Word(reading: String(part), surface: surface(of: node, lattice, reading: part))
            let role = dictionary.phraseRole(node.lid)
            if let last = phrases.last, let previous, role.joins(previous) {
                phrases[phrases.count - 1] = Word(reading: last.reading + word.reading, surface: last.surface + word.surface)
            } else {
                phrases.append(word)
            }
            previous = dictionary.phraseRole(node.rid)
            return word
        }
        return Candidate(words: words, phrases: phrases, cost: Int(cost))
    }

    private func surface(of node: Node, _ lattice: Lattice, reading: Substring.UnicodeScalarView) -> String {
        switch node.entry {
        case 0...: dictionary.surface(ofEntry: Int(node.entry), reading: reading)
        case -1: reading.elementsEqual(Self.dots.unicodeScalars) ? "…" : String(reading)
        default: lattice.spoken[-2 - Int(node.entry)]
        }
    }

    /// 全体のコストが小さい順に取り出す二分ヒープ
    private struct Heap {
        private var items: [Partial] = []

        mutating func push(_ item: Partial) {
            items.append(item)
            var child = items.count - 1
            while child > 0 {
                let parent = (child - 1) / 2
                guard items[child].total < items[parent].total else { break }
                items.swapAt(child, parent)
                child = parent
            }
        }

        mutating func pop() -> Partial? {
            guard let first = items.first else { return nil }
            let last = items.removeLast()
            guard !items.isEmpty else { return first }
            items[0] = last
            var parent = 0
            while true {
                var child = parent * 2 + 1
                guard child < items.count else { break }
                if child + 1 < items.count, items[child + 1].total < items[child].total { child += 1 }
                guard items[child].total < items[parent].total else { break }
                items.swapAt(child, parent)
                parent = child
            }
            return first
        }
    }
}

private extension DictionaryFormat.PhraseRole {
    /// 直前の単語と同じ文節に入るか
    func joins(_ previous: Self) -> Bool {
        switch self {
        case .attached: true
        case .suru: previous == .independent || previous == .prefix
        case .number: previous == .number || previous == .prefix
        case .independent, .prefix: previous == .prefix
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
