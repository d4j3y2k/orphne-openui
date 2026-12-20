import CoreGraphics
import CoreText
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// One visible statement, in the space the live labels leave for it.
/// Row names can survive program edits, and a display can change scale.
struct CodeInkRequest: Equatable, Sendable {
    let source: String
    let size: CGSize
    let scale: CGFloat
}

/// Only the finished pixels leave this actor. The typesetter, lines and
/// bitmap context all belong to the same synchronous draw.
actor CodeInkPainter {
    static let shared = CodeInkPainter()

    #if canImport(UIKit)
    private let font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular) as CTFont
    #else
    private let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular) as CTFont
    #endif

    private func attributes(_ kind: CodeHighlighter.Kind) -> [NSAttributedString.Key: Any] {
        let color: CGColor = switch kind {
        case .plain: CGColor(gray: 1, alpha: 0.88)
        case .component: CGColor(red: 0.55, green: 0.78, blue: 1, alpha: 1)
        case .variable: CGColor(red: 0.93, green: 0.55, blue: 0.95, alpha: 1)
        case .string: CGColor(red: 0.72, green: 0.90, blue: 0.62, alpha: 1)
        case .number: CGColor(red: 0.98, green: 0.80, blue: 0.52, alpha: 1)
        }
        return [NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
    }

    func image(for request: CodeInkRequest) -> CGImage? {
        let (size, scale) = (request.size, request.scale)
        guard !Task.isCancelled, !request.source.isEmpty, scale.isFinite, scale > 0,
              size.width > 0, size.height > 0, size.width * scale <= 4096, size.height * scale <= 512 else { return nil }
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setShouldSmoothFonts(false)
        let ink = NSMutableAttributedString(string: "")
        for run in CodeHighlighter.runs(request.source) {
            guard !Task.isCancelled else { return nil }
            ink.append(NSAttributedString(string: run.text, attributes: attributes(run.kind)))
        }
        let typesetter = CTTypesetterCreateWithAttributedString(ink)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let count = size.height >= 1.5 * (ascent + descent) ? 2 : 1
        let pitch = size.height / CGFloat(count)
        var start = 0
        for row in 0..<count where start < ink.length {
            let line: CTLine
            if row == count - 1 {
                let remaining = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: 0))
                let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes(.plain)))
                line = CTLineCreateTruncatedLine(remaining, size.width, .end, dots) ?? remaining
            } else {
                let length = CTTypesetterSuggestLineBreak(typesetter, start, size.width)
                guard length > 0 else { return nil }
                line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length))
                start += length
            }
            let baseline = size.height - pitch * (CGFloat(row) + 0.5) - (ascent - descent) / 2
            context.textPosition = CGPoint(x: 0, y: (baseline * scale).rounded() / scale)
            CTLineDraw(line, context)
        }
        return context.makeImage()
    }
}
