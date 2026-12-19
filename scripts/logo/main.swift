// GlassTube logo generator — entry point (CoreGraphics / ImageIO / CoreText only).
//   glasstube-logo extract <source.jpg> <outRoot>   → <outRoot>/master/ (matted glass mark + ring shape)
//   glasstube-logo render <outRoot>                  → <outRoot>/out/ (every shipping size + review sheets)
//   glasstube-logo zoom <in.png> <x> <y> <w> <h> <factor> <out.png>   (review helper)

import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: glasstube-logo extract|render|zoom …")
    exit(2)
}

func loadMaster(_ root: String) -> (glass: Img, shape: Plane) {
    let g = Img.load("\(root)/master/mark-glass.png")
    let s = Img.load("\(root)/master/mark-shape.png")
    return (g, Plane(s.w, s.h, values: s.alphaPlane()))
}

switch args[1] {
case "extract":
    let mark = extractMark(source: args[2], debugDir: nil)
    mark.glass.save16("\(args[3])/master/mark-glass.png")
    let s = Img(mark.shape.w, mark.shape.h)
    for i in 0..<(s.w * s.h) { for c in 0..<4 { s.p[i * 4 + c] = mark.shape.v[i] } }
    s.save16("\(args[3])/master/mark-shape.png")
case "render":
    let (g, s) = loadMaster(args[2])
    renderShippingSizes(glass: g, shape: s, dir: "\(args[2])/out")
case "zoom":
    let a = args.dropFirst(3).prefix(5).map { Int($0)! }
    Img.load(args[2]).crop(x: a[0], y: a[1], w: a[2], h: a[3]).resized(a[2] * a[4], a[3] * a[4])
        .save(args[8], opaque: true)
default:
    print("unknown command \(args[1])")
    exit(2)
}
