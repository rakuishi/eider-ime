/// 辞書ファイルの形式。すべてリトルエンディアンで、そのままメモリに割り当てて（mmap）使う。
///
/// 先頭に UInt32 の並び: 識別子, 版, 品詞の数, 読みの数, 単語の数, 相性の組の数, 続いて各セクションの開始位置。
/// 読みは符号順に並んでいて、二分探索で前方一致を調べる。
public enum DictionaryFormat {
    public static let magic: UInt32 = 0x5244_4945 // "EIDR"
    public static let version: UInt32 = 3
    public static let headerCount = 6

    public enum Section: Int, CaseIterable, Sendable {
        /// 品詞のつながりやすさ UInt16[品詞の数 × 品詞の数]（左の単語の rid × 右の単語の lid）
        case connection
        /// 文頭・文末に来にくい品詞への上乗せ UInt16[品詞の数]
        case prefixPenalty, suffixPenalty
        /// 品詞ごとの、文節の区切り方 UInt8[品詞の数]（PhraseRole）
        case phraseRoles
        /// 読み i の符号は readingBytes[readingOffsets[i]..<readingOffsets[i + 1]]
        case readingOffsets, readingBytes
        /// 読み i の単語は entries の entryStarts[i]..<entryStarts[i + 1]（コストの小さい順）
        case entryStarts
        /// 単語 1 つにつき UInt16 が 5 つ: lid, rid, コスト, 表記の位置（下位・上位）
        case entries
        /// 表記。長さ 1 バイト + UTF-8
        case surfaces
        /// 「写真 を 撮」のような言葉の組の CollocationHash UInt32（昇順）と、その点数 UInt8（collocationUnit 単位）
        case collocationKeys, collocationScores
    }

    /// 文節に区切るときの、単語の役割
    public enum PhraseRole: UInt8, Sendable {
        /// 新しい文節を始める（名詞、動詞など）
        case independent
        /// 前の単語に付く（助詞、助動詞、接尾辞など）
        case attached
        /// 次の単語とひとまとまりになる（「お」「ご」など）
        case prefix
        /// 数。続いた数はひとまとまりにする
        case number
        /// 「する」。名詞の直後なら前に付く
        case suru
    }

    public static let entryStride = 5
    public static let collocationUnit = 16
    /// 表記の位置の代わりに入れる印
    public static let sameAsReading: UInt32 = 0xFFFF_FFFF
    public static let katakanaOfReading: UInt32 = 0xFFFF_FFFE
}

/// 名詞・助詞・漢字を続けて 1 つの数にする（FNV-1a）。辞書には文字列の代わりにこれだけを入れて小さくする。
/// 約 60 万組なので、無関係な組とたまたま一致するのは 1 万回に 1〜2 回
public struct CollocationHash: Sendable {
    public private(set) var value: UInt32 = 2_166_136_261

    public init() {}

    @inline(__always)
    public mutating func combine(_ scalar: Unicode.Scalar) {
        value = (value ^ (scalar.value & 0xFF)) &* 16_777_619
        value = (value ^ (scalar.value >> 8)) &* 16_777_619
    }
}
