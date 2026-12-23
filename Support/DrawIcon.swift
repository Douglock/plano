import AppKit

let side = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

let plate = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 187, yRadius: 187)
NSGradient(starting: NSColor(srgbRed: 0.85, green: 0.79, blue: 1, alpha: 1),
           ending: NSColor(srgbRed: 0.60, green: 0.49, blue: 0.90, alpha: 1))?.draw(in: plate, angle: 292)

let left = NSBezierPath(roundedRect: CGRect(x: 245, y: 304, width: 326, height: 416), xRadius: 49, yRadius: 49)
NSColor(srgbRed: 0.15, green: 0.12, blue: 0.24, alpha: 1).setFill()
left.fill()
let top = NSBezierPath(roundedRect: CGRect(x: 605, y: 528, width: 174, height: 192), xRadius: 39, yRadius: 39)
let bottom = NSBezierPath(roundedRect: CGRect(x: 605, y: 304, width: 174, height: 192), xRadius: 39, yRadius: 39)
NSColor(srgbRed: 0.30, green: 0.23, blue: 0.48, alpha: 1).setFill()
top.fill()
bottom.fill()
NSGraphicsContext.restoreGraphicsState()

let png = bitmap.representation(using: .png, properties: [:])!

func appendChunk(_ type: String, payload: Data, to data: inout Data) {
    data.append(contentsOf: type.utf8)
    // ICNS stores the total length of each chunk, including its eight-byte header.
    var length = UInt32(payload.count + 8).bigEndian
    withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
    data.append(payload)
}

var representation = Data()
appendChunk("ic10", payload: png, to: &representation)
var icon = Data()
appendChunk("icns", payload: representation, to: &icon)
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
