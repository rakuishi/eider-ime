// Mozc の公開辞書（テキスト）と言葉の相性を EiderIME の辞書ファイルに変換する:
//   DictionaryBuilder <Mozc のフォルダ> <collocations.tsv> <出力先>
import Foundation
import KanaKanjiCore

struct Entry {
    var codes: [UInt8]
    var reading: String
    var surface: String
    var lid: UInt16
    var rid: UInt16
    var cost: UInt16
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 4 else { fail("使い方: DictionaryBuilder <Mozc のフォルダ> <collocations.tsv> <出力先>") }
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[3])

func lines(_ name: String) -> [Substring] {
    guard let data = try? Data(contentsOf: source.appendingPathComponent(name)) else { fail("\(name) を読めません") }
    return String(decoding: data, as: UTF8.self).split(separator: "\n")
}
func rows(_ name: String) -> [[String]] {
    lines(name).filter { !$0.hasPrefix("#") }.map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
}

/// 英数字は半角、丸括弧は全角にし、波ダッシュは「〜」（U+301C）にそろえる
func normalize(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A: result.append(Unicode.Scalar(scalar.value - 0xFEE0)!)
        case 0x28: result.append("（")
        case 0x29: result.append("）")
        case 0xFF5E: result.append("\u{301C}")
        default: result.append(scalar)
        }
    }
    return String(result)
}

// MARK: - 単語

let filters = rows("dictionary_filter.tsv").compactMap { row -> (Regex<AnyRegexOutput>, Regex<AnyRegexOutput>)? in
    guard row.count >= 2, let key = try? Regex(row[0]), let value = try? Regex(row[1]) else { return nil }
    return (key, value)
}
let files = (0...9).map { "dictionary0\($0).txt" }
var loaded = [[Entry]](repeating: [], count: files.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: files.count) { index in
    var part: [Entry] = []
    for line in lines(files[index]) {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count >= 5, let lid = UInt16(fields[1]), let rid = UInt16(fields[2]), let cost = UInt16(fields[3]) else {
            fail("\(files[index]) に読めない行があります: \(line)")
        }
        // 記号や数字を含む読みは使わない（かな以外は変換せずそのまま残す）
        guard let codes = KanaCode.encode(fields[0]), !codes.isEmpty else { continue }
        part.append(Entry(codes: codes, reading: String(fields[0]), surface: normalize(String(fields[4])), lid: lid, rid: rid, cost: cost))
    }
    lock.withLock { loaded[index] = part }
}
var entries = loaded.flatMap { $0 }
loaded = []

// 補助辞書: 元になる単語と同じ品詞で、コストをずらして足す
let auxiliary = rows("aux_dictionary.tsv")
var additions: [Entry] = []
for row in auxiliary where row.count >= 5 {
    guard let codes = KanaCode.encode(row[0]), let offset = Int(row[4]) else { continue }
    for base in entries where base.reading == row[2] && base.surface == row[3] {
        additions.append(Entry(codes: codes, reading: row[0], surface: normalize(row[1]), lid: base.lid, rid: base.rid,
                               cost: UInt16(clamping: Int(base.cost) + offset)))
    }
}
entries += additions

entries.removeAll { entry in
    filters.contains { key, value in
        (try? value.wholeMatch(in: entry.surface)) != nil && (try? key.wholeMatch(in: entry.reading)) != nil
    }
}

entries.sort { a, b in
    if a.codes != b.codes { return a.codes.lexicographicallyPrecedes(b.codes) }
    if a.cost != b.cost { return a.cost < b.cost }
    if a.surface != b.surface { return a.surface < b.surface }
    return (a.lid, a.rid) < (b.lid, b.rid)
}

// MARK: - 品詞のつながり

let ids = lines("id.def").filter { !$0.hasPrefix("#") }.map { $0.split(separator: " ", maxSplits: 1) }
let connectionLines = lines("connection_single_column.txt")
guard let first = connectionLines.first, let posCount = Int(first.split(separator: " ")[0]),
      connectionLines.count == posCount * posCount + 1, ids.count == posCount else { fail("品詞の数が合いません") }
let connection = connectionLines.dropFirst().map { UInt16($0)! }

/// boundary.def の規則のうち、最初に一致したものの値
func penalties(_ kind: String) -> [UInt16] {
    let rules = lines("boundary.def").filter { $0.hasPrefix(kind) }.map { line -> (Regex<AnyRegexOutput>, UInt16) in
        let fields = line.split(whereSeparator: \.isWhitespace)
        return (try! Regex("^" + fields[1].replacingOccurrences(of: "*", with: "[^,]+")), UInt16(fields[2])!)
    }
    return ids.map { id in rules.first { String(id[1]).firstMatch(of: $0.0) != nil }?.1 ?? 0 }
}

let phraseRoles = ids.map { id -> UInt8 in
    let feature = String(id[1])
    func has(_ prefixes: String...) -> Bool { prefixes.contains { feature.hasPrefix($0) } }
    let role: DictionaryFormat.PhraseRole = if has("動詞,自立,*,*,サ変・スル") { .suru }
        else if has("接頭詞") { .prefix }
        else if has("名詞,数") { .number }
        else if has("助詞", "助動詞", "名詞,接尾,", "動詞,接尾", "形容詞,接尾", "名詞,非自立", "動詞,非自立", "形容詞,非自立") { .attached }
        else if has("記号"), !has("記号,括弧開") { .attached }
        else { .independent }
    return role.rawValue
}

// MARK: - 言葉の相性（scripts/make-collocations.py で作ったもの）

guard let collocationText = try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8) else { fail("相性のデータを読めません") }
var collocations: [UInt32: UInt8] = [:]
for line in collocationText.split(separator: "\n") {
    let fields = line.split(separator: "\t")
    guard fields.count == 4, let score = Int(fields[3]) else { fail("相性のデータに読めない行があります: \(line)") }
    var hash = CollocationHash()
    for scalar in fields[0..<3].joined().unicodeScalars { hash.combine(scalar) }
    let value = UInt8(clamping: score / DictionaryFormat.collocationUnit)
    collocations[hash.value] = max(collocations[hash.value] ?? 0, value)
}
let collocationKeys = collocations.keys.sorted()

// MARK: - 書き出し

var readingOffsets: [UInt32] = [0], readingBytes: [UInt8] = [], entryStarts: [UInt32] = [0]
var words: [UInt16] = [], surfaces: [UInt8] = [], surfaceOffsets: [String: UInt32] = [:]
words.reserveCapacity(entries.count * DictionaryFormat.entryStride)
var index = 0
while index < entries.count {
    let codes = entries[index].codes
    let katakana = KanaCode.katakana(entries[index].reading)
    readingBytes += codes
    readingOffsets.append(UInt32(readingBytes.count))
    while index < entries.count, entries[index].codes == codes {
        let entry = entries[index]
        let offset: UInt32
        if entry.surface == entry.reading {
            offset = DictionaryFormat.sameAsReading
        } else if entry.surface == katakana {
            offset = DictionaryFormat.katakanaOfReading
        } else if let known = surfaceOffsets[entry.surface] {
            offset = known
        } else {
            let bytes = Array(entry.surface.utf8)
            guard bytes.count < 256 else { fail("表記が長すぎます: \(entry.surface)") }
            offset = UInt32(surfaces.count)
            surfaces.append(UInt8(bytes.count))
            surfaces += bytes
            surfaceOffsets[entry.surface] = offset
        }
        words += [entry.lid, entry.rid, entry.cost, UInt16(truncatingIfNeeded: offset), UInt16(offset >> 16)]
        index += 1
    }
    entryStarts.append(UInt32(index))
}

func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBytes { Data($0) } }
let sections: [DictionaryFormat.Section: Data] = [
    .connection: bytes(connection), .prefixPenalty: bytes(penalties("PREFIX")), .suffixPenalty: bytes(penalties("SUFFIX")),
    .phraseRoles: Data(phraseRoles),
    .readingOffsets: bytes(readingOffsets), .readingBytes: Data(readingBytes), .entryStarts: bytes(entryStarts),
    .entries: bytes(words), .surfaces: Data(surfaces),
    .collocationKeys: bytes(collocationKeys), .collocationScores: Data(collocationKeys.map { collocations[$0]! }),
]
var header: [UInt32] = [DictionaryFormat.magic, DictionaryFormat.version, UInt32(posCount), UInt32(entryStarts.count - 1), UInt32(entries.count),
                        UInt32(collocationKeys.count)]
var body = Data()
let headerSize = (DictionaryFormat.headerCount + DictionaryFormat.Section.allCases.count) * 4
for section in DictionaryFormat.Section.allCases {
    header.append(UInt32(headerSize + body.count))
    body += sections[section]!
    body += Data(count: (4 - body.count % 4) % 4)
}
do {
    try (bytes(header) + body).write(to: output, options: .atomic)
} catch { fail("書き出せません: \(error.localizedDescription)") }
print("読み \(entryStarts.count - 1)、単語 \(entries.count)、相性 \(collocationKeys.count)、\((headerSize + body.count) / 1_000_000)MB → \(output.lastPathComponent)")
for section in DictionaryFormat.Section.allCases { print("  \(section): \(sections[section]!.count / 1000)KB") }
