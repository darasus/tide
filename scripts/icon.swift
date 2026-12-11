// Draws Tide's app icon: a glassy blue squircle with layered waves rising inside it.
//
//   swift scripts/icon.swift assets/icon.png      (then ./scripts/icon.sh builds the .icns)
//
// Geometry follows Apple's macOS icon grid: an 824 pt rounded square centred in a 1024 canvas,
// leaving room for the drop shadow.
import AppKit
import CoreGraphics

let size = 1024.0
let inset = 100.0
let body = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let radius = 185.0

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(
    srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
    blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
  data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let squircle = CGPath(
  roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

func linear(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
  let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
  ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// Drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: rgb(0x001a40, 0.45))
ctx.addPath(squircle)
ctx.setFillColor(rgb(0x0b3a8f))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// Deep water at the bottom, bright sky-blue at the top (CoreGraphics' y axis points up).
linear([rgb(0x2f7bff), rgb(0x56b8ff), rgb(0x9fe4ff)],
       CGPoint(x: 0, y: inset), CGPoint(x: 0, y: size - inset))

// Waves: sine bands filled to the bottom. The farthest is palest and highest; nearer ones are
// deeper blue, each with a bright crest line like light catching glass.
func wave(baseline: Double, amplitude: Double, length: Double, phase: Double, colors: [CGColor],
          crest: CGColor) {
  let edge = CGMutablePath()
  var x = inset - 10
  edge.move(to: CGPoint(x: x, y: baseline + amplitude * sin(-10 / length * 2 * .pi + phase)))
  while x <= size - inset + 10 {
    x += 4
    edge.addLine(to: CGPoint(x: x, y: baseline + amplitude * sin((x - inset) / length * 2 * .pi + phase)))
  }
  let fill = edge.mutableCopy()!
  fill.addLine(to: CGPoint(x: size - inset + 10, y: inset - 10))
  fill.addLine(to: CGPoint(x: inset - 10, y: inset - 10))
  fill.closeSubpath()

  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: rgb(0x00143d, 0.35))
  ctx.addPath(fill)
  ctx.setFillColor(colors[0])
  ctx.fillPath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(fill)
  ctx.clip()
  linear(colors, CGPoint(x: 0, y: baseline + amplitude), CGPoint(x: 0, y: inset))
  ctx.restoreGState()

  ctx.addPath(edge)
  ctx.setStrokeColor(crest)
  ctx.setLineWidth(7)
  ctx.setLineCap(.round)
  ctx.strokePath()
}

wave(baseline: 585, amplitude: 30, length: 520, phase: 0.6,
     colors: [rgb(0x7fd6ff), rgb(0x3d9bff)], crest: rgb(0xffffff, 0.55))
wave(baseline: 470, amplitude: 40, length: 620, phase: 2.4,
     colors: [rgb(0x2e86ff), rgb(0x1554d6)], crest: rgb(0xbfeaff, 0.7))
wave(baseline: 350, amplitude: 38, length: 560, phase: 4.1,
     colors: [rgb(0x1146c8), rgb(0x061f66)], crest: rgb(0x9fe0ff, 0.85))

// Glass: a soft specular glow in the upper left and a bright rim.
let glow = CGGradient(
  colorsSpace: space, colors: [rgb(0xffffff, 0.38), rgb(0xffffff, 0)] as CFArray,
  locations: nil)!
ctx.drawRadialGradient(
  glow, startCenter: CGPoint(x: 330, y: 790), startRadius: 0,
  endCenter: CGPoint(x: 330, y: 790), endRadius: 430, options: [])
ctx.restoreGState()

ctx.addPath(CGPath(
  roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: radius - 2, cornerHeight: radius - 2,
  transform: nil))
ctx.setStrokeColor(rgb(0xffffff, 0.35))
ctx.setLineWidth(4)
ctx.strokePath()

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "icon.png")
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print(out.path)
