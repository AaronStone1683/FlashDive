import AppKit

// Build with -D GLIDE_LIVE_TEST and Sources/*.swift. Windows are created
// offscreen and inspected without ever being ordered in or taking focus.
struct Runner {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            await verify()
            exit(0)
        }
        NSApp.run()
    }

    @MainActor static func verify() async {
        let area = CGRect(x: -1512, y: -600, width: 1512, height: 850)
        let size = CGSize(width: 214, height: 42)
        let bar = CGRect(x: area.midX-161, y: area.minY+26, width: 322, height: 50)
        let unrelated = CGRect(x: area.midX-100, y: area.maxY-150, width: 200, height: 50)
        let near = InkText.position(size: size, in: area, anchor: nil, avoiding: [unrelated, bar])!
        precondition(near.minY > bar.maxY && near.maxY < area.midY)
        var blocks = [bar]
        for _ in 0..<3 {
            let frame = InkText.position(size: size, in: area, anchor: nil, avoiding: blocks)!
            precondition(area.contains(frame) && frame.minY > blocks.last!.maxY)
            blocks.append(frame)
        }
        for x in [area.minX, area.midX, area.maxX] {
            for y in [area.minY, area.midY, area.maxY] {
                let p = CGPoint(x: x, y: y)
                let r = InkText.position(size: size, in: area, anchor: p, avoiding: blocks)!
                precondition(area.contains(r) && !r.contains(p) && !blocks.contains(where: { $0.intersects(r) }))
            }
        }
        precondition(InkText.position(size: size, in: area, anchor: nil, avoiding: [area]) == nil)
        print("INK TEXT LAYOUT PASS · negative origins, edges, stacking, floating bar")
        guard let screen = NSScreen.main else { print("No display for panel checks"); return }
        var panels = [NSPanel]()
        let ink = InkText { panels.append($0) }
        let safe = screen.visibleFrame
        let point = CGPoint(x: safe.midX, y: safe.midY)
        ink.label(" ", at: point, color: .amber, ttl: 1)
        precondition(!ink.isVisible)
        ink.label("点击这里", at: point, color: .coral, ttl: 5)
        ink.label("Try this control", at: point, color: .amber, ttl: 5)
        ink.caption("检查尺寸 · Resize 👩🏾‍💻", screen: screen, avoiding: nil, ttl: 5)
        precondition(ink.isVisible && panels.count == 3)
        for (i, card) in panels.enumerated() {
            precondition(!card.canBecomeKey && !card.canBecomeMain && card.ignoresMouseEvents)
            precondition(safe.contains(card.frame))
            precondition(!panels.prefix(i).contains(where: { $0.frame.intersects(card.frame) }))
        }
        try? await Task.sleep(for: .milliseconds(40))
        ink.clear()
        precondition(!ink.isVisible)
        panels.removeAll()
        ink.caption("New · 下一步", screen: screen, avoiding: nil, ttl: 0.25)
        try? await Task.sleep(for: .milliseconds(120))
        precondition(ink.isVisible)
        try? await Task.sleep(for: .milliseconds(670))
        precondition(!ink.isVisible)
        print("INK TEXT PASS · mixed scripts, click-through, cancellation, timed dismissal")
    }
}
