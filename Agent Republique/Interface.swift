import AppKit
import RepublicCore

@MainActor
final class ActionButton: NSButton {
    var emphasized: Bool { didSet { updateAppearance() } }
    var isCurrent = false { didSet { updateAppearance() } }
    var navigationStyle = false {
        didSet {
            layer?.cornerRadius = navigationStyle ? 11 : min(13, buttonHeight * 0.25)
            invalidateIntrinsicContentSize()
            updateAppearance()
        }
    }
    var recommended = false { didSet { updateAppearance() } }
    var destructive = false { didSet { needsDisplay = true } }
    var quietHover = false { didSet { updateAppearance() } }
    var subtitle: String? { didSet { needsDisplay = true } }
    var choicePreview: String? { didSet { needsDisplay = true } }
    var choiceSelected: Bool? {
        didSet {
            setAccessibilityValue(choiceSelected == true ? "Selected" : "")
            updateAppearance()
        }
    }
    var symbol: String? {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    private let mascot: Mascot?
    private let coloredMascot: Bool
    private var animatedPortrait: MascotView?
    private let leading: Bool
    private let buttonHeight: CGFloat
    private var handler: (() -> Void)?
    private var hover = false
    private var tracking: NSTrackingArea?
    private weak var observedClip: NSClipView?
    private var focused = false

    init(_ title: String, prominent: Bool = false, symbol: String? = nil, mascot: Mascot? = nil, coloredMascot: Bool = false, leading: Bool = false,
         height: CGFloat = 48, handler: @escaping () -> Void) {
        emphasized = prominent
        self.coloredMascot = coloredMascot
        self.symbol = symbol
        self.mascot = mascot
        self.leading = leading
        buttonHeight = height
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        self.target = self
        action = #selector(invoke)
        font = .systemFont(ofSize: 14, weight: .medium)
        setButtonType(.momentaryPushIn)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = min(13, height * 0.25)
        updateAppearance(animated: false)
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    func showAnimatedPortrait(_ view: MascotView) {
        animatedPortrait?.removeFromSuperview()
        animatedPortrait = view
        view.passesPointerThrough = true
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 23.5),
            view.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        let font = font ?? .systemFont(ofSize: 14)
        let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
        let imageWidth: CGFloat = symbol == nil && mascot == nil ? 0 : (title.isEmpty ? 17 : 31)
        return NSSize(width: ceil(textWidth + imageWidth + (title.isEmpty ? 23 : 36)), height: buttonHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override var isEnabled: Bool { didSet { updateAppearance() } }
    override var isBordered: Bool { didSet { updateAppearance() } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let notifications = NotificationCenter.default
        notifications.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip)
        observedClip = window == nil ? nil : enclosingScrollView?.contentView
        if let observedClip {
            observedClip.postsBoundsChangedNotifications = true
            notifications.addObserver(self, selector: #selector(updateHover), name: NSView.boundsDidChangeNotification, object: observedClip)
        }
        updateHover()
        updateAppearance(animated: false)
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    @objc private func updateHover() {
        let next = window.map { $0.isKeyWindow && visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        if hover != next {
            hover = next
            updateAppearance()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focused = true; updateAppearance() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focused = false; updateAppearance() }
        return accepted
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        updateAppearance()
    }

    private func updateAppearance(animated: Bool = true) {
        guard let layer else { return }
        let hit = isEnabled && hover && !quietHover
        let base: NSColor
        if navigationStyle && isCurrent && isEnabled {
            base = Palette.neutral(hit ? 0.89 : 0.96, hit ? 0.20 : 0.13)
        } else if emphasized {
            base = !isEnabled ? Palette.field : Palette.neutral(isHighlighted ? 0.72 : hit ? 0.85 : 0.965, isHighlighted ? 0.27 : hit ? 0.18 : 0.095)
        } else if isHighlighted {
            base = Palette.neutral(0.25, 0.80)
        } else if recommended {
            base = NSColor.systemBlue.withAlphaComponent(isCurrent ? 0.19 : hit ? 0.14 : 0.09)
        } else if isCurrent || hit {
            base = Palette.neutral(isCurrent && hit ? 0.22 : 0.17, isCurrent && hit ? 0.82 : 0.88)
        } else {
            base = isBordered ? Palette.field : Palette.field.withAlphaComponent(0)
        }
        let border: NSColor = choiceSelected == true ? Palette.ink.withAlphaComponent(0.74) : focused ? Palette.muted :
            Palette.edge.withAlphaComponent(choiceSelected == nil && (isBordered || isCurrent) && !emphasized ? 0.72 : 0)
        layer.borderWidth = choiceSelected == true ? 1.5 : 1
        layerColor(layer, key: "backgroundColor", to: base.cgColor, animated: animated)
        layerColor(layer, key: "borderColor", to: border.cgColor, animated: animated)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let foreground = destructive ? Palette.danger :
            (emphasized || navigationStyle && isCurrent) && isEnabled ? Palette.onAccent : Palette.ink
        let ink = foreground.withAlphaComponent(isEnabled ? 1 : 0.42)
        let labelFont = font ?? .systemFont(ofSize: 14)
        if choiceSelected == true {
            let y = choicePreview == nil ? rect.midY - 7.5 : isFlipped ? rect.minY + 10 : rect.maxY - 25
            let marker = NSRect(x: rect.maxX - 25, y: y, width: 15, height: 15)
            ink.setFill()
            NSBezierPath(ovalIn: marker).fill()
            drawSymbol("checkmark", color: Palette.onAccent, at: marker.insetBy(dx: 3, dy: 3))
        }
        if let choicePreview {
            drawChoicePreview(choicePreview, in: rect, ink: ink, font: labelFont)
            return
        }
        let titleWidth = (title as NSString).size(withAttributes: [.font: labelFont]).width
        let imageWidth: CGFloat = mascot != nil ? 21 : (symbol == nil ? 0 : navigationStyle ? 24 : 17)
        let gap: CGFloat = imageWidth > 0 && !title.isEmpty ? 10 : 0
        let occupied = min(rect.width - 22, titleWidth + imageWidth + gap)
        let start = leading ? 13 : rect.midX - occupied / 2
        if let mascot, animatedPortrait == nil {
            let transform = NSAffineTransform()
            NSGraphicsContext.saveGraphicsState()
            transform.translateX(by: start + 10.5, yBy: rect.midY)
            if !isFlipped { transform.scaleX(by: 1, yBy: -1) }
            transform.concat()
            MascotView.drawMascot(mascot, at: .zero, size: 20, gaze: .zero, blink: 1, colored: coloredMascot)
            NSGraphicsContext.restoreGraphicsState()
        } else if let symbol {
            if navigationStyle {
                let badge = NSRect(x: start, y: rect.midY - 12, width: 24, height: 24)
                ink.withAlphaComponent(0.11).setFill()
                NSBezierPath(roundedRect: badge, xRadius: 7, yRadius: 7).fill()
                drawSymbol(symbol, color: ink, at: badge.insetBy(dx: 4, dy: 4))
            } else {
                drawSymbol(symbol, color: ink, at: NSRect(x: start, y: rect.midY - 8.5, width: 17, height: 17))
            }
        }
        let titleX = start + imageWidth + gap
        let area = NSRect(x: titleX, y: rect.minY, width: max(0, rect.maxX - titleX - 10), height: rect.height)
        let sign: CGFloat = isFlipped ? -1 : 1
        drawControlTitle(title, font: labelFont, color: ink,
                         in: subtitle == nil ? area : area.offsetBy(dx: 0, dy: 8 * sign))
        if let subtitle {
            drawControlTitle(subtitle, font: .systemFont(ofSize: 11),
                             color: ink.withAlphaComponent(0.64), in: area.offsetBy(dx: 0, dy: -9 * sign))
        }
    }

    private func drawChoicePreview(_ preview: String, in rect: NSRect, ink: NSColor, font: NSFont) {
        let direction: CGFloat = isFlipped ? -1 : 1
        let tile = NSRect(x: rect.midX - 29, y: rect.midY + 22 * direction - 29, width: 58, height: 58)
        ink.withAlphaComponent(0.085).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 16, yRadius: 16).fill()
        drawSymbol(preview, color: ink, at: tile.insetBy(dx: 13, dy: 13))
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        drawControlTitle(title, font: font, color: ink,
                         in: NSRect(x: rect.midX - titleWidth / 2, y: rect.midY - 24 * direction - 11, width: titleWidth + 2, height: 22))
        if let subtitle {
            let detailFont = NSFont.systemFont(ofSize: 12)
            let width = min(rect.width - 18, ceil((subtitle as NSString).size(withAttributes: [.font: detailFont]).width) + 2)
            drawControlTitle(subtitle, font: detailFont, color: ink.withAlphaComponent(0.65),
                             in: NSRect(x: rect.midX - width / 2, y: rect.midY - 44 * direction - 9, width: width, height: 18))
        }
    }

    @objc private func invoke() { handler?() }
}

enum TileLayout {
    static func rectangles(weights: [Int], in area: CGRect) -> [CGRect] {
        let weights = weights.map { CGFloat(max(1, $0)) }
        let order = weights.indices.sorted { weights[$0] == weights[$1] ? $0 < $1 : weights[$0] > weights[$1] }
        var result = Array(repeating: CGRect.zero, count: weights.count)
        func divide(_ indices: ArraySlice<Int>, total: CGFloat, in rect: CGRect) {
            guard let first = indices.first else { return }
            if indices.count == 1 {
                result[first] = rect
                return
            }
            var sum = weights[first]
            var split = indices.index(after: indices.startIndex)
            while split < indices.index(before: indices.endIndex),
                  abs(total / 2 - (sum + weights[indices[split]])) < abs(total / 2 - sum) {
                sum += weights[indices[split]]
                split = indices.index(after: split)
            }
            let horizontal = rect.width >= rect.height
            let length = horizontal ? rect.width : rect.height
            let (leading, trailing) = rect.divided(atDistance: length * sum / total, from: horizontal ? .minXEdge : .minYEdge)
            divide(indices[..<split], total: sum, in: leading)
            divide(indices[split...], total: total - sum, in: trailing)
        }
        divide(order[...], total: weights.reduce(0, +), in: area)
        return result
    }
}

@MainActor
final class SocietyTreemapView: NSView {
    private let tiles: [SocietyMapTile]
    private let weights: [Int]
    let fieldHeight: CGFloat
    override var isFlipped: Bool { true }

    init(tiles: [SocietyMapTile]) {
        self.tiles = tiles
        weights = tiles.map(\.weight)
        let population = CGFloat(weights.reduce(0, +))
        fieldHeight = max(230, CGFloat(tiles.count) * 84 + population.squareRoot() * 27)
        super.init(frame: .zero)
        for tile in tiles { addSubview(tile) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let frames = TileLayout.rectangles(weights: weights, in: bounds)
        for (tile, rect) in zip(tiles, frames) {
            tile.frame = rect.insetBy(dx: min(3, rect.width / 2), dy: min(3, rect.height / 2))
        }
    }
}

@MainActor
final class SocietyMapTile: NSView {
    let weight: Int
    private let sections: [SocietyMapSection]
    private let sectionWeights: [Int]
    private let button: ActionButton
    override var isFlipped: Bool { true }

    init(weight: Int, tint: NSColor, button: ActionButton, sections: [SocietyMapSection]) {
        self.weight = weight
        self.button = button
        self.sections = sections
        sectionWeights = sections.map(\.weight)
        super.init(frame: .zero)
        Palette.surface(self, color: tint, radius: 15)
        layer?.masksToBounds = true
        addSubview(button)
        for section in sections { addSubview(section) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        button.frame = bounds
        let box = bounds.insetBy(dx: min(6, bounds.width / 2), dy: min(6, bounds.height / 2))
        let frames = TileLayout.rectangles(weights: sectionWeights, in: box)
        let gap: CGFloat = sections.count > 1 ? 2 : 0
        for (section, rect) in zip(sections, frames) {
            section.frame = rect.insetBy(dx: min(gap, rect.width / 2), dy: min(gap, rect.height / 2))
        }
    }
}

@MainActor
final class SocietyMapSection: NSView {
    let weight: Int
    private let heading: NSTextField?
    private let board: MascotView
    private let button: ActionButton
    override var isFlipped: Bool { true }

    init(name: String?, board: MascotView, button: ActionButton, nested: Bool) {
        weight = max(1, board.agents.count)
        self.board = board
        self.button = button
        heading = name.map { label in
            let field = text(label, size: 11, weight: .semibold)
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            return field
        }
        super.init(frame: .zero)
        if nested {
            Palette.surface(self, color: Palette.canvas.withAlphaComponent(Palette.isLight ? 0.43 : 0.24), radius: 10)
            layer?.masksToBounds = true
        }
        if let heading { addSubview(heading) }
        addSubview(board)
        addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        button.frame = bounds
        let showHeading = bounds.width >= 44 && bounds.height >= 28
        heading?.isHidden = !showHeading
        heading?.frame = CGRect(x: 8, y: 5, width: max(0, bounds.width - 16), height: 15)
        let top: CGFloat = showHeading && heading != nil ? 20 : 2
        board.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }
}

@MainActor
final class PluginSwitch: NSSwitch {
    var onChange: ((Bool) -> Void)?

    init(enabled: Bool, label: String, change: ((Bool) -> Void)? = nil) {
        self.onChange = change
        super.init(frame: .zero)
        state = enabled ? .on : .off
        setAccessibilityLabel(label)
        target = self
        action = #selector(toggle)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func toggle() { onChange?(state == .on) }
}

@MainActor
final class SidebarGrip: NSView {
    private let resize: (CGFloat, Bool) -> Void
    private var lastX: CGFloat?
    private var dragging = false

    init(label: String, resize: @escaping (CGFloat, Bool) -> Void) {
        self.resize = resize
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: 7).isActive = true
        setAccessibilityElement(true)
        setAccessibilityLabel(label)
        setAccessibilityRole(.splitter)
    }

    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        Palette.sidebar.setFill()
        NSBezierPath(rect: bounds).fill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        let x = convertFromBacking(NSPoint(x: convertToBacking(NSPoint(x: bounds.maxX, y: 0)).x.rounded(.down), y: 0)).x
        Palette.edge.withAlphaComponent(dragging ? 1 : 0.6).setFill()
        NSBezierPath(rect: NSRect(x: x - pixel, y: 0, width: pixel, height: bounds.height)).fill()
    }

    override func mouseDown(with event: NSEvent) {
        lastX = event.locationInWindow.x
        dragging = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let x = event.locationInWindow.x
        if let lastX { resize(x - lastX, false) }
        lastX = x
    }

    override func mouseUp(with event: NSEvent) {
        lastX = nil
        dragging = false
        needsDisplay = true
        resize(0, true)
    }

    override func accessibilityPerformIncrement() -> Bool {
        resize(12, true)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        resize(-12, true)
        return true
    }
}

@MainActor
func layerColor(_ layer: CALayer, key: String, to value: CGColor, animated: Bool = true) {
    let presentation = layer.presentation()?.value(forKey: key) ?? layer.value(forKey: key)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.setValue(value, forKey: key)
    if animated, let presentation, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let change = CABasicAnimation(keyPath: key)
        change.fromValue = presentation
        change.toValue = value
        change.duration = 0.18
        change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(change, forKey: key)
    }
    CATransaction.commit()
}

@MainActor
func reveal(_ view: NSView, duration: Double = 0.22, offset: CGPoint = CGPoint(x: 0, y: -7)) {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    view.wantsLayer = true
    let opacity = CABasicAnimation(keyPath: "opacity")
    opacity.fromValue = 0.0
    opacity.toValue = 1.0
    opacity.duration = duration
    let x = CABasicAnimation(keyPath: "transform.translation.x")
    x.fromValue = offset.x
    x.toValue = 0
    x.duration = duration
    let y = CABasicAnimation(keyPath: "transform.translation.y")
    y.fromValue = offset.y
    y.toValue = 0
    y.duration = duration
    let group = CAAnimationGroup()
    group.animations = [opacity, x, y]
    group.duration = duration
    group.timingFunction = CAMediaTimingFunction(name: .easeOut)
    view.layer?.add(group, forKey: "reveal")
}

@MainActor
private func drawSymbol(_ symbol: String, color: NSColor, at rect: NSRect) {
    guard rect.width > 0, rect.height > 0,
          let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium).applying(.init(paletteColors: [color]))),
          image.size.width > 0, image.size.height > 0 else { return }
    let scale = min(rect.width / image.size.width, rect.height / image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let fitted = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    image.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

@MainActor
private func drawControlTitle(_ title: String, font: NSFont, color: NSColor, in rect: NSRect) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let label = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    let height = ceil(label.size().height)
    label.draw(with: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
}

@MainActor
final class ThemeHostView: NSView {
    var appearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        DispatchQueue.main.async { [weak self] in self?.appearanceChanged?() }
    }
}

@MainActor
final class ModelPicker: NSPopUpButton {
    var onChange: ((String) -> Void)?
    var compact = false
    var toolbarStyle = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var controlHeight: CGFloat? {
        didSet { invalidateIntrinsicContentSize() }
    }
    private var tracking: NSTrackingArea?
    private weak var observedClip: NSClipView?
    private var hover = false
    private var focused = false

    init(items: [String], selected: String?, onChange: ((String) -> Void)? = nil) {
        self.onChange = onChange
        super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: items)
        if let selected { selectItem(withTitle: selected) }
        target = self
        action = #selector(changed)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 8
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let font = NSFont.systemFont(ofSize: toolbarStyle ? 12 : 13, weight: .medium)
        let width = ((titleOfSelectedItem ?? "") as NSString).size(withAttributes: [.font: font]).width
        return NSSize(width: ceil(max(toolbarStyle ? 68 : 78, min(242, width + (toolbarStyle ? 38 : 34)))), height: controlHeight ?? (compact ? 34 : 40))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let notifications = NotificationCenter.default
        if let observedClip {
            notifications.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip)
        }
        observedClip = window == nil ? nil : enclosingScrollView?.contentView
        if let observedClip {
            observedClip.postsBoundsChangedNotifications = true
            notifications.addObserver(self, selector: #selector(updateHover), name: NSView.boundsDidChangeNotification, object: observedClip)
        }
        updateHover()
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    @objc private func updateHover() {
        let next = window.map {
            $0.isKeyWindow && visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil))
        } ?? false
        guard next != hover else { return }
        hover = next
        updateSurface()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focused = true; updateSurface() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focused = false; updateSurface() }
        return accepted
    }

    override var isEnabled: Bool {
        didSet { updateSurface() }
    }

    private func updateSurface() {
        if let layer {
            let shade = Palette.ink.withAlphaComponent(isEnabled ? (focused ? 0.105 : hover ? 0.068 : 0) : 0)
            layerColor(layer, key: "backgroundColor", to: shade.cgColor)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let color = toolbarStyle && !hover && !focused ? Palette.muted : Palette.ink
        let ink = color.withAlphaComponent(isEnabled ? 1 : 0.43)
        let padding: CGFloat = toolbarStyle ? 8 : 9
        drawControlTitle(titleOfSelectedItem ?? "", font: .systemFont(ofSize: toolbarStyle ? 12 : 13, weight: .medium), color: ink,
                         in: NSRect(x: padding, y: rect.minY, width: max(0, rect.width - padding - 21), height: rect.height))
        drawSymbol("chevron.down", color: ink.withAlphaComponent(isEnabled ? 0.68 : 0.36),
                   at: NSRect(x: rect.maxX - 18, y: rect.midY - 5, width: 10, height: 10))
    }

    @objc private func changed() {
        needsDisplay = true
        invalidateIntrinsicContentSize()
        if let titleOfSelectedItem { onChange?(titleOfSelectedItem) }
    }
}

@MainActor
private final class FormSurface: NSView {
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var focused = false

    init(field: NSTextField, height: CGFloat) {
        super.init(frame: .zero)
        Palette.surface(self, color: Palette.ink.withAlphaComponent(0.038), radius: 9)
        layer?.borderWidth = 0.75
        layer?.borderColor = Palette.ink.withAlphaComponent(0.065).cgColor
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.textColor = Palette.ink
        field.font = .systemFont(ofSize: 14)
        field.focusRingType = .none
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(startEditing), name: NSControl.textDidBeginEditingNotification, object: field)
        notifications.addObserver(self, selector: #selector(endEditing), name: NSControl.textDidEndEditingNotification, object: field)
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateBorder() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateBorder() }

    @objc private func startEditing() { focused = true; updateBorder() }
    @objc private func endEditing() { focused = false; updateBorder() }

    private func updateBorder() {
        guard let layer else { return }
        let color = Palette.ink.withAlphaComponent(focused ? 0.29 : hovered ? 0.12 : 0.065)
        layerColor(layer, key: "borderColor", to: color.cgColor)
    }
}

@MainActor
func fieldSurface(_ field: NSTextField, height: CGFloat = 43) -> NSView {
    FormSurface(field: field, height: height)
}

@MainActor
final class InlineNameField: NSTextField, NSTextFieldDelegate {
    private var savedName: String
    private let onCommit: (String) -> Void

    init(_ name: String, label: String, size: CGFloat, centered: Bool = false,
         onCommit: @escaping (String) -> Void) {
        savedName = name
        self.onCommit = onCommit
        super.init(frame: .zero)
        stringValue = name
        isBordered = false
        isBezeled = false
        drawsBackground = false
        isEditable = true
        usesSingleLineMode = true
        cell?.lineBreakMode = .byTruncatingTail
        font = .systemFont(ofSize: size, weight: .semibold)
        textColor = Palette.ink
        alignment = centered ? .center : .left
        focusRingType = .none
        toolTip = label
        setAccessibilityLabel(label)
        setAccessibilityHelp("Return to confirm  ·  Escape to cancel")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        delegate = self
    }

    required init?(coder: NSCoder) { nil }

    var editedName: String {
        let raw = currentEditor()?.string ?? stringValue
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != savedName else { return savedName }
        return String(name.prefix(64))
    }

    override var intrinsicContentSize: NSSize {
        let nameFont = font ?? .systemFont(ofSize: 15)
        let width = (stringValue as NSString).size(withAttributes: [.font: nameFont]).width
        return NSSize(width: min(380, max(88, ceil(width) + 12)),
                      height: super.intrinsicContentSize.height)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.cancelOperation(_:)):
            textView.string = savedName
            window?.makeFirstResponder(nil)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        let name = editedName
        stringValue = name
        invalidateIntrinsicContentSize()
        guard name != savedName else { return }
        savedName = name
        onCommit(name)
    }
}

@MainActor
func glassComposerSurface(_ content: NSView) -> NSView {
    let radius: CGFloat = 20
    let tint = Palette.neutral(0.107, 0.951)
    Palette.surface(content, color: tint.withAlphaComponent(0.975), radius: radius - 1)
    content.layer?.cornerCurve = .continuous
    let glass: NSView
    if #available(macOS 26.0, *) {
        let effect = NSGlassEffectView()
        effect.style = .regular
        effect.cornerRadius = radius
        effect.tintColor = tint
        effect.contentView = content
        glass = effect
    } else {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = radius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = Palette.ink.withAlphaComponent(0.13).cgColor
        effect.addSubview(content)
        glass = effect
    }

    content.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 1),
        content.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -1),
        content.topAnchor.constraint(equalTo: glass.topAnchor, constant: 1),
        content.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -1)
    ])
    return glass
}

@MainActor
final class ComposerText: NSTextView {
    var submit: ((String) -> Void)?
    var placeholder = ""
    var onTextChange: ((String) -> Void)?
    var onFocus: ((Bool) -> Void)?
    var onWidthChange: (() -> Void)?
    private var lastCaretActivity = -Double.infinity

    var focusedCaret: MascotAttention.Target? {
        guard let window, window.isKeyWindow, NSApp.isActive, window.firstResponder === self,
              lastCaretActivity.isFinite else { return nil }
        let selection = selectedRange()
        guard selection.location != NSNotFound else { return nil }
        let rect = firstRect(forCharacterRange: NSRange(location: NSMaxRange(selection), length: 0), actualRange: nil)
        guard rect.height > 0 else { return nil }
        let point = window.convertPoint(fromScreen: CGPoint(x: rect.midX, y: rect.midY))
        guard visibleRect.contains(convert(point, from: nil)) else { return nil }
        return MascotAttention.Target(point: point, time: lastCaretActivity)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(frame.width - newSize.width) > 1
        super.setFrameSize(newSize)
        if changed { DispatchQueue.main.async { [weak self] in self?.onWidthChange?() } }
    }

    func requiredHeight(minimum: CGFloat = 26, maximum: CGFloat = 116) -> CGFloat {
        guard bounds.width > 10 else { return minimum }
        let font = font ?? .systemFont(ofSize: 15)
        let value = string.isEmpty || string.hasSuffix("\n") ? string + " " : string
        let rect = (value as NSString).boundingRect(
            with: NSSize(width: max(1, bounds.width - 2 * textContainerInset.width - 2 * (textContainer?.lineFragmentPadding ?? 0)),
                             height: maximum + 100),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return min(maximum, max(minimum, ceil(rect.height + 4)))
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocus?(false) }
        return accepted
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        (placeholder as NSString).draw(at: CGPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0), y: textContainerInset.height),
            withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 15), .foregroundColor: Palette.muted])
    }

    override func didChangeText() {
        super.didChangeText()
        lastCaretActivity = ProcessInfo.processInfo.systemUptime
        needsDisplay = true
        onTextChange?(string)
    }

    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode), !event.modifierFlags.contains(.shift), !hasMarkedText(),
           let submit {
            submit(string)
        } else {
            let previous = selectedRange()
            super.keyDown(with: event)
            if selectedRange() != previous {
                lastCaretActivity = ProcessInfo.processInfo.systemUptime
            }
        }
    }
}

@MainActor
func text(_ value: String, size: CGFloat = 14, weight: NSFont.Weight = .regular,
          color: NSColor = Palette.ink, centered: Bool = false) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: value)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.alignment = centered ? .center : .left
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

@MainActor
func column(_ views: [NSView] = [], spacing: CGFloat = 12) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    return stack
}

@MainActor
func row(_ views: [NSView] = [], spacing: CGFloat = 8) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = spacing
    return stack
}

@MainActor
func horizontalSpace() -> NSView {
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    return spacer
}

@MainActor
func stretch(_ view: NSView, in stack: NSStackView) {
    view.widthAnchor.constraint(equalTo: stack.widthAnchor,
        constant: -(stack.edgeInsets.left + stack.edgeInsets.right)).isActive = true
}

@MainActor
private final class ScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
func scroll(_ content: NSStackView, inset: CGFloat = 0, indicator: Bool = true, centerWhenFits: Bool = false) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = indicator
    scroll.autohidesScrollers = true
    let document = ScrollDocument()
    scroll.documentView = document
    document.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(content)
    NSLayoutConstraint.activate([
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: inset),
        content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -inset)
    ])
    if centerWhenFits {
        let fit = document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        fit.priority = .init(498)
        NSLayoutConstraint.activate([
            fit,
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: document.topAnchor, constant: inset),
            content.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor, constant: -inset),
            content.centerYAnchor.constraint(equalTo: document.centerYAnchor)
        ])
    } else {
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: inset),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -inset)
        ])
    }
    return scroll
}

@MainActor
final class PresetCard: NSView {
    private let titleButton: ActionButton
    private let details: NSStackView
    private let viewport = NSView()
    private var detailHeight: NSLayoutConstraint!
    private var isOpen = false
    private var lastMeasuredWidth = 0.0
    private var hovered = false
    private var tracking: NSTrackingArea?
    private weak var observedClip: NSClipView?

    init(title: String, description: String, features: [String], extra: [String], onSelect: @escaping () -> Void) {
        titleButton = ActionButton(title, symbol: "circle", leading: true, height: 41, handler: onSelect)
        let descriptionLabel = text(description, size: 13, color: Palette.muted)
        let diagram = NSStackView()
        diagram.orientation = .horizontal
        diagram.distribution = .fillEqually
        diagram.spacing = 6
        for feature in features {
            let label = text(feature, size: 11, weight: .medium, centered: true)
            let cell = column([label])
            cell.edgeInsets = NSEdgeInsets(top: 6, left: 5, bottom: 6, right: 5)
            stretch(label, in: cell)
            Palette.surface(cell, color: Palette.field, radius: 7)
            diagram.addArrangedSubview(cell)
        }
        let guidance = extra.isEmpty ? [] : [text(extra.joined(separator: " · "), size: 12, color: Palette.muted)]
        details = column([descriptionLabel, diagram] + guidance, spacing: 7)
        super.init(frame: .zero)
        Palette.surface(self, color: Palette.canvas, radius: 12)
        layer?.borderWidth = 0.75
        titleButton.isBordered = false
        titleButton.quietHover = true
        details.edgeInsets = NSEdgeInsets(top: 0, left: 13, bottom: 11, right: 13)
        for view in details.arrangedSubviews { stretch(view, in: details) }

        let content = column([titleButton, viewport], spacing: 0)
        content.translatesAutoresizingMaskIntoConstraints = false
        details.translatesAutoresizingMaskIntoConstraints = false
        viewport.wantsLayer = true
        viewport.layer?.masksToBounds = true
        viewport.addSubview(details)
        addSubview(content)
        for view in content.arrangedSubviews { stretch(view, in: content) }
        detailHeight = viewport.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            details.leadingAnchor.constraint(equalTo: viewport.leadingAnchor),
            details.trailingAnchor.constraint(equalTo: viewport.trailingAnchor),
            details.topAnchor.constraint(equalTo: viewport.topAnchor),
            detailHeight
        ])
        details.alphaValue = 0
        viewport.isHidden = true
        viewport.setAccessibilityHidden(true)
    }

    required init?(coder: NSCoder) { nil }

    func setSelected(_ selected: Bool, animated: Bool, enabled: Bool) {
        let changed = isOpen != selected
        isOpen = selected
        titleButton.isEnabled = enabled
        titleButton.symbol = selected ? "checkmark.square.fill" : "square"
        titleButton.setAccessibilityValue(selected ? "Selected" : "")
        if selected { viewport.isHidden = false }
        viewport.setAccessibilityHidden(!selected)
        let width = bounds.width > 10 ? bounds.width : max(330, superview?.bounds.width ?? 430)
        lastMeasuredWidth = width
        let height = selected ? expandedHeight(for: width) : 0
        func apply() {
            detailHeight.constant = height
            details.animator().alphaValue = selected ? 1 : 0
            superview?.layoutSubtreeIfNeeded()
        }
        if changed && animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                apply()
            }, completionHandler: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, !self.isOpen else { return }
                    self.viewport.isHidden = true
                }
            })
        } else {
            detailHeight.constant = height
            details.alphaValue = selected ? 1 : 0
            viewport.isHidden = !selected
        }
        refreshSurface(animated: animated)
    }

    override func layout() {
        super.layout()
        if isOpen, bounds.width > 10, abs(bounds.width - lastMeasuredWidth) > 2 {
            lastMeasuredWidth = bounds.width
            detailHeight.constant = expandedHeight(for: bounds.width)
        }
    }

    private func expandedHeight(for width: CGFloat) -> CGFloat {
        let limit = NSSize(width: max(42, width - 26), height: 1000)
        let description = (details.arrangedSubviews.first as? NSTextField)?.sizeThatFits(limit).height ?? 19
        let diagram = max(27, details.arrangedSubviews[1].fittingSize.height)
        let extra = (details.arrangedSubviews.dropFirst(2).first as? NSTextField)?.sizeThatFits(limit).height
        return ceil(description + diagram + 18 + (extra.map { $0 + 7 } ?? 0))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let observedClip { center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip) }
        observedClip = window == nil ? nil : enclosingScrollView?.contentView
        if let observedClip {
            observedClip.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(updateHover), name: NSView.boundsDidChangeNotification, object: observedClip)
        }
        updateHover()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    @objc private func updateHover() {
        let inside = window.map { $0.isKeyWindow && visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        guard inside != hovered else { return }
        hovered = inside
        refreshSurface(animated: true)
    }

    private func refreshSurface(animated: Bool) {
        guard let layer else { return }
        let base = hovered ? Palette.neutral(0.135, 0.925) : isOpen ? Palette.panel : Palette.canvas
        layerColor(layer, key: "backgroundColor", to: base.cgColor, animated: animated)
        layerColor(layer, key: "borderColor", to: Palette.edge.withAlphaComponent(isOpen || hovered ? 0.62 : 0).cgColor, animated: animated)
    }
}

@MainActor
final class IdeologyMap: NSView {
    private var origin = CGPoint(x: 0.5, y: 0.5)
    private var destination = CGPoint(x: 0.5, y: 0.5)
    private var started = ProcessInfo.processInfo.systemUptime
    private var ticker: Timer?
    private var caption = ""
    private let duration = 0.62

    func select(_ preset: Preset, animated: Bool = true) {
        let now = ProcessInfo.processInfo.systemUptime
        let target = CGPoint(x: (preset.economicPosition + 10) / 20, y: (preset.authorityPosition + 10) / 20)
        origin = !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? target : point(at: now)
        destination = target
        started = now
        caption = preset.name
        setAccessibilityLabel("Ideology compass, " + preset.name)
        NSAccessibility.post(element: self, notification: .valueChanged)
        needsDisplay = true
    }

    private func point(at time: Double) -> CGPoint {
        let progress = 1 - pow(1 - min(1, max(0, (time - started) / duration)), 3)
        let dx = destination.x - origin.x
        let dy = destination.y - origin.y
        let curve = sin(progress * .pi) * 0.12
        return CGPoint(x: origin.x + dx * progress - dy * curve, y: origin.y + dy * progress + dx * curve)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.invalidate()
        guard window != nil else { return }
        ticker = Timer(timeInterval: 1 / 48, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
    }

    @objc private func refresh() {
        if ProcessInfo.processInfo.systemUptime - started < duration + 0.12 { needsDisplay = true }
    }

    override func draw(_ dirtyRect: CGRect) {
        let side = min(bounds.height - 44, bounds.width - 130)
        guard side > 20 else { return }
        let area = CGRect(x: bounds.midX - side / 2, y: 22, width: side, height: side)
        // Political Compass quadrants ordered top left, top right, bottom left, bottom right.
        let colors = Palette.isLight ? [
            NSColor(srgbRed: 0.96, green: 0.76, blue: 0.75, alpha: 1),
            NSColor(srgbRed: 0.74, green: 0.86, blue: 0.98, alpha: 1),
            NSColor(srgbRed: 0.76, green: 0.90, blue: 0.79, alpha: 1),
            NSColor(srgbRed: 0.96, green: 0.90, blue: 0.70, alpha: 1)
        ] : [
            NSColor(srgbRed: 0.40, green: 0.21, blue: 0.22, alpha: 1),
            NSColor(srgbRed: 0.17, green: 0.29, blue: 0.43, alpha: 1),
            NSColor(srgbRed: 0.17, green: 0.33, blue: 0.24, alpha: 1),
            NSColor(srgbRed: 0.35, green: 0.31, blue: 0.17, alpha: 1)
        ]
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: area, xRadius: 10, yRadius: 10).addClip()
        for (index, color) in colors.enumerated() {
            color.setFill()
            NSBezierPath(rect: CGRect(x: index % 2 == 0 ? area.minX : area.midX,
                                      y: index < 2 ? area.midY : area.minY, width: side / 2, height: side / 2)).fill()
        }
        let grid = NSBezierPath()
        for index in 1..<8 where index != 4 {
            let v = side * CGFloat(index) / 8
            grid.move(to: CGPoint(x: area.minX + v, y: area.minY))
            grid.line(to: CGPoint(x: area.minX + v, y: area.maxY))
            grid.move(to: CGPoint(x: area.minX, y: area.minY + v))
            grid.line(to: CGPoint(x: area.maxX, y: area.minY + v))
        }
        Palette.ink.withAlphaComponent(0.095).setStroke()
        grid.stroke()
        let axes = NSBezierPath()
        axes.move(to: CGPoint(x: area.minX, y: area.midY))
        axes.line(to: CGPoint(x: area.maxX, y: area.midY))
        axes.move(to: CGPoint(x: area.midX, y: area.minY))
        axes.line(to: CGPoint(x: area.midX, y: area.maxY))
        Palette.ink.withAlphaComponent(0.31).setStroke()
        axes.stroke()

        let now = ProcessInfo.processInfo.systemUptime
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func map(_ value: CGPoint) -> CGPoint {
            CGPoint(x: area.minX + side * value.x, y: area.minY + side * value.y)
        }
        if !reduce && now - started < duration && origin != destination {
            for index in (1...7).reversed() {
                let trail = map(point(at: now - Double(index) * 0.018))
                let radius = 4.0 - Double(index) * 0.33
                Palette.ink.withAlphaComponent(0.34 - Double(index) * 0.036).setFill()
                NSBezierPath(ovalIn: CGRect(x: trail.x - radius, y: trail.y - radius, width: radius * 2, height: radius * 2)).fill()
            }
        }
        let marker = map(point(at: now))
        let pulse = reduce || origin == destination ? 0 : max(0, 1 - abs((now - started) - 0.36) / 0.36)
        let halo = 10 + pulse * 8
        Palette.ink.withAlphaComponent(0.20 + pulse * 0.12).setFill()
        NSBezierPath(ovalIn: CGRect(x: marker.x - halo, y: marker.y - halo, width: halo * 2, height: halo * 2)).fill()
        Palette.ink.setFill()
        NSBezierPath(ovalIn: CGRect(x: marker.x - 4.5, y: marker.y - 4.5, width: 9, height: 9)).fill()
        NSGraphicsContext.restoreGraphicsState()

        func label(_ title: String, x: CGFloat, y: CGFloat) {
            let text = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Palette.muted
            ])
            text.draw(at: CGPoint(x: x - text.size().width / 2, y: y))
        }
        label("Strictness", x: area.midX, y: area.maxY + 5)
        label("Freedom", x: area.midX, y: 4)
        label("Equality", x: area.minX - 34, y: area.midY - 5)
        label("Hierarchy", x: area.maxX + 37, y: area.midY - 5)
    }
}
