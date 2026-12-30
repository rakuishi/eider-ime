import Foundation

/// 辞書ファイルをメモリに割り当てて読む。必要な部分だけが読み込まれるので、開くのは一瞬で終わる。
public final class SystemDictionary: @unchecked Sendable {
    public enum LoadError: Error { case cannotOpen, invalidFormat }

    // 割り当てたメモリは書き換えないので、どのスレッドから読んでもよい
    private let base: UnsafeRawPointer
    private let size: Int
    let posCount: Int
    let readingCount: Int
    let connection: UnsafePointer<UInt16>
    let prefixPenalty: UnsafePointer<UInt16>
    let suffixPenalty: UnsafePointer<UInt16>
    private let phraseRoles: UnsafePointer<UInt8>
    private let readingOffsets: UnsafePointer<UInt32>
    private let readingBytes: UnsafePointer<UInt8>
    private let entryStarts: UnsafePointer<UInt32>
    let entries: UnsafePointer<UInt16>
    private let surfaces: UnsafePointer<UInt8>
    private let collocationCount: Int
    private let collocationKeys: UnsafePointer<UInt32>
    private let collocationScores: UnsafePointer<UInt8>

    public init(contentsOf url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw LoadError.cannotOpen }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw LoadError.cannotOpen }
        let size = Int(info.st_size)
        let sections = DictionaryFormat.Section.allCases
        let headerSize = (DictionaryFormat.headerCount + sections.count) * 4
        guard size > headerSize else { throw LoadError.invalidFormat }
        guard let map = mmap(nil, size, PROT_READ, MAP_PRIVATE, descriptor, 0), map != MAP_FAILED else { throw LoadError.cannotOpen }
        let base = UnsafeRawPointer(map)
        let header = base.assumingMemoryBound(to: UInt32.self)
        let offsets = sections.map { Int(header[DictionaryFormat.headerCount + $0.rawValue]) }
        guard header[0] == DictionaryFormat.magic, header[1] == DictionaryFormat.version,
              offsets.allSatisfy({ $0 >= headerSize && $0 < size && $0 % 4 == 0 }) else {
            munmap(map, size)
            throw LoadError.invalidFormat
        }
        func pointer<T>(_ section: DictionaryFormat.Section) -> UnsafePointer<T> {
            (base + offsets[section.rawValue]).assumingMemoryBound(to: T.self)
        }
        self.base = base
        self.size = size
        posCount = Int(header[2])
        readingCount = Int(header[3])
        connection = pointer(.connection)
        prefixPenalty = pointer(.prefixPenalty)
        suffixPenalty = pointer(.suffixPenalty)
        phraseRoles = pointer(.phraseRoles)
        readingOffsets = pointer(.readingOffsets)
        readingBytes = pointer(.readingBytes)
        entryStarts = pointer(.entryStarts)
        entries = pointer(.entries)
        surfaces = pointer(.surfaces)
        collocationCount = Int(header[5])
        collocationKeys = pointer(.collocationKeys)
        collocationScores = pointer(.collocationScores)
    }

    deinit { munmap(UnsafeMutableRawPointer(mutating: base), size) }

    /// codes[start...] の先頭に一致する読みを短い順に渡す。符号順に並んだ範囲を 1 文字ずつ狭めていく
    @inline(__always)
    func forEachPrefix(of codes: [UInt8], from start: Int, _ body: (_ length: Int, _ entries: Range<Int>) -> Void) {
        var low = 0, high = readingCount
        var depth = 0
        while start + depth < codes.count {
            let code = codes[start + depth]
            guard code != KanaCode.none else { return }
            low = lowerBound(low, high, depth, code)
            high = lowerBound(low, high, depth, code + 1)
            guard low < high else { return }
            depth += 1
            // 範囲の先頭が、ちょうどこの長さで終わる読みなら一致
            if Int(readingOffsets[low + 1] - readingOffsets[low]) == depth {
                body(depth, Int(entryStarts[low])..<Int(entryStarts[low + 1]))
            }
        }
    }

    /// depth 文字目が code 以上になる最初の読み。短くて depth 文字目が無い読みは最小として扱う
    @inline(__always)
    private func lowerBound(_ low: Int, _ high: Int, _ depth: Int, _ code: UInt8) -> Int {
        var low = low, high = high
        while low < high {
            let middle = (low + high) >> 1
            let position = Int(readingOffsets[middle]) + depth
            let value = position < Int(readingOffsets[middle + 1]) ? readingBytes[position] : KanaCode.none
            if value < code { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// 言葉の組の相性の点数。辞書に無ければ nil
    func collocationScore(_ hash: CollocationHash) -> Int? {
        var low = 0, high = collocationCount
        while low < high {
            let middle = (low + high) >> 1
            if collocationKeys[middle] < hash.value { low = middle + 1 } else { high = middle }
        }
        guard low < collocationCount, collocationKeys[low] == hash.value else { return nil }
        return Int(collocationScores[low]) * DictionaryFormat.collocationUnit
    }

    func phraseRole(_ pos: UInt16) -> DictionaryFormat.PhraseRole { .init(rawValue: phraseRoles[Int(pos)]) ?? .independent }

    func surface(ofEntry index: Int, reading: Substring.UnicodeScalarView) -> String {
        let entry = entries + index * DictionaryFormat.entryStride
        let offset = UInt32(entry[3]) | UInt32(entry[4]) << 16
        switch offset {
        case DictionaryFormat.sameAsReading: return String(reading)
        case DictionaryFormat.katakanaOfReading: return KanaCode.katakana(Substring(reading))
        default:
            let pointer = surfaces + Int(offset)
            return String(decoding: UnsafeBufferPointer(start: pointer + 1, count: Int(pointer[0])), as: UTF8.self)
        }
    }
}
