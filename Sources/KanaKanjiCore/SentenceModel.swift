import Accelerate
import Foundation

/// 文全体を見て、候補の単語ごとの自然さに点を付ける小さなモデル（shuntelligence S9、約 640 万パラメータ）。
///
/// 前の文、読み、辞書だけで選んだ変換を Transformer に通し、「読みのこの区間」と「この表記」の近さを点にする。
/// 計算の手順は shunti IME の推論エンジン（MIT License）に合わせている。
public final class SentenceModel: @unchecked Sendable {
    public enum LoadError: Error { case cannotOpen, invalidFormat }

    /// 候補を作る単語 1 つ
    struct Piece: Hashable {
        enum Kind: Int { case word = 0, kana = 1, literal = 3 }

        /// 読みの中での位置
        let start: Int, end: Int
        let surface: String
        let cost: Int
        let kind: Kind
    }

    /// 全結合層。weights は 入力 × 出力
    private struct Linear {
        let weights: UnsafePointer<Float>
        let bias: UnsafePointer<Float>
        let input: Int, output: Int
    }

    private struct Norm {
        let scale: UnsafePointer<Float>
        let offset: UnsafePointer<Float>
    }

    private struct Layer {
        let attentionNorm: Norm, attentionInput: Linear, attentionOutput: Linear
        let forwardNorm: Norm, forwardInput: Linear, forwardOutput: Linear
    }

    private static let unknownToken = 1, separator = 2
    private static let longestSurface = 16
    /// 使う前の文の長さ。モデルは 80 文字まで読めるが、長いほど遅くなり、20 文字より増やしても正解はほとんど増えない
    /// （前の文がある 3,004 問で、0 文字 2,274 問、10 文字 2,387 問、20 文字 2,400 問、80 文字 2,404 問）
    public static let longestContext = 20
    /// 学習で決められた、単語のコストの重み
    let wordWeight: Double
    /// 学習で決められた、品詞のつながりのコストの重み
    let connectionWeight: Double

    // 読み込んだ後は書き換えないので、どのスレッドから使ってもよい
    private let file: Data
    private var expanded: [UnsafeMutablePointer<Float>] = []
    private let size: Int, headCount: Int, keySize: Int
    private let longestInput: Int, longestDraft: Int
    private var tokens: [Unicode.Scalar: Int] = [:]
    private let characterScales: UnsafePointer<Float>, characters: UnsafePointer<Int8>
    private let segments: UnsafePointer<Float>, positions: UnsafePointer<Float>
    private var layers: [Layer] = []
    private let outputNorm: Norm
    private let end: UnsafePointer<Float>
    private let spanInput: Linear, spanOutput: Linear, spanGate: Linear
    private let surfaceInput: Linear, surfaceOutput: Linear
    /// 種類と長さ（と、使っていない個人化）の分
    private let kinds: UnsafePointer<Float>, lengths: UnsafePointer<Float>
    private let personal: [UnsafePointer<Float>]

    public init(contentsOf url: URL) throws {
        guard let file = try? Data(contentsOf: url, options: .alwaysMapped) else { throw LoadError.cannotOpen }
        // 割り当てたメモリは file を持っている間は動かない
        let bytes = file.withUnsafeBytes { $0 }
        var offset = 0
        func value<T>(_: T.Type = T.self) throws -> T {
            guard offset + MemoryLayout<T>.size <= bytes.count else { throw LoadError.invalidFormat }
            defer { offset += MemoryLayout<T>.size }
            return bytes.loadUnaligned(fromByteOffset: offset, as: T.self)
        }
        func integer() throws -> Int { Int(try value(Int32.self)) }
        func array<T>(_ count: Int) throws -> UnsafePointer<T> {
            offset = (offset + 7) & ~7
            guard count >= 0, offset + count * MemoryLayout<T>.stride <= bytes.count else { throw LoadError.invalidFormat }
            defer { offset += count * MemoryLayout<T>.stride }
            return (bytes.baseAddress! + offset).assumingMemoryBound(to: T.self)
        }

        guard try value(UInt32.self) == 0x314D_4B4B /* "KKM1" */, try integer() == 6 else { throw LoadError.invalidFormat }
        let vocabulary = try integer(), size = try integer(), layerCount = try integer(), headCount = try integer()
        let forwardSize = try integer(), keySize = try integer(), longestInput = try integer(), segmentCount = try integer()
        _ = try integer() // 読める前の文の長さ（80 文字）。longestContext の方が短いので使わない
        longestDraft = try integer()
        let kindCount = try integer() >> 8
        wordWeight = Double(try value(Float.self))
        connectionWeight = Double(try value(Float.self))
        guard vocabulary > 4, size > 0, headCount > 0, size % headCount == 0, segmentCount > 2, kindCount > Piece.Kind.literal.rawValue else { throw LoadError.invalidFormat }
        for index in 0..<(try integer()) {
            guard let scalar = Unicode.Scalar(try value(UInt32.self)), index + 4 < vocabulary else { throw LoadError.invalidFormat }
            tokens[scalar] = index + 4
        }

        func norm() throws -> Norm { Norm(scale: try array(size), offset: try array(size)) }
        characterScales = try array(vocabulary)
        characters = try array(vocabulary * size)
        segments = try array(segmentCount * size)
        positions = try array(longestInput * size)
        var expanded: [UnsafeMutablePointer<Float>] = []
        /// 出力ごとの倍率と 8 ビット整数で入っている重みを、小数に戻す
        func compressed(_ input: Int, _ output: Int) throws -> Linear {
            let scales: UnsafePointer<Float> = try array(output), integers: UnsafePointer<Int8> = try array(input * output)
            let weights = UnsafeMutablePointer<Float>.allocate(capacity: input * output)
            expanded.append(weights)
            vDSP_vflt8(integers, 1, weights, 1, vDSP_Length(input * output))
            for row in 0..<input { vDSP_vmul(weights + row * output, 1, scales, 1, weights + row * output, 1, vDSP_Length(output)) }
            return Linear(weights: weights, bias: try array(output), input: input, output: output)
        }
        var layers: [Layer] = []
        do {
            for _ in 0..<layerCount {
                layers.append(Layer(
                    attentionNorm: try norm(), attentionInput: try compressed(size, 3 * size), attentionOutput: try compressed(size, size),
                    forwardNorm: try norm(), forwardInput: try compressed(size, forwardSize), forwardOutput: try compressed(forwardSize, size)
                ))
            }
            outputNorm = try norm()
            end = try array(size)
            spanInput = Linear(weights: try array(3 * size * size), bias: try array(size), input: 3 * size, output: size)
            spanOutput = Linear(weights: try array(size * keySize), bias: try array(keySize), input: size, output: keySize)
            let surfaceWeights: UnsafePointer<Float> = try array(3 * size * size)
            kinds = try array(kindCount * size)
            lengths = try array((Self.longestSurface + 1) * size)
            surfaceInput = Linear(weights: surfaceWeights, bias: try array(size), input: 3 * size, output: size)
            surfaceOutput = Linear(weights: try array(size * keySize), bias: try array(keySize), input: size, output: keySize)
            spanGate = Linear(weights: try array(keySize * keySize), bias: try array(keySize), input: keySize, output: keySize)
            let userCount = try integer(), styleCount = try integer()
            var personal: [UnsafePointer<Float>] = []
            for count in [userCount, styleCount] where count > 0 { personal.append(try array(count * size)) }
            self.personal = personal
        } catch {
            expanded.forEach { $0.deallocate() }
            throw error
        }
        self.file = file
        self.size = size
        self.headCount = headCount
        self.keySize = keySize
        self.longestInput = longestInput
        self.layers = layers
        self.expanded = expanded
    }

    deinit { expanded.forEach { $0.deallocate() } }

    /// 単語ごとの点。小さいほど自然で、単位は変換のコストに connectionWeight を掛けたもの。長すぎて調べられなければ nil。
    /// draft は一番ありそうな変換、context は読みの前にある文
    func costs(of pieces: [Piece], draft: String, reading: [Unicode.Scalar], context: String) -> [Double]? {
        guard !reading.isEmpty else { return nil }
        let draft = draft.unicodeScalars.prefix(longestDraft)
        let input = [(Self.separator, 0)] + reading.map { (token($0), 1) } + [(Self.separator, 2)] + draft.map { (token($0), 2) }
        guard input.count <= longestInput else { return nil }
        let before = context.unicodeScalars.suffix(min(Self.longestContext, longestInput - input.count)).map { (token($0), 0) }
        let encoded = encode(before + input).dropFirst(before.count * size)
        return costs(of: pieces, readingCount: reading.count, encoded: Array(encoded))
    }

    private func token(_ scalar: Unicode.Scalar) -> Int { tokens[scalar] ?? Self.unknownToken }

    // MARK: - 前の文、読み、辞書だけで選んだ変換を読み込む

    private func encode(_ input: [(token: Int, segment: Int)]) -> [Float] {
        let count = input.count, headSize = size / headCount
        var state = [Float](repeating: 0, count: count * size)
        for (row, item) in input.enumerated() {
            state.withUnsafeMutableBufferPointer {
                let target = $0.baseAddress! + row * size
                addCharacter(item.token, to: target)
                add(segments + item.segment * size, to: target, count: size)
                add(positions + row * size, to: target, count: size)
            }
        }
        var query = [Float](repeating: 0, count: count * headSize), key = query, value = query, mixed = query
        var transposed = query
        var attention = [Float](repeating: 0, count: count * count)
        var joined = [Float](repeating: 0, count: count * size)
        for layer in layers {
            let projected = apply(layer.attentionInput, normalize(state, layer.attentionNorm))
            for head in 0..<headCount {
                projected.withUnsafeBufferPointer {
                    let source = $0.baseAddress! + head * headSize
                    copyColumns(source, 3 * size, to: &query, headSize, rows: count)
                    copyColumns(source + size, 3 * size, to: &key, headSize, rows: count)
                    copyColumns(source + 2 * size, 3 * size, to: &value, headSize, rows: count)
                }
                vDSP_mtrans(key, 1, &transposed, 1, vDSP_Length(headSize), vDSP_Length(count))
                vDSP_mmul(query, 1, transposed, 1, &attention, 1, vDSP_Length(count), vDSP_Length(count), vDSP_Length(headSize))
                softmax(&attention, rows: count, scale: 1 / Float(headSize).squareRoot())
                vDSP_mmul(attention, 1, value, 1, &mixed, 1, vDSP_Length(count), vDSP_Length(headSize), vDSP_Length(count))
                joined.withUnsafeMutableBufferPointer {
                    vDSP_mmov(mixed, $0.baseAddress! + head * headSize, vDSP_Length(headSize), vDSP_Length(count), vDSP_Length(headSize), vDSP_Length(size))
                }
            }
            vDSP.add(state, apply(layer.attentionOutput, joined), result: &state)
            var hidden = apply(layer.forwardInput, normalize(state, layer.forwardNorm))
            gelu(&hidden)
            vDSP.add(state, apply(layer.forwardOutput, hidden), result: &state)
        }
        return normalize(state, outputNorm)
    }

    // MARK: - 単語に点を付ける

    private func costs(of pieces: [Piece], readingCount: Int, encoded: [Float]) -> [Double] {
        struct Span: Hashable { let start: Int, end: Int }
        var spanIndices: [Span: Int] = [:], spans: [Span] = []
        let spanOfPiece = pieces.map { piece in
            let span = Span(start: piece.start, end: piece.end)
            if let index = spanIndices[span] { return index }
            spanIndices[span] = spans.count
            spans.append(span)
            return spans.count - 1
        }

        // 区間: 前の境目、後ろの境目、間の平均
        var spanFeatures = [Float](repeating: 0, count: spans.count * 3 * size)
        encoded.withUnsafeBufferPointer { encoded in
            // 先頭は区切りなので、読みの i 文字目は i + 1 行目
            func row(_ index: Int) -> UnsafePointer<Float> { index > readingCount ? end : encoded.baseAddress! + index * size }
            spanFeatures.withUnsafeMutableBufferPointer { features in
                for (index, span) in spans.enumerated() {
                    let target = features.baseAddress! + index * 3 * size
                    for (part, boundary) in [span.start, span.end].enumerated() {
                        vDSP_vadd(row(boundary), 1, row(boundary + 1), 1, target + part * size, 1, vDSP_Length(size))
                        scale(target + part * size, by: 0.5, count: size)
                    }
                    for position in span.start..<span.end { add(row(position + 1), to: target + 2 * size, count: size) }
                    scale(target + 2 * size, by: 1 / Float(span.end - span.start), count: size)
                }
            }
        }
        var hidden = apply(spanInput, spanFeatures)
        gelu(&hidden)
        let spanKeys = apply(spanOutput, hidden), gateKeys = apply(spanGate, spanKeys)

        // 表記: 全部の文字の平均、最初の文字、最後の文字
        var surfaceFeatures = [Float](repeating: 0, count: pieces.count * 3 * size)
        surfaceFeatures.withUnsafeMutableBufferPointer { features in
            for (index, piece) in pieces.enumerated() {
                let target = features.baseAddress! + index * 3 * size, scalars = piece.surface.unicodeScalars
                for scalar in scalars { addCharacter(token(scalar), to: target) }
                scale(target, by: 1 / Float(scalars.count), count: size)
                addCharacter(token(scalars.first!), to: target + size)
                addCharacter(token(scalars.last!), to: target + 2 * size)
            }
        }
        hidden = apply(surfaceInput, surfaceFeatures)
        hidden.withUnsafeMutableBufferPointer {
            for (index, piece) in pieces.enumerated() {
                let target = $0.baseAddress! + index * size
                add(kinds + piece.kind.rawValue * size, to: target, count: size)
                add(lengths + min(piece.surface.unicodeScalars.count, Self.longestSurface) * size, to: target, count: size)
                for table in personal { add(table, to: target, count: size) }
            }
        }
        gelu(&hidden)
        let surfaceKeys = apply(surfaceOutput, hidden)

        let scale = 1 / Float(keySize).squareRoot()
        return pieces.enumerated().map { index, piece in
            let surface = index * keySize..<(index + 1) * keySize
            let span = spanOfPiece[index] * keySize..<(spanOfPiece[index] + 1) * keySize
            let score = vDSP.dot(spanKeys[span], surfaceKeys[surface]) * scale
            // 文脈から、単語のコストをどれくらい信じるか（0〜2）
            let trust = 2 / (1 + exp(-vDSP.dot(gateKeys[span], surfaceKeys[surface]) * scale))
            return wordWeight * Double(trust) * Double(piece.cost) - 1000 * Double(score)
        }
    }

    // MARK: - 計算の部品

    private func apply(_ linear: Linear, _ input: [Float]) -> [Float] {
        let rows = input.count / linear.input
        return [Float](unsafeUninitializedCapacity: rows * linear.output) { output, count in
            let target = output.baseAddress!
            vDSP_mmul(input, 1, linear.weights, 1, target, 1, vDSP_Length(rows), vDSP_Length(linear.output), vDSP_Length(linear.input))
            for row in 0..<rows { add(linear.bias, to: target + row * linear.output, count: linear.output) }
            count = rows * linear.output
        }
    }

    private func normalize(_ input: [Float], _ norm: Norm) -> [Float] {
        let length = vDSP_Length(size)
        return [Float](unsafeUninitializedCapacity: input.count) { output, count in
            input.withUnsafeBufferPointer { input in
                for row in 0..<input.count / size {
                    let source = input.baseAddress! + row * size, target = output.baseAddress! + row * size
                    var mean: Float = 0, power: Float = 0
                    vDSP_meanv(source, 1, &mean, length)
                    mean = -mean
                    vDSP_vsadd(source, 1, &mean, target, 1, length)
                    vDSP_measqv(target, 1, &power, length)
                    scale(target, by: 1 / (power + 1e-5).squareRoot(), count: size)
                    vDSP_vma(target, 1, norm.scale, 1, norm.offset, 1, target, 1, length)
                }
            }
            count = input.count
        }
    }

    private func softmax(_ values: inout [Float], rows: Int, scale factor: Float) {
        let length = vDSP_Length(rows)
        values.withUnsafeMutableBufferPointer { values in
            for index in 0..<rows {
                let row = values.baseAddress! + index * rows
                scale(row, by: factor, count: rows)
                var maximum: Float = 0
                vDSP_maxv(row, 1, &maximum, length)
                maximum = -maximum
                vDSP_vsadd(row, 1, &maximum, row, 1, length)
            }
            var total = Int32(values.count)
            vvexpf(values.baseAddress!, values.baseAddress!, &total)
            for index in 0..<rows {
                let row = values.baseAddress! + index * rows
                var sum: Float = 0
                vDSP_sve(row, 1, &sum, length)
                scale(row, by: 1 / sum, count: rows)
            }
        }
    }

    /// 活性化関数 GELU。誤差関数は多項式で近似する（Abramowitz & Stegun 7.1.26、誤差 1.5e-7 以下）
    private func gelu(_ values: inout [Float]) {
        var powers = values
        var total = Int32(values.count)
        values.withUnsafeMutableBufferPointer { values in
            powers.withUnsafeMutableBufferPointer { powers in
                for index in 0..<values.count { powers[index] = -0.5 * values[index] * values[index] }
                vvexpf(powers.baseAddress!, powers.baseAddress!, &total)
                for index in 0..<values.count {
                    let value = values[index]
                    let t = 1 / (1 + 0.3275911 * 0.70710678 * abs(value))
                    let polynomial = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))))
                    // x > 0 なら x - tail、x < 0 なら -tail
                    values[index] = max(value, 0) - 0.5 * abs(value) * polynomial * powers[index]
                }
            }
        }
    }

    private func addCharacter(_ token: Int, to target: UnsafeMutablePointer<Float>) {
        let row = characters + token * size, scale = characterScales[token]
        for index in 0..<size { target[index] += scale * Float(row[index]) }
    }

    private func add(_ source: UnsafePointer<Float>, to target: UnsafeMutablePointer<Float>, count: Int) {
        vDSP_vadd(source, 1, target, 1, target, 1, vDSP_Length(count))
    }

    private func scale(_ target: UnsafeMutablePointer<Float>, by factor: Float, count: Int) {
        var factor = factor
        vDSP_vsmul(target, 1, &factor, target, 1, vDSP_Length(count))
    }

    private func copyColumns(_ source: UnsafePointer<Float>, _ stride: Int, to target: inout [Float], _ columns: Int, rows: Int) {
        vDSP_mmov(source, &target, vDSP_Length(columns), vDSP_Length(rows), vDSP_Length(stride), vDSP_Length(columns))
    }
}
