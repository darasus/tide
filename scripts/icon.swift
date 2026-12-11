// Tide's macOS icon. Run ./scripts/icon.sh to build all the Dock and Finder sizes.
import AppKit
import CoreGraphics

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
typealias P = CGPoint
func p(_ x: CGFloat, _ y: CGFloat) -> P { P(x: x, y: y) }
func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func layer(_ path: CGPath? = nil, draw: () -> Void) {
  ctx.saveGState()
  if let path { ctx.addPath(path); ctx.clip() }
  draw()
  ctx.restoreGState()
}

func linear(_ from: P, _ to: P, _ colors: [CGColor]) {
  let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
  ctx.drawLinearGradient(gradient, start: from, end: to,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func glow(_ center: P, _ width: CGFloat, _ height: CGFloat, _ color: CGColor) {
  layer {
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: width, y: height)
    let gradient = CGGradient(colorsSpace: space,
      colors: [color, color.copy(alpha: 0)!] as CFArray, locations: nil)!
    ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                           endCenter: .zero, endRadius: 1, options: [])
  }
}

func stroke(_ path: CGPath, _ width: CGFloat) -> CGPath {
  path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
}

func paint(_ path: CGPath, _ color: CGColor, blur: CGFloat = 0, dy: CGFloat = 0,
           shadow: CGColor = rgb(0)) {
  layer {
    if blur > 0 { ctx.setShadow(offset: CGSize(width: 0, height: dy), blur: blur, color: shadow) }
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
  }
}

// Continuous corners, with a slow transition from each straight edge to the arc.
// The face fits the 824 × 824 macOS grid. Coordinates run from top to bottom.
let face = CGMutablePath()
for i in 0..<4 {
  let t = CGAffineTransform(translationX: 512, y: 512)
    .rotated(by: .pi / 2 * CGFloat(i)).translatedBy(x: -512, y: -512)
  if i == 0 { face.move(to: p(512, 100)) }
  face.addCurve(to: p(809, 119), control1: p(706, 100), control2: p(758, 99), transform: t)
  face.addCurve(to: p(905, 215), control1: p(854, 136), control2: p(888, 170), transform: t)
  face.addCurve(to: p(924, 512), control1: p(925, 266), control2: p(924, 318), transform: t)
}
face.closeSubpath()
ctx.translateBy(x: 0, y: 1024)
ctx.scaleBy(x: 1, y: -1)
// Quartz shadow offsets remain in device coordinates after the flip.
paint(face, rgb(0x062aad), blur: 42, dy: -19, shadow: rgb(0x001343, 0.38))
paint(face, rgb(0x062aad), blur: 9, dy: -5, shadow: rgb(0x001843, 0.24))

func wave(_ start: P, _ a: P, _ b: P, _ end: P, _ colors: [CGColor], _ light: P) {
  let edge = CGMutablePath()
  edge.move(to: start)
  edge.addCurve(to: end, control1: a, control2: b)
  let water = edge.mutableCopy()!
  water.addLine(to: p(950, 950))
  water.addLine(to: p(74, 950))
  water.closeSubpath()
  paint(water, colors[0], blur: 38, dy: 13, shadow: rgb(0x003788, 0.28))
  layer(water) {
    linear(p(512, min(start.y, end.y) - 25), p(512, max(start.y, end.y) + 235), colors)
    glow(light, 380, 240, rgb(0x1afaff, 0.66))
    paint(stroke(edge, 12), rgb(0x74f4ff, 0.4), blur: 27, dy: -6, shadow: rgb(0x6ffaff, 0.95))
  }
  layer(stroke(edge, 6)) {
    linear(p(100, 0), p(924, 0), [rgb(0xd0ffff, 0.6), rgb(0xffffff, 0.95),
          rgb(0x95edff, 0.48), rgb(0xb7ffff, 0.98), rgb(0xffffff, 0.63)])
  }
}

layer(face) {
  linear(p(472, 100), p(600, 690), [rgb(0x5ad9ff), rgb(0x1eaaff), rgb(0x056bea), rgb(0x014fd9)])
  glow(p(277, 130), 550, 525, rgb(0xe4ffff, 0.83))
  glow(p(903, 363), 360, 390, rgb(0x006aff, 0.57))

  wave(p(74, 438), p(345, 193), p(553, 612), p(950, 295),
       [rgb(0x54f7ff), rgb(0x00bdea), rgb(0x0168ee)], p(265, 366))
  wave(p(74, 510), p(445, 820), p(631, 290), p(950, 553),
       [rgb(0x1dcaff), rgb(0x006fff), rgb(0x1341f7), rgb(0x0b20b5)], p(867, 435))
  wave(p(74, 663), p(393, 453), p(540, 891), p(950, 565),
       [rgb(0x208aff), rgb(0x063ff7), rgb(0x0717c1), rgb(0x020b73)], p(191, 575))
  glow(p(838, 899), 449, 255, rgb(0x2d72ff, 0.76))
  glow(p(196, 887), 326, 239, rgb(0x4933ff, 0.64))

  // Refraction along the perimeter, with a separate fine catchlight on the bevel.
  paint(stroke(face, 12), rgb(0x98eeff, 0.48), blur: 44, shadow: rgb(0xbaefff, 0.96))
  layer(stroke(face, 52)) {
    linear(p(512, 98), p(512, 931), [rgb(0xffffff, 0.22), rgb(0x0080ff, 0.04),
        rgb(0x0642b2, 0.08), rgb(0x0faaff, 0.27)])
  }
  layer(stroke(face, 12)) {
    linear(p(279, 116), p(705, 922), [rgb(0xffffff, 0.96), rgb(0x9befff, 0.24),
        rgb(0x54adff, 0.2), rgb(0xb4ffff, 0.88)])
  }
  glow(p(255, 108), 205, 48, rgb(0xffffff, 0.85))
  glow(p(746, 918), 187, 39, rgb(0x5cffff, 0.69))

  // One continuous outline keeps the stem and chevron seamless at Retina sizes.
  let stem = CGMutablePath()
  stem.move(to: p(512, 316))
  stem.addLine(to: p(512, 686))
  let arrow = CGMutablePath()
  arrow.move(to: p(345, 519))
  arrow.addLine(to: p(512, 686))
  arrow.addLine(to: p(679, 519))
  let glyph = stroke(arrow, 84).union(stroke(stem, 84))
  paint(glyph, rgb(0x8bcfff), blur: 42, dy: -24, shadow: rgb(0x001460, 0.55))
  paint(glyph, rgb(0x8bcfff), blur: 9, dy: -7, shadow: rgb(0x032593, 0.42))
  layer {
    ctx.translateBy(x: 0, y: -8)
    layer(glyph) {
      linear(p(512, 253), p(512, 719), [rgb(0xffffff), rgb(0xf9ffff),
             rgb(0xe1f8ff), rgb(0xfeffff)])
      paint(stroke(glyph, 6), rgb(0xffffff, 0.93), blur: 12, shadow: rgb(0xffffff, 0.86))
    }
  }
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "icon.png")
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: out)
