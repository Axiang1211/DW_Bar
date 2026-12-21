import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// QR codes and barcodes for 小工具, made on this device (nothing is sent anywhere).
/// Images come at one pixel per module; views scale them by whole numbers with no smoothing,
/// so every bar stays sharp. Works in the app and in the widget extension.
enum CodeImage {
    /// Software rendering: the widget extension renders without the GPU.
    private static let context = CIContext(options: [.useSoftwareRenderer: true])

    /// The code at one pixel per module, or nil when the content can't be encoded.
    static func cgImage(format: String, content: String) -> CGImage? {
        guard CodeContent.problem(format: format, content: content) == nil else { return nil }
        switch format {
        case "code128": return code128(content)
        case "ean13": return CodeContent.ean13(content).flatMap { ean13($0) }
        default: return qr(content)
        }
    }

    static func qr(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        return context.createCGImage(out, from: out.extent)
    }

    static func code128(_ text: String) -> CGImage? {
        guard let data = text.data(using: .ascii) else { return nil }
        let f = CIFilter.code128BarcodeGenerator()
        f.message = data
        f.quietSpace = 10
        f.barcodeHeight = 40
        guard let out = f.outputImage else { return nil }
        return context.createCGImage(out, from: out.extent)
    }

    // MARK: EAN-13

    private static let left: [String] = ["0001101", "0011001", "0010011", "0111101", "0100011",
                                         "0110001", "0101111", "0111011", "0110111", "0001011"]
    /// Parity of digits 2–7 by the first digit (L = odd, G = even).
    private static let parity: [String] = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG",
                                           "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]

    /// R codes are the L codes inverted; G codes are the R codes reversed.
    private static func rCode(_ d: Int) -> String {
        String(left[d].map { $0 == "0" ? Character("1") : Character("0") })
    }

    private static func gCode(_ d: Int) -> String { String(rCode(d).reversed()) }

    /// The 95 modules of an EAN-13 ("1" = bar).
    static func ean13Modules(_ digits: [Int]) -> String? {
        guard digits.count == 13, digits.allSatisfy({ (0...9).contains($0) }) else { return nil }
        let p = Array(parity[digits[0]])
        var s = "101"
        for i in 1...6 { s += p[i - 1] == "L" ? left[digits[i]] : gCode(digits[i]) }
        s += "01010"
        for i in 7...12 { s += rCode(digits[i]) }
        s += "101"
        return s
    }

    /// EAN-13 drawn by hand: one pixel per module with the quiet zones (11 left, 7 right),
    /// 60 px tall, black on white.
    static func ean13(_ digits: [Int]) -> CGImage? {
        guard let modules = ean13Modules(digits) else { return nil }
        let quietLeft = 11, quietRight = 7
        let width = quietLeft + modules.count + quietRight, height = 60
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 0, alpha: 1)
        for (i, m) in modules.enumerated() where m == "1" {
            ctx.fill(CGRect(x: quietLeft + i, y: 0, width: 1, height: height))
        }
        return ctx.makeImage()
    }

    // MARK: Sharing

    /// A large PNG for sharing: the code scaled by whole numbers with a white margin.
    static func png(format: String, content: String) -> UIImage? {
        guard let cg = cgImage(format: format, content: content) else { return nil }
        let isQR = format != "code128" && format != "ean13"
        let target = 1024
        let scale = max(1, target / max(cg.width, 1))
        let margin = isQR ? 4 * scale : 10 * scale
        let w = cg.width * scale + margin * 2
        let barHeight = isQR ? cg.height * scale : max(cg.height, w / 3)
        let h = barHeight + margin * 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: margin, y: margin, width: cg.width * scale, height: barHeight))
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out)
    }
}

/// The code on a white plate, scaled to fit by whole numbers. Barcodes show their text
/// under the bars.
struct CodePlate: View {
    var format: String
    var content: String
    /// Show the text under a barcode.
    var caption = true
    var cornerRadius: CGFloat = 12
    var padding: CGFloat = 8

    var body: some View {
        let isBar = format == "code128" || format == "ean13"
        let image = CodeImage.cgImage(format: format, content: content)
        VStack(spacing: 2) {
            if let image {
                CodeBitmap(image: image, isBar: isBar)
                if isBar && caption {
                    Text(verbatim: captionText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            } else {
                Image(systemName: isBar ? "barcode" : "qrcode")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.black.opacity(0.2))
                    .padding(12)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.white))
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isBar ? Text("條碼") : Text(verbatim: "QR Code"))
    }

    private var captionText: String {
        if format == "ean13", let d = CodeContent.ean13(content) { return d.map(String.init).joined() }
        return content
    }
}

/// A one-pixel-per-module image drawn at a whole-number scale, centred.
struct CodeBitmap: View {
    var image: CGImage
    var isBar: Bool

    var body: some View {
        GeometryReader { geo in
            let iw = CGFloat(image.width), ih = CGFloat(image.height)
            let fitW = geo.size.width / max(iw, 1)
            let fitH = geo.size.height / max(ih, 1)
            let fit = isBar ? fitW : min(fitW, fitH)
            let scale = fit >= 1 ? fit.rounded(.down) : fit
            let w = iw * scale
            let h = isBar ? geo.size.height : ih * scale
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: w, height: h)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}
