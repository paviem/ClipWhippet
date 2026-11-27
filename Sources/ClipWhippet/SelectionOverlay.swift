import AppKit

enum CaptureMode {
    case text
    case table
}

/// Full-screen windows (one per display) that dim the screen and let the user drag out an area.
@MainActor
final class SelectionOverlay {
    private var windows: [SelectionWindow] = []
    private var completion: ((NSRect?, CaptureMode) -> Void)?

    var isActive: Bool { !windows.isEmpty }

    /// Shows the overlay. `completion` gets the selected area in screen coordinates (nil when
    /// cancelled) and the mode, which ⇧ switches to `.table` while dragging.
    func begin(mode: CaptureMode, completion: @escaping (NSRect?, CaptureMode) -> Void) {
        guard windows.isEmpty else { return }
        self.completion = completion

        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let window = SelectionWindow(screen: screen, baseMode: mode) { [weak self] rect, mode in
                self?.finish(rect: rect, mode: mode)
            }
            windows.append(window)
            window.orderFrontRegardless()
        }
        NSApp.activate()
        let start = windows.first { NSMouseInRect(mouse, $0.frame, false) } ?? windows.first
        start?.makeKey()
        NSCursor.crosshair.set()
    }

    func cancel() {
        finish(rect: nil, mode: .text)
    }

    private func finish(rect: NSRect?, mode: CaptureMode) {
        let completion = self.completion
        self.completion = nil
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        NSCursor.arrow.set()
        completion?(rect, mode)
    }
}

private final class SelectionWindow: NSWindow {
    init(screen: NSScreen, baseMode: CaptureMode, onFinish: @escaping (NSRect?, CaptureMode) -> Void) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = SelectionView(baseMode: baseMode, onFinish: onFinish)
        contentView = view
        initialFirstResponder = view
    }

    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    private let baseMode: CaptureMode
    private let onFinish: (NSRect?, CaptureMode) -> Void
    private var start: NSPoint?
    private var current: NSPoint?
    private var shiftDown = false

    init(baseMode: CaptureMode, onFinish: @escaping (NSRect?, CaptureMode) -> Void) {
        self.baseMode = baseMode
        self.onFinish = onFinish
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var mode: CaptureMode {
        baseMode == .table || shiftDown ? .table : .text
    }

    private var selection: NSRect? {
        guard let start, let current else { return nil }
        return NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        start = convert(event.locationInWindow, from: nil)
        current = start
        shiftDown = event.modifierFlags.contains(.shift)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        shiftDown = event.modifierFlags.contains(.shift)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let rect = selection, rect.width >= 6, rect.height >= 6, let window else {
            // A click without a drag cancels.
            onFinish(nil, mode)
            return
        }
        onFinish(window.convertToScreen(convert(rect, to: nil)), mode)
    }

    override func flagsChanged(with event: NSEvent) {
        shiftDown = event.modifierFlags.contains(.shift)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onFinish(nil, mode)
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()

        if let rect = selection {
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            let border = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            (mode == .table ? NSColor.systemOrange : NSColor.white).setStroke()
            border.stroke()
            drawLabel("\(Int(rect.width)) × \(Int(rect.height))", below: rect)
        }

        let hint = mode == .table
            ? "Drag over a table  ·  Esc to cancel"
            : "Drag over text  ·  hold ⇧ for a table  ·  Esc to cancel"
        drawPill(hint, centeredAt: NSPoint(x: bounds.midX, y: bounds.maxY - 80))
    }

    private func drawLabel(_ text: String, below rect: NSRect) {
        let point = NSPoint(x: rect.minX, y: max(rect.minY - 26, bounds.minY + 4))
        drawPill(text, origin: point, font: .monospacedDigitSystemFont(ofSize: 11, weight: .medium))
    }

    private func drawPill(_ text: String, centeredAt center: NSPoint) {
        let size = pillSize(text, font: .systemFont(ofSize: 13, weight: .medium))
        drawPill(text, origin: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                 font: .systemFont(ofSize: 13, weight: .medium))
    }

    private func pillSize(_ text: String, font: NSFont) -> NSSize {
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        return NSSize(width: textSize.width + 24, height: textSize.height + 10)
    }

    private func drawPill(_ text: String, origin: NSPoint, font: NSFont) {
        let size = pillSize(text, font: font)
        let rect = NSRect(origin: origin, size: size)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: rect, xRadius: size.height / 2, yRadius: size.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: rect.minX + 12, y: rect.minY + 5), withAttributes: [
            .font: font,
            .foregroundColor: NSColor.white,
        ])
    }
}
