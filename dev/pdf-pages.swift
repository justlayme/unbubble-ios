// swift dev/pdf-pages.swift <pdf> <output prefix> <pages>: the first pages as PNGs, 1700 px wide.
import AppKit
import PDFKit
let arguments = CommandLine.arguments
let document = PDFDocument(url: URL(fileURLWithPath: arguments[1]))!
for index in 0..<min(Int(arguments[3])!, document.pageCount) {
    let page = document.page(at: index)!, box = page.bounds(for: .mediaBox), scale = 1700 / box.width
    let context = CGContext(data: nil, width: 1700, height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(.white); context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.scaleBy(x: scale, y: scale)
    page.draw(with: .mediaBox, to: context)
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(arguments[2])-\(index + 1).png"))
}
