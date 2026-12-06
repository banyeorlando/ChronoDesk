import AppKit

@MainActor
enum AppBrand {
    static let menuBarIcon: NSImage = {
        let file = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/menu-bar-hourglass.svg")
        let source = Bundle.main.url(forResource: file.lastPathComponent, withExtension: nil) ?? file
        let icon = NSImage(contentsOf: source) ?? NSImage(systemSymbolName: "hourglass", accessibilityDescription: "ChronoDesk") ?? NSImage()
        icon.size = NSSize(width: 20, height: 20)
        icon.isTemplate = true
        return icon
    }()
}

@MainActor
enum AppPalette {
    static let content = color(0xffffff, 0x222329)
    static let sidebar = color(0xf4f5f8, 0x292a31)
    static let text = color(0x242630, 0xeeeef4)
    static let muted = color(0x7b7f8d, 0xa1a4b2)
    static let accent = color(0x5c68ce, 0xa4adff)
    static let selection = color(0xeff1ff, 0x35394e)
    static let soft = color(0xf7f8fb, 0x2b2d35)
    static let line = color(0xe9eaf0, 0x3a3c46)
    static let green = color(0x388b73, 0x7bcbb1)

    private static func color(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    static func apply(to root: NSView) {
        if let field = root as? NSTextField {
            if field.textColor == .secondaryLabelColor { field.textColor = muted }
            else if field.textColor == .labelColor || field.textColor == .textColor || field.textColor == .controlTextColor { field.textColor = text }
        }
        root.subviews.forEach { apply(to: $0) }
    }
}

@MainActor
enum AppTypography {
    static func duration(_ value: String, in field: NSTextField, size: CGFloat, unitSize: CGFloat = 12) {
        let text = NSMutableAttributedString(string: value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: AppPalette.text])
        let source = value as NSString
        for (index, character) in value.enumerated() where character == "h" || character == "m" || character == "天" || character == " " {
            if index < source.length { text.addAttributes([.font: NSFont.systemFont(ofSize: unitSize), .foregroundColor: AppPalette.muted], range: NSRange(location: index, length: 1)) }
        }
        field.attributedStringValue = text
    }
}

@MainActor
final class AppButton: NSButton {
    enum AppearanceRole { case primary, secondary, text }
    var appearanceRole: AppearanceRole = .secondary { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }

    override var intrinsicContentSize: NSSize {
        let titleSize = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12)])
        let iconWidth: CGFloat = image == nil ? 0 : 16 + (title.isEmpty ? 0 : 6)
        return NSSize(width: title.isEmpty && image != nil ? 28 : max(28, ceil(titleSize.width + iconWidth + (appearanceRole == .text || !isBordered ? 10 : 24))), height: controlSize == .small ? 25 : 29)
    }

    override func draw(_ dirtyRect: NSRect) {
        let role: AppearanceRole = !isBordered && appearanceRole == .secondary ? .text : appearanceRole
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        let primary = role == .primary
        let foreground = primary ? AppPalette.content : (contentTintColor ?? (role == .text ? AppPalette.accent : AppPalette.text))
        if primary { AppPalette.accent.withAlphaComponent(isEnabled ? (isHighlighted ? 0.85 : 1) : 0.4).setFill(); path.fill() }
        else if role == .secondary { (isHighlighted ? AppPalette.soft : AppPalette.content).setFill(); path.fill(); AppPalette.line.setStroke(); path.lineWidth = 1; path.stroke() }
        else if isHighlighted { AppPalette.soft.setFill(); path.fill() }
        let alpha: CGFloat = isEnabled ? 1 : 0.35
        let text = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: foreground.withAlphaComponent(alpha)])
        let iconWidth: CGFloat = image == nil ? 0 : 16 + (title.isEmpty ? 0 : 6)
        let totalWidth = text.size().width + iconWidth
        var x = alignment == .left ? bounds.minX + 10 : bounds.midX - totalWidth / 2
        if let image {
            let tinted = image.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [foreground])) ?? image
            tinted.draw(in: NSRect(x: x, y: bounds.midY - 8, width: 16, height: 16), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
            x += iconWidth
        }
        text.draw(at: NSPoint(x: x, y: bounds.midY - text.size().height / 2))
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

@MainActor
final class AppCheckbox: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }
    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(checkboxWithTitle: title, target: target, action: action)
    }
    override var intrinsicContentSize: NSSize {
        let size = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12)])
        return NSSize(width: ceil(size.width) + 23, height: max(22, size.height + 4))
    }
    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isEnabled ? 1 : 0.4
        let rect = NSRect(x: 1, y: bounds.midY - 6.5, width: 13, height: 13)
        let box = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        (state == .off ? AppPalette.content : AppPalette.accent).withAlphaComponent(alpha).setFill(); box.fill()
        if state == .off { AppPalette.muted.withAlphaComponent(0.55 * alpha).setStroke(); box.lineWidth = 0.8; box.stroke() }
        else if state == .mixed {
            let mark = NSBezierPath(); mark.move(to: NSPoint(x: rect.minX + 3, y: rect.midY))
            mark.line(to: NSPoint(x: rect.maxX - 3, y: rect.midY)); AppPalette.content.setStroke(); mark.lineWidth = 1.5; mark.stroke()
        } else {
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x, y: isFlipped ? rect.maxY - y : rect.minY + y) }
            let check = NSBezierPath(); check.move(to: point(3, 6))
            check.line(to: point(5.5, 3.5)); check.line(to: point(10, 9.5))
            AppPalette.content.setStroke(); check.lineWidth = 1.5; check.lineCapStyle = .round; check.stroke()
        }
        let text = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: AppPalette.text.withAlphaComponent(alpha)])
        text.draw(at: NSPoint(x: 22, y: bounds.midY - text.size().height / 2))
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

@MainActor
final class AppPopUpButton: NSPopUpButton {
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }
    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12)])
        return NSSize(width: min(280, max(110, ceil(text.width) + 42)), height: 28)
    }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        AppPalette.content.setFill(); path.fill(); AppPalette.line.setStroke(); path.lineWidth = 1; path.stroke()
        let text = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: AppPalette.text.withAlphaComponent(isEnabled ? 1 : 0.4)])
        text.draw(in: NSRect(x: 10, y: bounds.midY - text.size().height / 2, width: max(0, bounds.width - 32), height: text.size().height))
        let direction: CGFloat = isFlipped ? 1 : -1
        let arrow = NSBezierPath(); arrow.move(to: NSPoint(x: bounds.maxX - 18, y: bounds.midY - 2 * direction))
        arrow.line(to: NSPoint(x: bounds.maxX - 14, y: bounds.midY + 2 * direction)); arrow.line(to: NSPoint(x: bounds.maxX - 10, y: bounds.midY - 2 * direction))
        AppPalette.muted.setStroke(); arrow.lineWidth = 1; arrow.lineCapStyle = .round; arrow.stroke()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

@MainActor
final class AppSegmentedControl: NSSegmentedControl {
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }
    var isPeriodNavigation = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private var keyboardSegment: Int?
    override var selectedSegment: Int {
        didSet {
            if isPeriodNavigation && selectedSegment != oldValue {
                keyboardSegment = nil
                noteFocusRingMaskChanged()
                needsDisplay = true
            }
        }
    }
    private var outerInset: CGFloat { isPeriodNavigation ? 0 : 2 }
    private func segmentWidths() -> [CGFloat] {
        (0..<segmentCount).map { index in
            max(30, ((label(forSegment: index) ?? "") as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 12)]).width + 22)
        }
    }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(segmentWidths().reduce(0, +)) + 2 * outerInset, height: 28) }
    private func segments() -> [NSRect] {
        let widths = segmentWidths(), total = max(1, widths.reduce(0, +)), usable = max(0, bounds.width - 2 * outerInset)
        var x = bounds.minX + outerInset
        return widths.map { width in
            let rect = NSRect(x: x, y: bounds.minY + outerInset, width: width / total * usable, height: max(0, bounds.height - 2 * outerInset))
            x += rect.width
            return rect
        }
    }
    private func selectionPath(in rect: NSRect) -> NSBezierPath {
        NSBezierPath(roundedRect: isPeriodNavigation ? rect : rect.insetBy(dx: 1, dy: 0), xRadius: 5, yRadius: 5)
    }
    override var focusRingMaskBounds: NSRect {
        guard isPeriodNavigation else { return super.focusRingMaskBounds }
        let frames = segments()
        let index = keyboardSegment ?? selectedSegment
        return frames.indices.contains(index) ? frames[index] : .zero
    }
    override func drawFocusRingMask() {
        if isPeriodNavigation {
            selectionPath(in: focusRingMaskBounds).fill()
        } else { super.drawFocusRingMask() }
    }
    override func draw(_ dirtyRect: NSRect) {
        if !isPeriodNavigation {
            let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
            AppPalette.soft.setFill(); background.fill(); AppPalette.line.setStroke(); background.lineWidth = 1; background.stroke()
        }
        for (index, rect) in segments().enumerated() {
            let selected = selectedSegment == index
            if selected {
                (isPeriodNavigation ? AppPalette.selection : AppPalette.content).setFill()
                selectionPath(in: rect).fill()
            }
            let color = selected ? (isPeriodNavigation ? AppPalette.accent : AppPalette.text) : AppPalette.muted
            let text = NSAttributedString(string: label(forSegment: index) ?? "", attributes: [.font: NSFont.systemFont(ofSize: font?.pointSize ?? 12, weight: selected ? .medium : .regular), .foregroundColor: color.withAlphaComponent(isEnabled ? 1 : 0.4)])
            text.draw(at: NSPoint(x: rect.midX - text.size().width / 2, y: rect.midY - text.size().height / 2))
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let location = convert(event.locationInWindow, from: nil)
        guard let index = segments().firstIndex(where: { $0.contains(location) }), isEnabled(forSegment: index) else { return }
        if keyboardSegment != nil { keyboardSegment = nil; noteFocusRingMaskChanged() }
        window?.makeFirstResponder(self); selectedSegment = index; needsDisplay = true
        sendAction(action, to: target)
    }
    override func keyDown(with event: NSEvent) {
        // AppKit moves keyboard focus with the arrows and commits the selection on Space.
        if isPeriodNavigation && (event.keyCode == 123 || event.keyCode == 124) {
            let enabled = (0..<segmentCount).filter { isEnabled(forSegment: $0) }
            if let current = enabled.firstIndex(of: keyboardSegment ?? selectedSegment) {
                let offset = event.keyCode == 124 ? 1 : -1
                keyboardSegment = enabled[(current + offset + enabled.count) % enabled.count]
                noteFocusRingMaskChanged()
            }
        }
        super.keyDown(with: event)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

/// Use the same native, appearance-aware background in windows, sheets and snapshots.
@MainActor
final class AppSurfaceView: NSView {
    var backgroundColor: NSColor = AppPalette.content { didSet { needsDisplay = true } }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        NSBezierPath(rect: bounds.intersection(dirtyRect)).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        AppPalette.apply(to: self)
        needsDisplay = true
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); AppPalette.apply(to: self) }
}

@MainActor
final class AppTintView: NSView {
    var tint: NSColor = AppPalette.accent { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        tint.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class InfoButton: NSButton {
    var infoText = "" {
        didSet {
            messageLabel?.stringValue = infoText
            if infoText.isEmpty { popover.performClose(nil) }
            else if popover.isShown, let controller = popover.contentViewController {
                controller.preferredContentSize = controller.view.fittingSize
            }
        }
    }
    private let popover = NSPopover()
    private weak var messageLabel: NSTextField?

    init(title: String = "统计口径") {
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .inline
        isBordered = false
        font = .systemFont(ofSize: 11)
        contentTintColor = AppPalette.accent
        target = self
        action = #selector(toggleInformation)
        popover.behavior = .transient
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggleInformation() {
        if popover.isShown { popover.performClose(nil); return }
        let controller = NSViewController()
        let surface = AppSurfaceView()
        let text = NSTextField(wrappingLabelWithString: infoText)
        messageLabel = text
        text.font = .systemFont(ofSize: 12)
        text.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(text)
        NSLayoutConstraint.activate([
            text.widthAnchor.constraint(equalToConstant: 320),
            text.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            text.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            text.topAnchor.constraint(equalTo: surface.topAnchor, constant: 16),
            text.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -16),
        ])
        controller.view = surface
        controller.preferredContentSize = surface.fittingSize
        popover.contentViewController = controller
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }
}
