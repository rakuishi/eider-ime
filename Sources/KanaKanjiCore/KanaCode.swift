/// 辞書の読みに使う 1 文字 1 バイトの符号。ひらがな（ぁ〜ゖ）と「ー」だけを扱う。
public enum KanaCode {
    static let none: UInt8 = 0
    static let prolongedSound: UInt8 = 87

    public static func encode(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x3041...0x3096: UInt8(scalar.value - 0x3040)
        case 0x30FC: prolongedSound
        default: nil
        }
    }

    /// 読みに辞書で扱えない文字があれば nil
    public static func encode(_ reading: some StringProtocol) -> [UInt8]? {
        var codes: [UInt8] = []
        for scalar in reading.unicodeScalars {
            guard let code = encode(scalar) else { return nil }
            codes.append(code)
        }
        return codes
    }

    public static func katakana(_ reading: some StringProtocol) -> String {
        var result = String.UnicodeScalarView()
        for scalar in reading.unicodeScalars {
            result.append((0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60)! : scalar)
        }
        return String(result)
    }
}
