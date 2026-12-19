// GlassTube logo generator — core raster toolkit (CoreGraphics / ImageIO only).
// Images are premultiplied RGBA Float32, sRGB-encoded values, origin top-left.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let floatInfo =
    CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
    | CGBitmapInfo.byteOrder32Little.rawValue

struct RGB {
    var r: Float, g: Float, b: Float
    init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) {
        r = Float((hex >> 16) & 0xFF) / 255
        g = Float((hex >> 8) & 0xFF) / 255
        b = Float(hex & 0xFF) / 255
    }
    static func * (a: RGB, s: Float) -> RGB { RGB(a.r * s, a.g * s, a.b * s) }
    static func + (a: RGB, b: RGB) -> RGB { RGB(a.r + b.r, a.g + b.g, a.b + b.b) }
    func mix(_ o: RGB, _ t: Float) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
}

@inline(__always) func clamp01(_ v: Float) -> Float { min(max(v, 0), 1) }
@inline(__always) func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t)
}

/// Deterministic PRNG (SplitMix64).
struct RNG {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func float() -> Float { Float(next() >> 40) / Float(1 << 24) }
}

final class Img {
    let w: Int, h: Int
    var p: [Float]
    init(_ w: Int, _ h: Int) { self.w = w; self.h = h; p = [Float](repeating: 0, count: w * h * 4) }
    init(_ w: Int, _ h: Int, color: RGB) {
        self.w = w; self.h = h
        p = [Float](repeating: 1, count: w * h * 4)
        for i in 0..<(w * h) { p[i * 4] = color.r; p[i * 4 + 1] = color.g; p[i * 4 + 2] = color.b }
    }
    func copy() -> Img { let c = Img(w, h); c.p = p; return c }

    /// CoreGraphics context over this buffer. CG's origin is bottom-left; use `top(_:)` helpers.
    func draw(_ body: (CGContext) -> Void) {
        let (w, h) = (self.w, self.h)
        p.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 32,
                bytesPerRow: w * 16, space: sRGB, bitmapInfo: floatInfo)!
            ctx.interpolationQuality = .high
            ctx.setShouldAntialias(true)
            body(ctx)
        }
    }
    func cgImage() -> CGImage {
        let data = p.withUnsafeBytes { Data($0) }
        return CGImage(
            width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: w * 16,
            space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: floatInfo),
            provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)!
    }
    /// Draws `src` with its top-left at (x, y) scaled to (dw, dh), top-left coordinates.
    func place(_ src: Img, x: Double, y: Double, w dw: Double, h dh: Double, alpha: Double = 1) {
        let cg = src.cgImage()
        let H = Double(h)
        draw { ctx in
            ctx.setAlpha(alpha)
            ctx.draw(cg, in: CGRect(x: x, y: H - y - dh, width: dw, height: dh))
        }
    }
    func resized(_ nw: Int, _ nh: Int) -> Img {
        let o = Img(nw, nh); o.place(self, x: 0, y: 0, w: Double(nw), h: Double(nh)); return o
    }
    func crop(x: Int, y: Int, w cw: Int, h ch: Int) -> Img {
        let o = Img(cw, ch)
        for yy in 0..<ch {
            let sy = yy + y
            guard sy >= 0 && sy < h else { continue }
            for xx in 0..<cw {
                let sx = xx + x
                guard sx >= 0 && sx < w else { continue }
                for c in 0..<4 { o.p[(yy * cw + xx) * 4 + c] = p[(sy * w + sx) * 4 + c] }
            }
        }
        return o
    }

    // MARK: compositing (premultiplied)
    func over(_ top: Img, opacity: Float = 1) {
        if top.w != w || top.h != h { fatalError("size mismatch") }
        for i in 0..<(w * h) {
            let a = top.p[i * 4 + 3] * opacity
            let k = 1 - a
            for c in 0..<4 { p[i * 4 + c] = top.p[i * 4 + c] * opacity + p[i * 4 + c] * k }
        }
    }
    /// Additive light (rgb only), alpha unchanged.
    func add(_ light: Img, gain: Float = 1) {
        for i in 0..<(w * h) { for c in 0..<3 { p[i * 4 + c] += light.p[i * 4 + c] * gain } }
    }
    func screen(_ light: Img, gain: Float = 1) {
        for i in 0..<(w * h) {
            for c in 0..<3 {
                let l = clamp01(light.p[i * 4 + c] * gain)
                p[i * 4 + c] = p[i * 4 + c] + l - p[i * 4 + c] * l
            }
        }
    }
    func clampAll() { for i in 0..<p.count { p[i] = clamp01(p[i]) } }
    func alphaPlane() -> [Float] { (0..<(w * h)).map { p[$0 * 4 + 3] } }

    // MARK: IO
    static func load(_ path: String) -> Img {
        let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
        let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let o = Img(cg.width, cg.height)
        o.draw { $0.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height)) }
        return o
    }
    /// 8-bit sRGB PNG with triangular dither. `opaque` drops the alpha channel entirely.
    func save(_ path: String, opaque: Bool = false, seed: UInt64 = 7) {
        var rng = RNG(s: seed)
        let ch = opaque ? 3 : 4
        var bytes = [UInt8](repeating: 0, count: w * h * ch)
        for i in 0..<(w * h) {
            let a = clamp01(p[i * 4 + 3])
            for c in 0..<3 {
                var v = p[i * 4 + c]
                if !opaque { v = a > 1e-5 ? v / a : 0 }
                let d = rng.float() + rng.float() - 1  // triangular dither, +-1 LSB
                bytes[i * ch + c] = UInt8(min(255, max(0, clamp01(v) * 255 + 0.5 + d)))
            }
            if !opaque { bytes[i * 4 + 3] = UInt8(a * 255 + 0.5) }
        }
        let info: CGBitmapInfo = opaque ? CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
            : CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        let cg = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8 * ch, bytesPerRow: w * ch,
            space: sRGB, bitmapInfo: info, provider: CGDataProvider(data: Data(bytes) as CFData)!,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        writePNG(cg, path)
    }
    /// 16-bit straight-alpha RGBA PNG (lossless master).
    func save16(_ path: String) {
        var words = [UInt16](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let a = clamp01(p[i * 4 + 3])
            for c in 0..<3 {
                let v = a > 1e-6 ? p[i * 4 + c] / a : 0
                words[i * 4 + c] = UInt16(clamp01(v) * 65535 + 0.5)
            }
            words[i * 4 + 3] = UInt16(a * 65535 + 0.5)
        }
        let info = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        let data = words.withUnsafeBytes { Data($0) }
        let cg = CGImage(
            width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8,
            space: sRGB, bitmapInfo: info, provider: CGDataProvider(data: data as CFData)!,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        writePNG(cg, path)
    }
}

func writePNG(_ cg: CGImage, _ path: String) {
    try? FileManager.default.createDirectory(
        at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    if !CGImageDestinationFinalize(dest) { fatalError("PNG write failed: \(path)") }
}

// MARK: - Planes (single-channel float fields)

struct Plane {
    let w: Int, h: Int
    var v: [Float]
    init(_ w: Int, _ h: Int, _ fill: Float = 0) { self.w = w; self.h = h; v = .init(repeating: fill, count: w * h) }
    init(_ w: Int, _ h: Int, values: [Float]) { self.w = w; self.h = h; v = values }
    subscript(x: Int, y: Int) -> Float {
        get { v[y * w + x] }
        set { v[y * w + x] = newValue }
    }
    /// Bilinear sample with edge clamp.
    func sample(_ x: Float, _ y: Float) -> Float {
        let xf = min(max(x, 0), Float(w - 1)), yf = min(max(y, 0), Float(h - 1))
        let x0 = Int(xf), y0 = Int(yf)
        let x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
        let fx = xf - Float(x0), fy = yf - Float(y0)
        let a = v[y0 * w + x0] * (1 - fx) + v[y0 * w + x1] * fx
        let b = v[y1 * w + x0] * (1 - fx) + v[y1 * w + x1] * fx
        return a * (1 - fy) + b * fy
    }
    func map(_ f: (Float) -> Float) -> Plane { Plane(w, h, values: v.map(f)) }
}

/// Approximate Gaussian blur: three box passes, edge clamped, `ch` interleaved channels.
func boxBlur(_ data: inout [Float], w: Int, h: Int, ch: Int, sigma: Double) {
    guard sigma > 0.3 else { return }
    let wIdeal = (12 * sigma * sigma / 3 + 1).squareRoot()
    let r = max(1, Int((wIdeal - 1) / 2 + 0.5))
    var tmp = [Float](repeating: 0, count: data.count)
    let norm = 1 / Float(2 * r + 1)
    for _ in 0..<3 {
        // horizontal: data -> tmp
        data.withUnsafeBufferPointer { src in
            tmp.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    let row = y * w
                    for c in 0..<ch {
                        var acc: Float = 0
                        for k in -r...r { acc += src[(row + min(max(k, 0), w - 1)) * ch + c] }
                        for x in 0..<w {
                            dst[(row + x) * ch + c] = acc * norm
                            let add = min(x + r + 1, w - 1), sub = max(x - r, 0)
                            acc += src[(row + add) * ch + c] - src[(row + sub) * ch + c]
                        }
                    }
                }
            }
        }
        // vertical: tmp -> data
        tmp.withUnsafeBufferPointer { src in
            data.withUnsafeMutableBufferPointer { dst in
                for x in 0..<w {
                    for c in 0..<ch {
                        var acc: Float = 0
                        for k in -r...r { acc += src[(min(max(k, 0), h - 1) * w + x) * ch + c] }
                        for y in 0..<h {
                            dst[(y * w + x) * ch + c] = acc * norm
                            let add = min(y + r + 1, h - 1), sub = max(y - r, 0)
                            acc += src[(add * w + x) * ch + c] - src[(sub * w + x) * ch + c]
                        }
                    }
                }
            }
        }
    }
}

extension Plane {
    func blurred(_ sigma: Double) -> Plane { var c = self; boxBlur(&c.v, w: w, h: h, ch: 1, sigma: sigma); return c }
}
extension Img {
    func blurred(_ sigma: Double) -> Img { let c = copy(); boxBlur(&c.p, w: w, h: h, ch: 4, sigma: sigma); return c }
}

/// Exact squared Euclidean distance transform (Felzenszwalb–Huttenlocher) to the nearest `true` pixel.
func distanceTransform(_ mask: [Bool], w: Int, h: Int) -> [Float] {
    let inf: Float = 1e20
    var f = mask.map { $0 ? Float(0) : inf }
    func dt1(_ g: [Float]) -> [Float] {
        let n = g.count
        var d = [Float](repeating: 0, count: n), vv = [Int](repeating: 0, count: n)
        var z = [Float](repeating: 0, count: n + 1)
        var k = 0
        vv[0] = 0; z[0] = -inf; z[1] = inf
        if n > 1 {
            for q in 1..<n {
                var s: Float
                repeat {
                    let p = vv[k]
                    s = ((g[q] + Float(q * q)) - (g[p] + Float(p * p))) / Float(2 * q - 2 * p)
                    if s <= z[k] { k -= 1 } else { break }
                } while k >= 0
                k += 1; vv[k] = q; z[k] = s; z[k + 1] = inf
            }
        }
        k = 0
        for q in 0..<n {
            while z[k + 1] < Float(q) { k += 1 }
            let p = vv[k]; d[q] = Float((q - p) * (q - p)) + g[p]
        }
        return d
    }
    for x in 0..<w {
        let col = dt1((0..<h).map { f[$0 * w + x] })
        for y in 0..<h { f[y * w + x] = col[y] }
    }
    for y in 0..<h {
        let row = dt1(Array(f[(y * w)..<(y * w + w)]))
        for x in 0..<w { f[y * w + x] = row[x] }
    }
    return f
}

/// Connected components (4-neighbour) of `mask == true`; returns labels (0 = not in mask) and sizes.
func components(_ mask: [Bool], w: Int, h: Int) -> (labels: [Int32], sizes: [Int], touchesBorder: [Bool]) {
    var labels = [Int32](repeating: 0, count: w * h)
    var sizes = [0], border = [false]
    var stack = [Int]()
    for start in 0..<(w * h) where mask[start] && labels[start] == 0 {
        let id = Int32(sizes.count)
        var size = 0, touches = false
        labels[start] = id; stack.append(start)
        while let i = stack.popLast() {
            size += 1
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touches = true }
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let j = ny * w + nx
                if mask[j] && labels[j] == 0 { labels[j] = id; stack.append(j) }
            }
        }
        sizes.append(size); border.append(touches)
    }
    return (labels, sizes, border)
}

// MARK: - Drawing helpers (top-left coordinates)

extension Img {
    /// Fills a continuous-corner (squircle-ish) rounded rect path with an image, used for icon masks.
    func placeRounded(_ src: Img, x: Double, y: Double, size: Double, radiusFraction: Double = 0.2237) {
        let cg = src.cgImage()
        let H = Double(h)
        draw { ctx in
            let rect = CGRect(x: x, y: H - y - size, width: size, height: size)
            ctx.addPath(continuousRoundedRect(rect, radius: size * radiusFraction))
            ctx.clip()
            ctx.draw(cg, in: rect)
        }
    }
}

/// iOS-like icon outline: superellipse |x|^n + |y|^n = 1 (n = 5) inscribed in `r`.
func continuousRoundedRect(_ r: CGRect, radius _: Double) -> CGPath {
    let path = CGMutablePath()
    let n = 5.0, steps = 720
    for i in 0..<steps {
        let t = Double(i) / Double(steps) * 2 * Double.pi
        let c = cos(t), s = sin(t)
        let x = (c < 0 ? -1.0 : 1.0) * pow(abs(c), 2 / n)
        let y = (s < 0 ? -1.0 : 1.0) * pow(abs(s), 2 / n)
        let pt = CGPoint(x: r.midX + x * r.width / 2, y: r.midY + y * r.height / 2)
        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
    }
    path.closeSubpath()
    return path
}
