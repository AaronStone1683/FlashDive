import AppKit

/// Text shares screen coordinates with the ink surface but never takes focus
/// or receives pointer events, including while a caption is being revealed.
@MainActor final class InkText {
    var avoidance: CGRect?
    private var cards = [InkTextPanel]()
    private let showPanel: @MainActor (NSPanel) -> Void
    var isVisible: Bool { !cards.isEmpty }

    init(showPanel: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
        self.showPanel = showPanel
    }

    func label(_ text: String, at point: CGPoint, color: InkColor, ttl: Double) {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(point) })
                ?? screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }) else { return }
        present(text, on: screen, anchor: point, color: color.color, ttl: ttl)
    }

    func caption(_ text: String, screen: NSScreen, avoiding: CGRect?, ttl: Double) {
        avoidance = avoiding
        present(text, on: screen, anchor: nil, color: InkColor.coral.color, ttl: ttl)
    }

    func clear() {
        cards.forEach { $0.dismiss() }
        cards.removeAll()
        avoidance = nil
    }

    /// Select a nearby unobstructed position, including on displays with
    /// negative origins. Captions begin at the bottom and stack upwards.
    static func position(size: CGSize, in safe: CGRect, anchor: CGPoint?, avoiding occupied: [CGRect]) -> CGRect? {
        guard size.width <= safe.width, size.height <= safe.height else { return nil }
        let x = (anchor?.x ?? safe.midX) - size.width / 2
        let y = anchor.map { $0.y + 16 } ?? safe.minY + 12
        let base = CGRect(origin: CGPoint(x: x, y: y), size: size)
        var candidates = [base]
        if let p = anchor {
            candidates += [
                CGRect(x: x, y: p.y - 16 - size.height, width: size.width, height: size.height),
                CGRect(x: p.x + 16, y: p.y - size.height / 2, width: size.width, height: size.height),
                CGRect(x: p.x - 16 - size.width, y: p.y - size.height / 2, width: size.width, height: size.height)
            ]
        }
        // A label at the top of the display must not pull a new subtitle
        // upwards just because it was created before a lower obstacle.
        let blocks = occupied.filter { $0.intersects(safe) }.map { $0.insetBy(dx: -8, dy: -8) }
            .sorted { abs($0.maxY - y) < abs($1.maxY - y) }
        for block in blocks {
            candidates.append(base.offsetBy(dx: 0, dy: ceil(block.maxY) + 1 - base.minY))
            if anchor != nil {
                candidates.append(base.offsetBy(dx: 0, dy: floor(block.minY) - 1 - base.maxY))
                candidates.append(base.offsetBy(dx: ceil(block.maxX) + 1 - base.minX, dy: 0))
                candidates.append(base.offsetBy(dx: floor(block.minX) - 1 - base.maxX, dy: 0))
            }
        }
        let target = anchor.map { CGRect(x: $0.x - 6, y: $0.y - 6, width: 12, height: 12) }
        for var rect in candidates {
            rect.origin.x = max(safe.minX, min(rect.minX.rounded(), safe.maxX - size.width))
            rect.origin.y = max(safe.minY, min(rect.minY.rounded(), safe.maxY - size.height))
            if let target, target.intersects(rect) { continue }
            if !blocks.contains(where: { $0.intersects(rect) }) { return rect }
        }
        return nil
    }

    private func present(_ raw: String, on screen: NSScreen, anchor: CGPoint?, color: NSColor, ttl: Double) {
        let caption = anchor == nil
        let text = raw.prefix(caption ? 240 : 100).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let area = screen.visibleFrame.insetBy(dx: 14, dy: 14)
        guard !text.isEmpty, area.width > 120, area.height > 64 else { return }
        let view = InkTextView(text, caption: caption, color: color, available: area.size)
        let matching = cards.filter { $0.isCaption == caption && $0.frame.intersects(area) }
        if matching.count >= (caption ? 3 : 12), let oldest = matching.first { remove(oldest) }
        var occupied = cards.map(\.frame)
        if let avoidance { occupied.append(avoidance) }
        guard let frame = Self.position(size: view.frame.size, in: area, anchor: anchor, avoiding: occupied) else { return }
        let card = InkTextPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        card.isCaption = caption
        card.backgroundColor = .clear
        card.isOpaque = false
        card.ignoresMouseEvents = true
        card.hidesOnDeactivate = false
        card.isReleasedWhenClosed = false
        card.animationBehavior = .none
        card.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        card.level = .screenSaver
        card.hasShadow = true
        card.contentView = view
        cards.append(card)
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reveal = animated && caption ? min(1.6, Double(text.count) * 0.026) : 0
        let duration = ttl.isFinite && ttl > 0 ? min(30, ttl) : 10
        let run = min(reveal, duration / 2)
        if run > 0 { view.reveal(1) }
        showPanel(card)
        let start = CACurrentMediaTime()
        card.task = Task { [weak self, weak card] in
            do {
                if run > 0 {
                    while CACurrentMediaTime() - start < run {
                        try await Task.sleep(for: .milliseconds(20))
                        let progress = (CACurrentMediaTime() - start) / run
                        view.reveal(1 + Int(progress * Double(text.count)))
                    }
                    view.reveal(text.count)
                }
                let delay = duration - (CACurrentMediaTime() - start)
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                guard let card, !Task.isCancelled else { return }
                if animated {
                    await NSAnimationContext.runAnimationGroup {
                        $0.duration = 0.18
                        card.animator().alphaValue = 0
                    }
                    try Task.checkCancellation()
                }
                if let self { self.remove(card) } else { card.dismiss() }
            } catch { /* clear() closed the panel synchronously. */ }
        }
    }

    private func remove(_ card: InkTextPanel) {
        card.dismiss()
        cards.removeAll { $0 === card }
    }
}

@MainActor private final class InkTextPanel: NSPanel {
    var isCaption = false
    var task: Task<Void, Never>?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func dismiss() {
        task?.cancel()
        task = nil
        close()
    }
}

/// Pre-layout the entire sentence once. Reveal only complete grapheme clusters
/// so CJK line breaks, emoji and mixed-direction runs stay put as we type.
@MainActor private final class InkTextView: NSView {
    private let layout = NSLayoutManager()
    private let storage: NSTextStorage
    private let color: NSColor
    private let caption: Bool
    private let offset: CGPoint
    private var visible: NSRange
    override var isFlipped: Bool { true }

    init(_ text: String, caption: Bool, color: NSColor, available: CGSize) {
        self.color = color
        self.caption = caption
        let font = NSFont.systemFont(ofSize: caption ? 20 : 15, weight: caption ? .medium : .semibold)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        storage = NSTextStorage(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style])
        let left: CGFloat = caption ? 46 : 26, right: CGFloat = caption ? 22 : 15
        let padding: CGFloat = caption ? 12 : 8
        let width = min(caption ? 730 : 320, available.width - left - right)
        let container = NSTextContainer(size: CGSize(width: width, height: available.height - 2 * padding))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byTruncatingTail
        container.maximumNumberOfLines = caption ? 8 : 6
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        visible = layout.glyphRange(for: container)
        let used = layout.usedRect(for: container)
        offset = CGPoint(x: left - used.minX, y: padding - used.minY)
        super.init(frame: CGRect(x: 0, y: 0, width: ceil(used.width) + left + right, height: ceil(used.height) + 2 * padding))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
    }

    required init?(coder: NSCoder) { nil }

    func reveal(_ count: Int) {
        let end = storage.string.prefix(count).utf16.count
        visible = layout.glyphRange(forCharacterRange: NSRange(location: 0, length: end), actualCharacterRange: nil)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: CGRect) {
        let radius: CGFloat = caption ? min(bounds.height / 2, 24) : 12
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        let alpha: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.96
        NSColor(srgbRed: 0.085, green: 0.125, blue: 0.19, alpha: alpha).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        shape.stroke()
        let midY = bounds.midY.rounded()
        if caption {
            let bars = NSBezierPath()
            for (i, height) in [8, 16, 22, 12].enumerated() {
                let rect = CGRect(x: 16 + 5 * i, y: Int(midY) - height / 2, width: 3, height: height)
                bars.appendRoundedRect(rect, xRadius: 1.5, yRadius: 1.5)
            }
            NSGradient(starting: .systemOrange, ending: color)?.draw(in: bars, angle: 68)
        } else {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: 10, y: midY - 4, width: 8, height: 8)).fill()
        }
        layout.drawGlyphs(forGlyphRange: visible, at: offset)
    }
}
