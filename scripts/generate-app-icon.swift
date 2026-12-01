import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2,
      !CommandLine.arguments[1].isEmpty else {
    fatalError("Usage: swift generate-app-icon.swift /absolute/path/to/AppIcon.png")
}
let destination = URL(fileURLWithPath: CommandLine.arguments[1])

let side = 1024
// Keep the visible mark in the Dock close to the apparent size of Apple's
// system icons. macOS draws our custom icon edge-to-edge, while many system
// icons include their own transparent optical margins.
let artworkScale: CGFloat = 0.80
let artworkInset = CGFloat(side) * (1 - artworkScale) / 2
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: side,
    height: side,
    bitsPerComponent: 8,
    bytesPerRow: side * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Could not create icon bitmap context.") }

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

let bounds = CGRect(x: 0, y: 0, width: side, height: side)
context.saveGState()
context.translateBy(x: artworkInset, y: artworkInset)
context.scaleBy(x: artworkScale, y: artworkScale)
let iconShape = CGPath(roundedRect: bounds, cornerWidth: 224, cornerHeight: 224, transform: nil)
context.addPath(iconShape)
context.clip()
let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0.20, 0.43, 0.98), color(0.42, 0.25, 0.86)] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 1024), end: CGPoint(x: 924, y: 0), options: [])

// Match the app's viewfinder mark: four clean focus brackets on the brand gradient.
let focus = CGRect(x: 230, y: 230, width: 564, height: 564)
let cornerLength: CGFloat = 164
let corners = CGMutablePath()
corners.move(to: CGPoint(x: focus.minX, y: focus.minY + cornerLength))
corners.addLine(to: CGPoint(x: focus.minX, y: focus.minY))
corners.addLine(to: CGPoint(x: focus.minX + cornerLength, y: focus.minY))
corners.move(to: CGPoint(x: focus.maxX - cornerLength, y: focus.minY))
corners.addLine(to: CGPoint(x: focus.maxX, y: focus.minY))
corners.addLine(to: CGPoint(x: focus.maxX, y: focus.minY + cornerLength))
corners.move(to: CGPoint(x: focus.minX, y: focus.maxY - cornerLength))
corners.addLine(to: CGPoint(x: focus.minX, y: focus.maxY))
corners.addLine(to: CGPoint(x: focus.minX + cornerLength, y: focus.maxY))
corners.move(to: CGPoint(x: focus.maxX - cornerLength, y: focus.maxY))
corners.addLine(to: CGPoint(x: focus.maxX, y: focus.maxY))
corners.addLine(to: CGPoint(x: focus.maxX, y: focus.maxY - cornerLength))
context.addPath(corners)
context.setStrokeColor(color(1, 1, 1, 0.98))
context.setLineWidth(32)
context.setLineCap(.round)
context.setLineJoin(.round)
context.strokePath()
context.restoreGState()

guard let image = context.makeImage() else { fatalError("Could not render icon image.") }
let bitmap = NSBitmapImageRep(cgImage: image)
guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Could not encode icon PNG.") }
try png.write(to: destination, options: .atomic)
