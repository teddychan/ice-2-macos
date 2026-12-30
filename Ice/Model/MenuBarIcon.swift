//
//  MenuBarIcon.swift
//  Ice
//

import AppKit
import Foundation
import ImageIO

/// The image shown for Ice's own item in the menu bar.
enum MenuBarIcon: Codable, Hashable, Sendable {
    case dot
    case emptyDot
    case symbol(String)
    case threeDots
    case emptyThreeDots
    case twoBoxes
    case custom(Data)

    static let presets: [MenuBarIcon] = [
        .dot,
        .emptyDot,
        .symbol("ellipsis"),
        .threeDots,
        .emptyThreeDots,
        .symbol("arrow.left"),
        .symbol("chevron.left"),
        .symbol("eyeglasses"),
        .symbol("star"),
        .symbol("star.fill"),
        .symbol("shippingbox.fill"),
        .twoBoxes,
        .symbol("sparkles"),
    ]

    private enum CodingKeys: String, CodingKey {
        case dot, emptyDot, symbol, threeDots, emptyThreeDots, twoBoxes, custom
    }

    init(from decoder: any Decoder) throws {
        // Current shape: one flat string, so DragonKit's deep merge replaces the value instead of
        // merging two case-keyed dictionaries.
        if let container = try? decoder.singleValueContainer(), let raw = try? container.decode(String.self) {
            if let value = Self.decode(raw) {
                self = value
                return
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown menu bar icon")
        }
        // Shape written by earlier builds: synthesized case-keyed dictionaries.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.dot) {
            self = .dot
        } else if container.contains(.emptyDot) {
            self = .emptyDot
        } else if container.contains(.threeDots) {
            self = .threeDots
        } else if container.contains(.emptyThreeDots) {
            self = .emptyThreeDots
        } else if container.contains(.twoBoxes) {
            self = .twoBoxes
        } else if container.contains(.symbol) {
            struct Payload: Decodable { let _0: String }
            self = .symbol(try container.decode(Payload.self, forKey: .symbol)._0)
        } else if container.contains(.custom) {
            struct Payload: Decodable { let _0: Data }
            self = .custom(try container.decode(Payload.self, forKey: .custom)._0)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown menu bar icon")
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .dot: try container.encode("dot")
        case .emptyDot: try container.encode("emptyDot")
        case .symbol(let name): try container.encode("symbol:\(name)")
        case .threeDots: try container.encode("threeDots")
        case .emptyThreeDots: try container.encode("emptyThreeDots")
        case .twoBoxes: try container.encode("twoBoxes")
        case .custom(let data): try container.encode("custom:\(data.base64EncodedString())")
        }
    }

    private static func decode(_ raw: String) -> MenuBarIcon? {
        switch raw {
        case "dot": .dot
        case "emptyDot": .emptyDot
        case "threeDots": .threeDots
        case "emptyThreeDots": .emptyThreeDots
        case "twoBoxes": .twoBoxes
        default:
            if raw.hasPrefix("symbol:") {
                .symbol(String(raw.dropFirst("symbol:".count)))
            } else if raw.hasPrefix("custom:"),
                      let data = Data(base64Encoded: String(raw.dropFirst("custom:".count))) {
                .custom(data)
            } else {
                nil
            }
        }
    }

    var isTemplate: Bool {
        if case .custom = self {
            return false
        }
        return true
    }

    var isCustom: Bool {
        if case .custom = self {
            return true
        }
        return false
    }

    var titleKey: String {
        switch self {
        case .dot: "app.general.menuBarIcon.dot"
        case .emptyDot: "app.general.menuBarIcon.emptyDot"
        case .symbol("ellipsis"): "app.general.menuBarIcon.ellipsis"
        case .threeDots: "app.general.menuBarIcon.ellipses"
        case .emptyThreeDots: "app.general.menuBarIcon.emptyEllipses"
        case .symbol("arrow.left"): "app.general.menuBarIcon.arrow"
        case .symbol("chevron.left"): "app.general.menuBarIcon.chevron"
        case .twoBoxes: "app.general.menuBarIcon.twoBoxes"
        case .symbol("eyeglasses"): "app.general.menuBarIcon.glasses"
        case .symbol("star"): "app.general.menuBarIcon.emptyStar"
        case .symbol("star.fill"): "app.general.menuBarIcon.star"
        case .symbol("shippingbox.fill"): "app.general.menuBarIcon.box"
        case .symbol("sparkles"): "app.general.menuBarIcon.sparkles"
        case .symbol: "app.general.menuBarIcon.dot"
        case .custom: "app.general.menuBarIcon.custom"
        }
    }

    @MainActor
    func image(displayName: String?) -> NSImage {
        let resolved: NSImage?
        switch self {
        case .dot:
            resolved = Self.dot()
        case .emptyDot:
            resolved = Self.emptyDot()
        case .symbol(let name):
            resolved = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        case .threeDots:
            resolved = Self.threeDots(filled: true)
        case .emptyThreeDots:
            resolved = Self.threeDots(filled: false)
        case .twoBoxes:
            resolved = Self.twoBoxes()
        case .custom(let data):
            resolved = NSImage(data: data)
            resolved?.size = NSSize(width: 18, height: 18)
        }
        // An unknown symbol or corrupt custom image falls back to the dot, so the status item
        // never loses its image and becomes invisible.
        let image = resolved ?? Self.dot()
        image.isTemplate = resolved == nil ? true : isTemplate
        image.accessibilityDescription = displayName
        return image
    }

    // MARK: Drawn icons

    @MainActor
    private static func image(flipped: Bool = false, draw: @escaping (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: flipped) { rect in
            draw(rect)
            return true
        }
    }

    @MainActor
    private static func dot() -> NSImage {
        image { _ in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 4.5, y: 4.5, width: 9, height: 9)).fill()
        }
    }

    @MainActor
    private static func emptyDot() -> NSImage {
        image { _ in
            NSColor.black.setStroke()
            let path = NSBezierPath(ovalIn: NSRect(x: 4.5, y: 4.5, width: 9, height: 9).insetBy(dx: 0.75, dy: 0.75))
            path.lineWidth = 1.5
            path.stroke()
        }
    }

    @MainActor
    private static func threeDots(filled: Bool) -> NSImage {
        image { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            let centers: [CGFloat] = [2.8, 9.0, 15.2]
            let diameter: CGFloat = 4.2
            for x in centers {
                let box = NSRect(x: x - diameter / 2, y: 9 - diameter / 2, width: diameter, height: diameter)
                if filled {
                    NSBezierPath(ovalIn: box).fill()
                } else {
                    let path = NSBezierPath(ovalIn: box.insetBy(dx: 0.625, dy: 0.625))
                    path.lineWidth = 1.25
                    path.stroke()
                }
            }
        }
    }

    @MainActor
    private static func twoBoxes() -> NSImage {
        image(flipped: true) { _ in
            NSColor.black.setStroke()
            let scale: CGFloat = 16.0 / 541.0
            let offsetX: CGFloat = 1.0
            let offsetY: CGFloat = (18.0 - 401.0 * scale) / 2.0
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: offsetX + (x - 251.0) * scale, y: offsetY + (y - 322.0) * scale)
            }
            let k: CGFloat = CGFloat(cos(30.0 * .pi / 180))

            func hexagon(cx: CGFloat, cy: CGFloat, r: CGFloat) -> NSBezierPath {
                let path = NSBezierPath()
                path.move(to: point(cx, cy - r))
                path.line(to: point(cx + k * r, cy - r / 2))
                path.line(to: point(cx + k * r, cy + r / 2))
                path.line(to: point(cx, cy + r))
                path.line(to: point(cx - k * r, cy + r / 2))
                path.line(to: point(cx - k * r, cy - r / 2))
                path.close()
                return path
            }

            func cube(cx: CGFloat, cy: CGFloat, r: CGFloat) -> NSBezierPath {
                let path = hexagon(cx: cx, cy: cy, r: r)
                path.move(to: point(cx - k * r, cy - r / 2))
                path.line(to: point(cx, cy))
                path.line(to: point(cx + k * r, cy - r / 2))
                path.move(to: point(cx, cy))
                path.line(to: point(cx, cy + r))
                path.lineWidth = max(30.0 * scale, 0.9)
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                return path
            }

            let right = hexagon(cx: 638, cy: 545, r: 178)
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(rect: NSRect(x: 0, y: 0, width: 18, height: 18))
            clip.append(right)
            clip.windingRule = .evenOdd
            clip.addClip()
            cube(cx: 405, cy: 500, r: 178).stroke()
            NSGraphicsContext.restoreGraphicsState()
            cube(cx: 638, cy: 545, r: 178).stroke()
        }
    }

    /// Downsamples the image with ImageIO and writes a 36×36 sRGB PNG (18 points at 2×). Safe to
    /// call off the main thread.
    static func custom(from url: URL) -> MenuBarIcon? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(source) != nil else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 72,
        ]
        guard
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            thumbnail.width > 0,
            thumbnail.height > 0
        else {
            return nil
        }
        let side = 36
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        let scale = min(CGFloat(side) / CGFloat(thumbnail.width), CGFloat(side) / CGFloat(thumbnail.height))
        let width = CGFloat(thumbnail.width) * scale
        let height = CGFloat(thumbnail.height) * scale
        context.interpolationQuality = .high
        context.draw(
            thumbnail,
            in: CGRect(
                x: (CGFloat(side) - width) / 2,
                y: (CGFloat(side) - height) / 2,
                width: width,
                height: height
            )
        )
        guard let image = context.makeImage() else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), data.length <= 256 * 1024 else {
            return nil
        }
        return .custom(data as Data)
    }
}
