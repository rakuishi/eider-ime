import AppKit
import InputMethodKit
import KanaKanjiCore

let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
guard let server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier) else {
    NSLog("EiderIME: IMKServer を開始できませんでした")
    exit(1)
}
if let dictionaryURL = Bundle.main.url(forResource: "eider", withExtension: "dic"), let dictionary = try? SystemDictionary(contentsOf: dictionaryURL),
   let modelURL = Bundle.main.url(forResource: "sentence", withExtension: "model"), let model = try? SentenceModel(contentsOf: modelURL) {
    InputController.session = InputSession(converter: Converter(dictionary: dictionary, model: model))
} else {
    // 辞書やモデルが無くても、ひらがなとカタカナは入力できる
    NSLog("EiderIME: 辞書かモデルを開けませんでした")
}
withExtendedLifetime(server) {
    NSApplication.shared.run()
}
