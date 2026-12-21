// Draws a dev build's Dock icon: its colour and name. Usage: dev-icon.swift out.png '#rrggbb' name
import AppKit
let args = CommandLine.arguments
let hex = Int(args[2].dropFirst(), radix: 16)!
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
func draw(_ text: String, _ points: CGFloat, _ y: CGFloat) {
  var font = NSFont.boldSystemFont(ofSize: points)
  let width = (text as NSString).size(withAttributes: [.font: font]).width
  if width > 720 { font = NSFont.boldSystemFont(ofSize: points * 720 / width) }
  let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
  let box = (text as NSString).size(withAttributes: attributes)
  (text as NSString).draw(at: NSPoint(x: 512 - box.width / 2, y: y - box.height / 2), withAttributes: attributes)
}
draw("DEV", 300, 620)
draw(args[3], 150, 330)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
