// EiderIME が macOS に入力ソースとして認識されているかを表示する: swift scripts/list-input-source.swift
import Carbon

let sources = TISCreateInputSourceList(nil, true).takeRetainedValue() as! [TISInputSource]
func value(_ source: TISInputSource, _ key: CFString) -> Any? {
    TISGetInputSourceProperty(source, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
}
var found = false
for source in sources {
    guard let id = value(source, kTISPropertyInputSourceID) as? String, id.contains("EiderIME") else { continue }
    found = true
    print(id, "名前:", value(source, kTISPropertyLocalizedName) ?? "-", "種類:", value(source, kTISPropertyInputSourceType) ?? "-",
          "追加できる:", value(source, kTISPropertyInputSourceIsEnableCapable) ?? "-", "有効:", value(source, kTISPropertyInputSourceIsEnabled) ?? "-")
}
if !found {
    print("EiderIME はまだ認識されていません")
    exit(1)
}
