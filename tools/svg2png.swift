// Rasterises an SVG to a PNG with AppKit's own SVG support.
//   svg2png IN.svg OUT.png PIXELS            square
//   svg2png IN.svg OUT.png WIDTHxHEIGHT
import AppKit
let args = CommandLine.arguments
let size = args.count == 4 ? args[3].split(separator: "x").compactMap { Int($0) } : []
guard args.count == 4, let img = NSImage(contentsOf: URL(fileURLWithPath: args[1])), size.count == 1 || size.count == 2 else {
    FileHandle.standardError.write("usage: svg2png IN.svg OUT.png PIXELS|WIDTHxHEIGHT\n".data(using: .utf8)!)
    exit(2)
}
let (w, h) = (size[0], size.last!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
