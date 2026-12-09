// Draws PhoneDS/Assets.xcassets/AppIcon.appiconset/AppIcon.png (1024x1024).
//   swift Tools/make_icon.swift
import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let yellow = NSColor(srgbRed: 0.98, green: 0.78, blue: 0.10, alpha: 1)
NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()
let cfg = NSImage.SymbolConfiguration(pointSize: 520, weight: .regular)
    .applying(NSImage.SymbolConfiguration(paletteColors: [yellow]))
if let sym = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let s = sym.size
    sym.draw(in: NSRect(x: (Double(size) - s.width) / 2, y: 400, width: s.width, height: s.height))
}
let text = NSAttributedString(string: "DS", attributes: [
    .font: NSFont.systemFont(ofSize: 230, weight: .black), .foregroundColor: NSColor.white, .kern: 12,
])
let ts = text.size()
text.draw(at: NSPoint(x: (Double(size) - ts.width) / 2, y: 120))
NSGraphicsContext.restoreGraphicsState()
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
              : "PhoneDS/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
// App Store Connect rejects an app icon with an alpha channel, even a fully opaque one: copy it to RGB.
let drawn = rep.cgImage!
let flat = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                     space: drawn.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
flat.draw(drawn, in: CGRect(x: 0, y: 0, width: size, height: size))
try! NSBitmapImageRep(cgImage: flat.makeImage()!).representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path)")
