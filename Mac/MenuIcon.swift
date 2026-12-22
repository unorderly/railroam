import AppKit
import RailroamCore
import RailroamUI

/// Which link is in use and how good it is.
@MainActor
enum MenuIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(_ kind: LinkKind?, bars: Int, isDown: Bool) -> NSImage {
        let key = "\(kind?.rawValue ?? "") \(bars) \(isDown)"
        if let image = cache[key] { return image }
        func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSImage {
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) ?? NSImage()
        }
        let link = symbol(kind?.symbol ?? "tram.fill", 14, .medium), cross = symbol("xmark", 8, .heavy)
        let gap = 4.0, width = 2.5, step = 4.0
        let result = NSImage(size: NSSize(width: link.size.width + gap + step * 3 + width, height: 18), flipped: false) { frame in
            link.draw(at: NSPoint(x: 0, y: (frame.height - link.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
            let left = link.size.width + gap
            if isDown {
                cross.draw(at: NSPoint(x: left + 1, y: (frame.height - cross.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            for i in 0..<4 {
                NSColor.black.withAlphaComponent(i < bars ? 1 : 0.3).setFill()
                NSBezierPath(roundedRect: NSRect(x: left + step * Double(i), y: 3.5, width: width, height: 4 + 2.4 * Double(i)), xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        result.isTemplate = true
        cache[key] = result
        return result
    }
}

func short(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return s < 60 ? "\(s / 5 * 5) s" : "\(s / 60):" + String(format: "%02d", s % 60 / 5 * 5)
}
