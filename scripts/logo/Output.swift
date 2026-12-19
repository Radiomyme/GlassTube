// GlassTube logo generator — deliverables: app icons, tvOS layers, Top Shelf, review sheets.

import AppKit
import CoreGraphics
import CoreText
import Foundation

/// Fraction of the master crop occupied by the visible mark (the crop has a small margin).
struct Extents { let minX, maxX, minY, maxY: Double }
func markExtents(_ shape: Plane) -> Extents {
    var a = Extents(minX: 1, maxX: 0, minY: 1, maxY: 0)
    for y in 0..<shape.h {
        for x in 0..<shape.w where shape[x, y] > 0.5 {
            a = Extents(
                minX: min(a.minX, Double(x) / Double(shape.w)), maxX: max(a.maxX, Double(x + 1) / Double(shape.w)),
                minY: min(a.minY, Double(y) / Double(shape.h)), maxY: max(a.maxY, Double(y + 1) / Double(shape.h)))
        }
    }
    return a
}

/// Square icon: the visible mark is 68 % of the canvas height, optically centred.
func iconStage(_ size: Int, ext: Extents) -> Stage {
    let S = 0.68 * Double(size) / (ext.maxY - ext.minY)
    return Stage(w: size, h: size, S: S, cx: Double(size) / 2, cy: Double(size) / 2)
}
/// tvOS icon: the visible mark is 60 % of the height, so Front stays well inside the safe zone.
func tvStage(_ w: Int, _ h: Int, ext: Extents) -> Stage {
    let S = 0.60 * Double(h) / (ext.maxY - ext.minY)
    return Stage(w: w, h: h, S: S, cx: Double(w) / 2, cy: Double(h) / 2)
}

func renderIconLayers(_ g: Img, _ s: Plane, size: Int, ext: Extents) -> Layers {
    let st = iconStage(size, ext: ext)
    return renderObsidian(st, place(g, s, on: st))
}

func renderTV(_ g: Img, _ s: Plane, w: Int, h: Int, ext: Extents) -> Layers {
    let st = tvStage(w, h, ext: ext)
    return renderObsidian(st, place(g, s, on: st))
}

func downsampled(_ l: Layers, _ w: Int, _ h: Int) -> Layers {
    Layers(back: l.back.resized(w, h), middle: l.middle.resized(w, h), front: l.front.resized(w, h))
}

// MARK: - Wordmark

func wordmarkFont(_ size: Double) -> CTFont { NSFont.systemFont(ofSize: size, weight: .semibold) as CTFont }
func wordmarkLine(_ size: Double) -> CTLine {
    let attr = NSAttributedString(string: "GlassTube", attributes: [.font: wordmarkFont(size), .kern: -0.012 * size])
    return CTLineCreateWithAttributedString(attr)
}
/// Ink bounds of the wordmark (no side bearings), relative to the text origin.
func wordmarkInk(_ size: Double) -> CGRect { CTLineGetImageBounds(wordmarkLine(size), nil) }

/// Draws "GlassTube" with its ink starting at x and its cap height centred on cy (top-left coordinates).
func drawWordmark(on img: Img, x: Double, cy: Double, size: Double, top: RGB, bottom: RGB, glow: RGB) {
    let line = wordmarkLine(size)
    let cap = Double(CTFontGetCapHeight(wordmarkFont(size)))
    let baselineTop = cy + cap / 2
    let origin = CGPoint(x: x - Double(wordmarkInk(size).minX), y: Double(img.h) - baselineTop)
    let layer = Img(img.w, img.h)
    layer.draw { ctx in
        ctx.textPosition = origin
        ctx.setFillColor(CGColor(srgbRed: CGFloat(glow.r), green: CGFloat(glow.g), blue: CGFloat(glow.b), alpha: 1))
        CTLineDraw(line, ctx)
    }
    let b = layer.blurred(size * 0.18)
    for i in 0..<(b.w * b.h) { for c in 0..<4 { b.p[i * 4 + c] *= 0.38 } }
    img.over(b)
    img.draw { ctx in
        ctx.saveGState()
        ctx.textPosition = origin
        ctx.setTextDrawingMode(.clip)
        CTLineDraw(line, ctx)
        let colors = [
            CGColor(srgbRed: CGFloat(top.r), green: CGFloat(top.g), blue: CGFloat(top.b), alpha: 1),
            CGColor(srgbRed: CGFloat(bottom.r), green: CGFloat(bottom.g), blue: CGFloat(bottom.b), alpha: 1),
        ] as CFArray
        let grad = CGGradient(colorsSpace: sRGB, colors: colors, locations: [0, 1])!
        let yTop = Double(img.h) - (baselineTop - cap * 1.05), yBottom = Double(img.h) - baselineTop
        ctx.drawLinearGradient(
            grad, start: CGPoint(x: 0, y: yTop), end: CGPoint(x: 0, y: yBottom),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
}

/// Top Shelf (wide or standard): a tight mark + wordmark lockup, centred on its ink bounds.
func renderTopShelf(_ g: Img, _ s: Plane, w: Int, h: Int, ext: Extents) -> Img {
    let H = Double(h)
    let markH = 0.56 * H
    let S = markH / (ext.maxY - ext.minY)
    let markW = (ext.maxX - ext.minX) * S
    let fontSize = 0.235 * H
    let textW = Double(wordmarkInk(fontSize).width)
    let gap = 0.075 * H
    let groupW = markW + gap + textW
    let left = (Double(w) - groupW) / 2
    let cx = left - ext.minX * S + S / 2  // crop centre, so the visible mark starts at `left`
    let cy = H / 2 - ((ext.minY + ext.maxY) / 2 - 0.5) * S
    let st = Stage(w: w, h: h, S: S, cx: cx, cy: cy)
    let textX = left + markW + gap
    let textCx = Float((textX + textW / 2) / Double(w))
    let glows = [
        Glow(x: textCx, y: 0.5, radius: 0.6, color: indigo, amount: 0.5),
        Glow(x: textCx + 0.12, y: 1.1, radius: 0.5, color: rose, amount: 0.12),
    ]
    let img = flatten(renderObsidian(st, place(g, s, on: st), groundGlows: glows))
    drawWordmark(
        on: img, x: textX, cy: H / 2, size: fontSize, top: RGB(1, 1, 1), bottom: RGB(hex: 0xe6ddff),
        glow: RGB(hex: 0x7a5cff))
    img.clampAll()
    return img
}

// MARK: - Review sheets

func homeScreenMock(icon: Img, name: String) -> Img {
    let panelW = 760, H = 520
    let out = Img(panelW * 2, H)
    let light = Img(panelW, H), dark = Img(panelW, H)
    meshFill(light, [
        (0, 0, RGB(hex: 0xf6ecff)), (1, 0, RGB(hex: 0xd7e6ff)), (0.5, 0.6, RGB(hex: 0xfbe3f1)),
        (0, 1, RGB(hex: 0xdfe9ff)), (1, 1, RGB(hex: 0xf0d9ff)),
    ])
    meshFill(dark, [
        (0, 0, RGB(hex: 0x0a0c1c)), (1, 0, RGB(hex: 0x1b1238)), (0.45, 0.65, RGB(hex: 0x101a33)),
        (0, 1, RGB(hex: 0x160d2a)), (1, 1, RGB(hex: 0x070912)),
    ])
    out.place(light, x: 0, y: 0, w: Double(panelW), h: Double(H))
    out.place(dark, x: Double(panelW), y: 0, w: Double(panelW), h: Double(H))
    let sizes = [180, 120, 60]
    let gap = 64.0
    let total = Double(sizes.reduce(0, +)) + gap * 2
    for (p, isDark) in [(0, false), (1, true)] {
        var x = Double(p * panelW) + (Double(panelW) - total) / 2
        let baseline = 330.0
        for sz in sizes {
            let size = Double(sz)
            let y = baseline - size
            let sh = Img(out.w, out.h)
            sh.draw { ctx in
                let r = CGRect(x: x, y: Double(H) - y - size - size * 0.04, width: size, height: size)
                ctx.addPath(continuousRoundedRect(r, radius: 0))
                ctx.setFillColor(CGColor(gray: 0, alpha: isDark ? 0.55 : 0.22)); ctx.fillPath()
            }
            out.over(sh.blurred(size * 0.06))
            out.placeRounded(icon.resized(sz, sz), x: x, y: y, size: size)
            let fs = size * 0.18
            let attr = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: fs, weight: .regular),
                .foregroundColor: isDark ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.12, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let lw = Double(CTLineGetTypographicBounds(line, nil, nil, nil))
            out.draw { ctx in
                ctx.textPosition = CGPoint(x: x + (size - lw) / 2, y: Double(H) - (baseline + fs * 1.45))
                CTLineDraw(line, ctx)
            }
            x += size + gap
        }
    }
    out.clampAll()
    return out
}

/// Inverse-distance mesh gradient; control points in canvas-relative units.
func meshFill(_ o: Img, _ pts: [(Float, Float, RGB)]) {
    let ax = Float(o.w) / Float(o.h)
    for y in 0..<o.h {
        for x in 0..<o.w {
            let u = Float(x) / Float(o.w) * ax, v = Float(y) / Float(o.h)
            var acc = RGB(0, 0, 0)
            var ws: Float = 0
            for (px, py, c) in pts {
                let dx = u - px * ax, dy = v - py
                let wt = 1 / (pow(dx * dx + dy * dy, 2) + 1e-5)
                acc = acc + c * wt; ws += wt
            }
            let i = (y * o.w + x) * 4
            o.p[i] = acc.r / ws; o.p[i + 1] = acc.g / ws; o.p[i + 2] = acc.b / ws; o.p[i + 3] = 1
        }
    }
}

/// tvOS layers: Middle and Front on a checkerboard, the flat icon, then Front shifted ±12 px
/// (scaled to the canvas) over Middle/Back, the worst case of the focus parallax.
func layerSheet(_ l: Layers) -> Img {
    let (w, h) = (l.back.w, l.back.h)
    let out = Img(w * 3, h * 2, color: RGB(0, 0, 0))
    func checker() -> Img {
        let c = Img(w, h)
        for y in 0..<h {
            for x in 0..<w {
                let v: Float = ((x / 32) + (y / 32)) % 2 == 0 ? 0.78 : 0.62
                let i = (y * w + x) * 4
                c.p[i] = v; c.p[i + 1] = v; c.p[i + 2] = v; c.p[i + 3] = 1
            }
        }
        return c
    }
    let m = checker(); m.over(l.middle)
    let f = checker(); f.over(l.front)
    out.place(m, x: 0, y: 0, w: Double(w), h: Double(h))
    out.place(f, x: Double(w), y: 0, w: Double(w), h: Double(h))
    out.place(flatten(l), x: Double(w * 2), y: 0, w: Double(w), h: Double(h))
    let d = 12.0 * Double(w) / 1280
    for (k, (dx, dy)) in [(-d, -d), (d, d), (d, -d)].enumerated() {
        let t = Img(w, h)
        t.place(l.back, x: 0, y: 0, w: Double(w), h: Double(h))
        t.place(l.middle, x: -dx * 0.3, y: -dy * 0.3, w: Double(w), h: Double(h))
        t.place(l.front, x: dx, y: dy, w: Double(w), h: Double(h))
        t.clampAll()
        out.place(t, x: Double(w * k), y: Double(h), w: Double(w), h: Double(h))
    }
    return out
}

/// Matting QA: the master over white, mid-grey and #5c33a8, plus 4x crops of both contours.
func mattingSheet(_ glass: Img) -> Img {
    let n = 600
    let m = glass.resized(n, n)
    let grounds = [RGB(1, 1, 1), RGB(0.5, 0.5, 0.5), violet]
    let out = Img(n * 3, n * 2, color: RGB(0, 0, 0))
    for (k, c) in grounds.enumerated() {
        let full = Img(glass.w, glass.h, color: c); full.over(glass)
        let small = Img(n, n, color: c); small.over(m)
        out.place(small, x: Double(n * k), y: 0, w: Double(n), h: Double(n))
        // outer and inner contour of the left bar, 4x
        let q = n / 2
        let a = full.crop(x: glass.w * 8 / 100, y: glass.h * 45 / 100, w: q / 4, h: q / 4)
        let b = full.crop(x: glass.w * 26 / 100, y: glass.h * 45 / 100, w: q / 4, h: q / 4)
        out.place(a.resized(q, q), x: Double(n * k), y: Double(n), w: Double(q), h: Double(q))
        out.place(b.resized(q, q), x: Double(n * k + q), y: Double(n), w: Double(q), h: Double(q))
    }
    out.clampAll()
    return out
}

// MARK: - Batch

/// Renders every size the apps ship, plus review sheets, into `dir`.
func renderShippingSizes(glass: Img, shape: Plane, dir: String) {
    let ext = markExtents(shape)
    log(String(format: "mark extents in crop: x %.3f–%.3f, y %.3f–%.3f", ext.minX, ext.maxX, ext.minY, ext.maxY))
    // iOS / iPadOS: 1024 icon (opaque) + dark (transparent ground) + tinted (greyscale) appearances.
    let layers = renderIconLayers(glass, shape, size: 1024, ext: ext)
    let icon = flatten(layers)
    icon.save("\(dir)/ios/AppIcon.png", opaque: true)
    let darkIcon = layers.middle.copy(); darkIcon.over(layers.front); darkIcon.clampAll()
    darkIcon.save("\(dir)/ios/AppIcon-Dark.png")
    let tinted = Img(1024, 1024, color: RGB(0, 0, 0)); tinted.over(darkIcon)
    for i in 0..<(1024 * 1024) {
        let l = min(1, luminance(tinted, i) * 1.25)
        for c in 0..<3 { tinted.p[i * 4 + c] = l }
    }
    tinted.save("\(dir)/ios/AppIcon-Tinted.png", opaque: true)
    // README logo: the icon on its squircle, transparent corners.
    let readme = Img(512, 512); readme.placeRounded(icon.resized(512, 512), x: 0, y: 0, size: 512)
    readme.save("\(dir)/docs/glasstube-logo.png")
    // tvOS layered icons: @1x is the @2x render scaled down (cleaner thin rim light).
    let tv2 = renderTV(glass, shape, w: 800, h: 480, ext: ext)
    let appStore = renderTV(glass, shape, w: 1280, h: 768, ext: ext)
    for (name, l) in [("icon-tv-800x480", tv2), ("icon-tv-400x240", downsampled(tv2, 400, 240)),
        ("icon-tv-appstore-1280x768", appStore)]
    {
        l.back.save("\(dir)/tvos/Back/\(name).png", opaque: true)
        l.middle.save("\(dir)/tvos/Middle/\(name).png")
        l.front.save("\(dir)/tvos/Front/\(name).png")
    }
    for (name, w, h) in [("icon-tv-topshelf", 1920, 720), ("icon-tv-topshelf-wide", 2320, 720)] {
        let big = renderTopShelf(glass, shape, w: w * 2, h: h * 2, ext: ext)
        big.save("\(dir)/tvos/\(name)-\(w * 2)x\(h * 2).png", opaque: true)
        big.resized(w, h).save("\(dir)/tvos/\(name)-\(w)x\(h).png", opaque: true)
    }
    // review
    homeScreenMock(icon: icon, name: "GlassTube").save("\(dir)/review/homescreen-mock.png", opaque: true)
    homeScreenMock(icon: tinted, name: "GlassTube").save("\(dir)/review/homescreen-tinted.png", opaque: true)
    let darkOnBlack = Img(1024, 1024, color: RGB(hex: 0x111114)); darkOnBlack.over(darkIcon)
    homeScreenMock(icon: darkOnBlack, name: "GlassTube").save("\(dir)/review/homescreen-dark.png", opaque: true)
    layerSheet(appStore).save("\(dir)/review/tv-layers.png", opaque: true)
    flatten(appStore).save("\(dir)/review/tv-composite-1280x768.png", opaque: true)
    mattingSheet(glass).save("\(dir)/review/matting.png", opaque: true)
    log("shipping sizes → \(dir)")
}
