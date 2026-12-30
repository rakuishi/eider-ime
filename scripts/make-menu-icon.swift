// TISIconLabels を使わない画面のためのアイコンを、macOS が描くものと同じ形で書き出す: swift scripts/make-menu-icon.swift App/EiderIcon.pdf
import AppKit

var box = CGRect(x: 0, y: 0, width: 22, height: 16)
let context = CGContext(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, mediaBox: &box, nil)!
context.beginPDFPage(nil)
let font = CTFontCreateWithName("HiraginoSans-W6" as CFString, 11.8, nil)
var character: UniChar = Array("あ".utf16)[0]
var glyph = CGGlyph()
CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
let bounds = CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1)
var move = CGAffineTransform(translationX: 11 - bounds.midX, y: 8 - bounds.midY)
context.addPath(CGPath(roundedRect: box, cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
context.addPath(CTFontCreatePathForGlyph(font, glyph, &move)!)
// 重なった部分を抜くと、文字の形に背景が透ける
context.fillPath(using: .evenOdd)
context.endPDFPage()
context.closePDF()
