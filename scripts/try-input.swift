// 小さなウィンドウの入力欄で EiderIME に切り替えてキーを送り、結果を表示して元の入力ソースに戻す
import AppKit
import Carbon

func id(_ s: TISInputSource) -> String {
    Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(s, kTISPropertyInputSourceID)!).takeUnretainedValue() as String
}
func wait(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true),
           event.type != .keyDown { NSApp.sendEvent(event) } // テスト中に打たれた本物のキーは混ぜない
    }
}
// 引数で別の入力ソースも試せる（比較用）: try-input RomajiTyping.Japanese
let suffix = CommandLine.arguments.dropFirst().first ?? "EiderIME.Japanese"
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 360, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
window.title = "Test: EiderIME.Japanese"
let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
window.contentView = view
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
window.makeFirstResponder(view)
wait(0.5)

let original = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
let all = TISCreateInputSourceList(nil, false).takeRetainedValue() as! [TISInputSource]
guard let target = all.first(where: { id($0).hasSuffix(suffix) }) else { print("\(suffix) が有効になっていません"); exit(1) }
print("アプリが前面:", app.isActive, " 切り替え:", TISSelectInputSource(target))
wait(2)
print("今の入力ソース:", id(TISCopyCurrentKeyboardInputSource().takeRetainedValue()), " 入力欄側:", view.inputContext?.selectedKeyboardInputSource ?? "-")

// NSEvent を直接作ると IME に渡らないので、CGEvent から作る
let codes: [Character: UInt16] = [
    "a": 0, "s": 1, "d": 2, "h": 4, "g": 5, "k": 40, "y": 16, "o": 31, "u": 32, "i": 34, "t": 17, "e": 14, "n": 45, "m": 46, "r": 15, "b": 11, "w": 13,
    "⌥": 7 /* Option+X */, ",": 43, ".": 47, "␣": 49, "⏎": 36, "⎋": 53, "←": 123, "→": 124,
]
/// テスト中に別のアプリへ切り替わったか。切り替わると IME にキーが届かず、結果は当てにならない
var focusLost = false
func press(_ keys: String) {
    for key in keys {
        let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: codes[key]!, keyDown: true)!
        event.flags = key == "⌥" ? .maskAlternate : []
        if !NSApp.isActive || !window.isKeyWindow { focusLost = true }
        view.keyDown(with: NSEvent(cgEvent: event)!)
        wait(0.05)
    }
}
/// EiderIME が画面に出しているウィンドウ（候補ウィンドウ）の位置
func candidateWindows() -> [CGRect] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t).flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }?.hasSuffix("EiderIME") == true }
        .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
}
for (keys, expected) in [("kyouha", "きょうは"), ("⏎", "きょうは"), ("kyouha␣", "今日は"), (",", "今日は、"), ("⏎", "今日は、"), (".␣", "."), ("⏎", "."), ("kyouhayamaninobotteshashinwototta␣→", "今日は山に登って写真を撮った"), ("⏎", "今日は山に登って写真を撮った"), ("kana⌥", "カナ"), ("⏎", "カナ"), ("kana␣⌥⌥", "かな"), ("⏎", "かな"), ("kana⎋", "")] {
    let before = view.string
    press(keys)
    let text = view.string
    print(text.hasSuffix(expected) ? "OK" : "NG", keys, "→", text.debugDescription, view.hasMarkedText() ? "未確定" : "確定")
    if !view.hasMarkedText(), !before.isEmpty { view.string = "" }
}
// 前の文を読んで漢字を選ぶ
view.string = "昨日は雨だった。\n近所の医者に"
view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
press("mitemoratta␣")
print(view.string.hasSuffix("近所の医者に診てもらった") ? "OK" : "NG", "前の文を見て変換", view.string.debugDescription)
press("⏎"); view.string = ""
press("kyouhayamaninobotteshashinwototta␣")
print(candidateWindows().isEmpty ? "OK" : "NG", "1回目のスペースでは候補ウィンドウなし")
press("␣"); wait(0.2)
print(candidateWindows().count == 1 ? "OK" : "NG", "2回目のスペースで候補ウィンドウ", candidateWindows(), "入力欄", window.frame)
press("⏎"); wait(0.2)
print(candidateWindows().isEmpty ? "OK" : "NG", "確定で候補ウィンドウが消える", view.string)
if focusLost { print("途中で別のアプリに切り替わったので、結果は無効です。もう一度試してください") }
_ = TISSelectInputSource(original)
wait(0.5)
print("元に戻した:", id(TISCopyCurrentKeyboardInputSource().takeRetainedValue()))
