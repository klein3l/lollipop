// Copy and resize the original Azahar artwork for the iOS icon catalog.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else { fatalError("Pass the repository root") }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let original = root.appendingPathComponent("dist/apple/azahar.icns")
guard let source = CGImageSourceCreateWithURL(original as CFURL, nil) else {
    fatalError("Cannot open the original Azahar icon")
}
let images = (0..<CGImageSourceGetCount(source)).compactMap {
    CGImageSourceCreateImageAtIndex(source, $0, nil)
}
guard let image = images.max(by: { $0.width * $0.height < $1.width * $1.height }) else {
    fatalError("The original icon has no image representations")
}
let assets = root.appendingPathComponent("src/ios/Resources/Assets.xcassets/AppIcon.appiconset")
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
for size in [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024] {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // App Store icons must be opaque. Keep the upstream artwork over white.
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let output = assets.appendingPathComponent("Lollipop-\(size).png")
    let destination = CGImageDestinationCreateWithURL(
        output as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write \(output.path)") }
}
try Data(contentsOf: root.appendingPathComponent("dist/azahar.png")).write(
    to: root.appendingPathComponent("src/ios/Resources/azahar.png"), options: .atomic)
print("Restored the original Azahar logo and resized its \(image.width)px icon representation.")
