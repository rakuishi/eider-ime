// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "EiderIME",
    platforms: [.macOS(.v26)],
    targets: [
        // UI に依存しない中核ロジック（ローマ字かな変換、かな漢字変換、変換中の操作）
        .target(name: "KanaKanjiCore"),
        // IME 本体。.app の組み立ては Makefile が行う
        .executableTarget(
            name: "EiderIME",
            dependencies: ["KanaKanjiCore"],
            // InputMethodKit のヘッダーは Swift 6 の並行性チェックに対応していないため、本体だけ 5 モードにする
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Mozc の公開辞書を EiderIME の辞書ファイルに変換するツール
        .executableTarget(name: "DictionaryBuilder", dependencies: ["KanaKanjiCore"], exclude: ["collocations.tsv.gz"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // コマンドで変換を試し、速さと精度を測るツール
        .executableTarget(name: "ConvertTool", dependencies: ["KanaKanjiCore"]),
        .testTarget(name: "KanaKanjiCoreTests", dependencies: ["KanaKanjiCore"]),
    ],
    swiftLanguageModes: [.v6]
)
