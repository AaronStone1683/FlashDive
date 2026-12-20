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

    /// Coordinates are in global AppKit points. Never clamp an offscreen
    /// anchor to a different window or to the other side of a display seam.
    func label(_ text: String, at point: CGPoint, color: InkColor, ttl: Double,
               within window: CGRect? = nil, avoiding target: CGRect? = nil) {
        guard point.x.isFinite, point.y.isFinite else { return }
        let screens = NSScreen.screens.compactMap { screen -> CGRect? in
            let visible = screen.visibleFrame
            let clip = window.map { visible.intersection($0) } ?? visible
            guard !clip.isEmpty, clip.minX <= point.x, point.x <= clip.maxX,
                  clip.minY <= point.y, point.y <= clip.maxY else { return nil }
            return clip
        }
        guard let clip = screens.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return }
        present(text, in: clip, anchor: point, color: color.color, ttl: ttl, target: target)
    }

    func caption(_ text: String, screen: NSScreen, avoiding: CGRect?, ttl: Double) {
        avoidance = avoiding
        present(text, in: screen.visibleFrame, anchor: nil, color: InkColor.coral.color, ttl: ttl)
    }

    func clear() {
        cards.forEach { $0.dismiss() }
        cards.removeAll()
        avoidance = nil
    }

    /// Select a nearby unobstructed position, including on displays with
    /// negative origins. Captions begin at the bottom and stack upwards.
    static func position(size: CGSize, in safe: CGRect, anchor: CGPoint?, avoiding occupied: [CGRect],
                         target: CGRect? = nil) -> CGRect? {
        let w = size.width, h = size.height
        guard w <= safe.width, h <= safe.height else { return nil }
        let blocks = occupied.filter { $0.intersects(safe) }.map { $0.insetBy(dx: -8, dy: -8) }
        func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: max(safe.minX, min(x.rounded(), safe.maxX - w)),
                   y: max(safe.minY, min(y.rounded(), safe.maxY - h)), width: w, height: h)
        }
        func free(_ rect: CGRect) -> Bool { !blocks.contains { $0.intersects(rect) } }
        guard let p = anchor else {
            let levels = [safe.minY + 12] + blocks.map { ceil($0.maxY) + 1 }.sorted()
            return levels.lazy.map { fit(safe.midX - w / 2, $0) }.first(where: free)
        }
        // Try the four sides of the actual control. Allow a short slide
        // along its edge, never a jump to a distant obstacle's perimeter.
        let pin = CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)
        let control = target?.intersection(safe) ?? .null
        let avoid = control.intersects(pin) ? control.union(pin) : pin
        let x = p.x - w / 2, y = p.y - h / 2
        var candidates = [CGRect]()
        for delta: CGFloat in [0, 24, -24, 48, -48] {
            candidates += [
                fit(x + delta, ceil(avoid.maxY + 11)),
                fit(x + delta, floor(avoid.minY - 11 - h)),
                fit(ceil(avoid.maxX + 11), y + delta),
                fit(floor(avoid.minX - 11 - w), y + delta)
            ]
        }
        // The anchor is immutable. Resolve collisions for the newcomer only.
        let padded = avoid.insetBy(dx: -5, dy: -5)
        return candidates.filter { !$0.intersects(padded) && !$0.intersects(control) && free($0) }.min {
            distance(from: p, to: $0) < distance(from: p, to: $1)
        }
    }

    private static func distance(from p: CGPoint, to r: CGRect) -> CGFloat {
        hypot(max(0, p.x - r.maxX, r.minX - p.x), max(0, p.y - r.maxY, r.minY - p.y))
    }

    private func present(_ raw: String, in clip: CGRect, anchor: CGPoint?, color: NSColor, ttl: Double,
                         target: CGRect? = nil) {
        let caption = anchor == nil
        let text = raw.prefix(caption ? 240 : 100).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let margin: CGFloat = caption ? 14 : 7
        let area = clip.insetBy(dx: margin, dy: margin)
        guard !text.isEmpty, area.width > 90, area.height > 40 else { return }
        let view = InkTextView(text, caption: caption, color: color, available: area.size)
        let matching = cards.filter { $0.isCaption == caption && $0.frame.intersects(area) }
        let evict = matching.count >= (caption ? 3 : 12) ? matching.first : nil
        var occupied = cards.filter { $0 !== evict }.flatMap { [$0.bodyRect, $0.protectedRect] }
        if let avoidance { occupied.append(avoidance) }
        guard let body = Self.position(size: view.frame.size, in: area, anchor: anchor, avoiding: occupied,
                                       target: target) else { return }
        if let evict { remove(evict) }
        let frame = anchor.map {
            body.union(CGRect(x: $0.x - 7, y: $0.y - 7, width: 14, height: 14)).integral.intersection(clip)
        } ?? body
        let card = InkTextPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        card.bodyRect = body
        if let anchor {
            let pin = CGRect(x: anchor.x - 6, y: anchor.y - 6, width: 12, height: 12)
            card.protectedRect = target.map { $0.intersection(clip).union(pin) } ?? pin
        }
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
        if let anchor {
            let leader = InkLeader(frame: frame, body: body, anchor: anchor, color: color)
            view.frame = leader.body
            leader.addSubview(view)
            card.contentView = leader
        } else {
            card.contentView = view
        }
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
    var bodyRect = CGRect.zero
    var protectedRect = CGRect.null
    var isCaption = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    var task: Task<Void, Never>?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func dismiss() {
        task?.cancel()
        task = nil
        close()
    }
}

/// The leader and text are in the same nonactivating panel. Geometry is
/// immutable for the panel's lifetime, including during its alpha fade.
@MainActor private final class InkLeader: NSView {
    let body: CGRect
    let point: CGPoint
    let color: NSColor

    init(frame: CGRect, body: CGRect, anchor: CGPoint, color: NSColor) {
        self.body = body.offsetBy(dx: -frame.minX, dy: -frame.minY)
        self.point = CGPoint(x: anchor.x - frame.minX, y: anchor.y - frame.minY)
        self.color = color
        super.init(frame: CGRect(origin: .zero, size: frame.size))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: CGRect) {
        // Terminate slightly under the rounded card so no hairline gap
        // appears between the stem and the card on Retina screens.
        let inset = body.insetBy(dx: min(12, body.width/2), dy: min(12, body.height/2))
        let tip = CGPoint(x: min(max(point.x, inset.minX), inset.maxX),
                          y: min(max(point.y, inset.minY), inset.maxY))
        let stem = NSBezierPath()
        stem.move(to: point)
        stem.line(to: tip)
        stem.lineCapStyle = .round
        NSColor.black.withAlphaComponent(0.32).setStroke()
        stem.lineWidth = 3.5
        stem.stroke()
        color.setStroke()
        stem.lineWidth = 2
        stem.stroke()
        let dot = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
        NSColor.black.withAlphaComponent(0.26).setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: -2, dy: -2)).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: -1, dy: -1)).fill()
        color.setFill()
        NSBezierPath(ovalIn: dot).fill()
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
        let left: CGFloat = caption ? 46 : 21, right: CGFloat = caption ? 22 : 13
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
            NSBezierPath(roundedRect: CGRect(x: 9, y: midY - 7, width: 3, height: 14), xRadius: 1.5, yRadius: 1.5).fill()
        }
        layout.drawGlyphs(forGlyphRange: visible, at: offset)
    }
}
