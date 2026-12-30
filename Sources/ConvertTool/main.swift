// 変換を試し、速さと精度を測る（モデルは辞書と同じフォルダの sentence.model を使う）:
//   ConvertTool <辞書> [--limit 候補の数]     1 行ずつ読みを受け取って変換する
//   ConvertTool <辞書> --bench               速さとメモリを測る
//   ConvertTool <辞書> --eval <評価ファイル> [--verbose]
import Foundation
import KanaKanjiCore

/// 実際に使っているメモリ（辞書の読み込み分は、必要なら捨てられるので含まれない）
func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_000_000 : .nan
}
func milliseconds(_ duration: Duration) -> Double { Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000 }
func format(_ value: Double) -> String { String(format: "%.3f", value) }

func bench(_ converter: Converter, loading: Duration) {
    let sentences = [
        "きょう", "へんかん", "きょうはいいてんきですね", "あしたのかいぎのしりょうをおおくりします",
        "きょうはあさからあめがふっていたのでいえでほんをよんでいました",
        "このきのうはらいしゅうのりりーすにふくめるよていなのでかくにんをおねがいします",
    ]
    print("辞書を開く \(format(milliseconds(loading)))ms、メモリ \(format(footprint()))MB")
    let clock = ContinuousClock()
    for sentence in sentences {
        var line = "\(sentence.count)文字:"
        for limit in [1, 9] {
            let first = milliseconds(clock.measure { _ = converter.convert(sentence, limit: limit) })
            var times: [Double] = []
            for _ in 0..<200 { times.append(milliseconds(clock.measure { _ = converter.convert(sentence, limit: limit) })) }
            times.sort()
            line += "  候補\(limit)個 初回\(format(first)) 中央\(format(times[100])) 99%\(format(times[197]))ms"
        }
        print(line)
    }
    print("変換後のメモリ \(format(footprint()))MB")
}

/// Mozc の評価ファイルで精度を測る。行ごとに Mozc 自身の合否も書かれているので、並べて比べる
func evaluate(_ converter: Converter, path: String, verbose: Bool) throws {
    var passed = 0, mozcPassed = 0, total = 0
    for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 5, fields[3].hasPrefix("Conversion") else { continue }
        let command = fields[3].split(separator: " ")
        // 数字は常に半角にする方針なので、正解の全角数字を半角にそろえる
        let expected = String(String.UnicodeScalarView(fields[4].unicodeScalars.map {
            (0xFF10...0xFF19).contains($0.value) ? Unicode.Scalar($0.value - 0xFEE0)! : $0
        }))
        let rank = Int(command.last!) ?? 1
        let texts = converter.convert(fields[1], limit: rank).map(\.text)
        let result = texts.first ?? ""
        let ok: Bool
        if command.contains("Match") {
            let matched = try Regex(expected).wholeMatch(in: result) != nil
            ok = matched != command.contains("Not")
        } else {
            ok = texts.contains(expected) != command.contains("Not")
        }
        total += 1
        if ok { passed += 1 }
        let mozc = fields[0] == "OK:"
        if mozc { mozcPassed += 1 }
        if verbose, !ok { print("\(mozc ? "Mozcは正解" : "Mozcも誤り")\t\(fields[1])\t\(result)\t\(fields[3])\t\(expected)") }
    }
    print("正解 \(passed)/\(total)（Mozc は \(mozcPassed)/\(total)）")
}

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }
guard let path = arguments.first else { print("使い方: ConvertTool <辞書> [--limit N | --bench | --eval <ファイル> [--verbose]]"); exit(1) }

var dictionary: SystemDictionary!
let loading = try ContinuousClock().measure { dictionary = try SystemDictionary(contentsOf: URL(fileURLWithPath: path)) }
let model = try SentenceModel(contentsOf: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("sentence.model"))
let converter = Converter(dictionary: dictionary, model: model)
if arguments.contains("--bench") {
    bench(converter, loading: loading)
} else if let file = option("--eval") {
    try evaluate(converter, path: file, verbose: arguments.contains("--verbose"))
} else {
    let limit = option("--limit").flatMap { Int($0) } ?? 5
    while let line = readLine() {
        for (index, candidate) in converter.convert(line, limit: limit).enumerated() {
            print("\(index + 1). \(candidate.text)  [\(candidate.phrases.map(\.surface).joined(separator: "|"))] \(candidate.cost)")
        }
    }
}
