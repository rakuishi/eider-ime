// インストールした EiderIME.app を入力ソースとして macOS に登録する: swift scripts/register.swift <.app のパス>
import Carbon

let status = TISRegisterInputSource(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL)
print("TISRegisterInputSource: \(status)")
exit(status == noErr ? 0 : 1)
