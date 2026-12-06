import AppKit
import RepublicCore

@MainActor
enum Palette {
    static var isLight = false

    static var canvas: NSColor { neutral(0.055, 0.975) }
    static var sidebar: NSColor { neutral(0.085, 0.935) }
    static var panel: NSColor { neutral(0.105, 0.955) }
    static var field: NSColor { neutral(0.145, 0.91) }
    static var ink: NSColor { neutral(0.965, 0.095) }
    static var muted: NSColor { neutral(0.67, 0.39) }
    static var edge: NSColor { neutral(0.24, 0.79) }
    static var accent: NSColor { ink }
    static var onAccent: NSColor { neutral(0.085, 0.975) }
    static var danger: NSColor {
        isLight ? NSColor(srgbRed: 0.70, green: 0.17, blue: 0.20, alpha: 1)
                : NSColor(srgbRed: 1, green: 0.55, blue: 0.6, alpha: 1)
    }

    static func neutral(_ dark: CGFloat, _ light: CGFloat) -> NSColor {
        NSColor(white: isLight ? light : dark, alpha: 1)
    }

    static func toneName(_ tint: Tint) -> String {
        switch tint {
        case .blue: "Pewter"
        case .green: "Chalk"
        case .purple: "Pearl"
        case .gold: "Frost"
        case .pink: "Silver"
        case .lilac: "Platinum"
        case .sky: "Ash"
        case .mint: "Graphite"
        }
    }

    static func color(_ tint: Tint) -> NSColor {
        let levels: [CGFloat] = [0.71, 0.94, 0.83, 0.90, 0.76, 0.87, 0.79, 0.69]
        return NSColor(white: levels[Tint.allCases.firstIndex(of: tint) ?? 0], alpha: 1)
    }

    static func pastel(_ tint: Tint) -> NSColor {
        let colors: [Tint: (CGFloat, CGFloat, CGFloat)] = [
            .blue: (0.54, 0.71, 0.96), .green: (0.65, 0.84, 0.65),
            .purple: (0.86, 0.70, 0.91), .gold: (0.96, 0.78, 0.47),
            .pink: (0.95, 0.62, 0.69), .lilac: (0.92, 0.72, 0.80),
            .sky: (0.64, 0.80, 0.91), .mint: (0.58, 0.83, 0.77)
        ]
        let color = colors[tint] ?? (0.8, 0.8, 0.8)
        return NSColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1)
    }

    static func surface(_ view: NSView, color: NSColor, radius: CGFloat, border: Bool = false) {
        view.wantsLayer = true
        view.layer?.backgroundColor = color.cgColor
        view.layer?.cornerRadius = radius
        if border {
            view.layer?.borderWidth = 1
            view.layer?.borderColor = edge.cgColor
        }
    }
}

@MainActor
final class MascotMotion {
    enum Gesture: CaseIterable { case hop, stretch, lean, settle }

    struct Pose {
        var offset = CGPoint.zero
        var width = 1.0
        var height = 1.0
        var tilt = 0.0
    }

    private struct Event {
        let agent: UUID
        let gesture: Gesture
        let started: Double
        let direction: Double
    }

    private var next = ProcessInfo.processInfo.systemUptime + Double.random(in: 13...22)
    private var lastMove: [UUID: Double] = [:]
    private var lastGesture: Gesture?
    private var event: Event?

    func poses(at time: Double, visible: [UUID], excluding: UUID?) -> [UUID: Pose] {
        let duration = 1.24
        if let event, time - event.started >= duration { self.event = nil }
        if event == nil, time >= next {
            let eligible = visible.filter { $0 != excluding && time - (lastMove[$0] ?? -.infinity) > 31 }
            if let agent = eligible.randomElement(),
               let gesture = Gesture.allCases.filter({ $0 != lastGesture }).randomElement() {
                let direction = Bool.random() ? 1.0 : -1.0
                event = Event(agent: agent, gesture: gesture, started: time, direction: direction)
                lastMove[agent] = time
                lastGesture = gesture
                next = time + duration + Double.random(in: 15...27)
            } else {
                next = time + 4
            }
        }
        guard let event, visible.contains(event.agent) else { return [:] }
        let progress = min(1.0, max(0, (time - event.started) / duration))
        let pulse = pow(sin(progress * .pi), 2)
        var pose = Pose()
        switch event.gesture {
        case .hop:
            pose.offset.y = -10 * pulse
            pose.width = 1 - pulse * 0.1
            pose.height = 1 + pulse * 0.14
        case .stretch:
            pose.offset.y = -4 * pulse
            pose.width = 1 + pulse * 0.22
            pose.height = 1 - pulse * 0.12
        case .lean:
            pose.tilt = event.direction * 12 * pulse
            pose.offset.x = event.direction * 6 * pulse
        case .settle:
            pose.offset.y = 4 * pulse
            pose.width = 1 + pulse * 0.13
            pose.height = 1 - pulse * 0.19
        }
        return [event.agent: pose]
    }
}

@MainActor
final class MascotAttention {
    struct Target {
        let point: CGPoint
        let time: Double
    }

    private var pointer: Target?
    private var pointerWasPresent = false
    private var departures: [UUID: Double] = [:]
    private var idleSince: Double?

    func focus(pointer location: CGPoint?, caret: Target?, agents: [UUID], at now: Double)
        -> (point: CGPoint?, resting: Set<UUID>) {
        if let location, !pointerWasPresent || pointer.map({
            hypot($0.point.x - location.x, $0.point.y - location.y) > 0.75
        }) != false {
            pointer = Target(point: location, time: now)
        }
        pointerWasPresent = location != nil

        let pointerTime = pointer?.time ?? -.infinity
        let target: Target?
        if let caret, caret.time > pointerTime, now - pointerTime > 0.65 {
            target = caret
        } else {
            target = pointer
        }
        guard let target else { return (nil, []) }
        let idle = now - target.time
        guard idle >= 3 else {
            idleSince = nil
            return (target.point, [])
        }
        if idleSince != target.time || departures.count != agents.count || agents.contains(where: { departures[$0] == nil }) {
            idleSince = target.time
            let step = min(0.55, 2.2 / Double(max(1, agents.count - 1)))
            departures = Dictionary(uniqueKeysWithValues: agents.shuffled().enumerated().map { index, id in
                (id, 3 + Double(index) * step + Double.random(in: 0...min(0.3, step * 0.65)))
            })
        }
        let resting = agents.filter { idle >= (departures[$0] ?? 3) }
        return (target.point, Set(resting))
    }
}

@MainActor
final class MascotView: NSView {
    var agents: [Agent] = [] {
        didSet { if watchLayout { updateAccessibilityTargets() } }
    }
    var associations: [Association] = []
    var onAssociation: ((UUID) -> Void)?
    var speaking: UUID?
    var onSelect: ((Agent) -> Void)?
    var showsNames = true
    var clusters = false
    var motion: MascotMotion?
    var pansWithVerticalScroll = false
    weak var gazeInput: ComposerText?
    var passesPointerThrough = false
    var attention = MascotAttention()
    var watchLayout = false {
        didSet { updateAccessibilityTargets() }
    }
    var colored = false
    var showsGreeting = true
    var portraitSize: CGFloat?
    var overviewLayout = false
    private var hovered: UUID?
    private var greeting: UUID?
    private var greetingOpacity = 0.0
    private var greetingLine = ""
    private var pressed: UUID?
    private var pressTime = 0.0
    private var nodTime = -Double.infinity
    private var ticker: Timer?
    private var pan = CGPoint.zero
    private var displayedPan = CGPoint.zero
    private var zoom: CGFloat = 1
    private var displayedZoom: CGFloat = 1
    private var lastMouseDown: CGPoint?
    private var didDrag = false
    private var associationPaths: [UUID: CGPath] = [:]
    private var associationHighlight: [UUID: Double] = [:]
    private var positions: [UUID: CGPoint] = [:]
    private var sizes: [UUID: CGFloat] = [:]
    private var gazes: [UUID: CGPoint] = [:]
    private var scales: [UUID: CGFloat] = [:]
    private var keyboardSelection: Int?
    private var accessibilityTargets: [UUID: MascotAccessibilityElement] = [:]
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { watchLayout }

    override func hitTest(_ point: NSPoint) -> NSView? {
        passesPointerThrough ? nil : super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.invalidate()
        guard window != nil else { return }
        ticker = Timer(timeInterval: overviewLayout ? 1 / 24 : 1 / 48, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
    }

    @objc private func refresh() {
        if window?.occlusionState.contains(.visible) == true && !visibleRect.isEmpty { needsDisplay = true }
    }

    func nod() {
        nodTime = ProcessInfo.processInfo.systemUptime
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        lastMouseDown = convert(event.locationInWindow, from: nil)
        didDrag = false
        if watchLayout { window?.makeFirstResponder(self) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard clusters || watchLayout, let start = lastMouseDown else { return }
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - start.x, point.y - start.y) > 4 { didDrag = true }
        guard didDrag else { return }
        pan.x += event.deltaX
        pan.y += event.deltaY
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !didDrag {
            if let agent = agent(at: point) { activate(agent) }
            else if let id = association(at: point) { onAssociation?(id) }
        }
        lastMouseDown = nil
    }

    override func scrollWheel(with event: NSEvent) {
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        let canvasGesture = pansWithVerticalScroll || horizontal || event.modifierFlags.contains(.option)
        guard watchLayout && agents.count > 1 && canvasGesture || clusters && horizontal else {
            super.scrollWheel(with: event)
            return
        }
        if event.modifierFlags.contains(.option), watchLayout {
            zoom = min(1.65, max(0.65, zoom + event.scrollingDeltaY * 0.018))
        } else {
            pan.x += event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
        }
    }

    override func magnify(with event: NSEvent) {
        if watchLayout { zoom = min(1.65, max(0.65, zoom * (1 + event.magnification))) }
        else { super.magnify(with: event) }
    }

    override func keyDown(with event: NSEvent) {
        guard watchLayout, !agents.isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 123, 126:
            keyboardSelection = ((keyboardSelection ?? 1) + agents.count - 1) % agents.count
        case 124, 125:
            keyboardSelection = ((keyboardSelection ?? -1) + 1) % agents.count
        case 36, 76:
            if let keyboardSelection { activate(agents[keyboardSelection]) }
        default: super.keyDown(with: event)
        }
        setAccessibilityLabel(keyboardSelection.map { agents[$0].name } ?? "Agent field")
    }

    private func activate(_ agent: Agent) {
        pressed = agent.id
        pressTime = ProcessInfo.processInfo.systemUptime
        onSelect?(agent)
    }

    private func updateAccessibilityTargets() {
        accessibilityTargets.removeAll()
        keyboardSelection = nil
        guard watchLayout else { return }
        let children = agents.map { agent in
            let element = MascotAccessibilityElement { [weak self] in self?.activate(agent) }
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.button)
            element.setAccessibilityEnabled(true)
            element.setAccessibilityLabel(agent.name)
            accessibilityTargets[agent.id] = element
            return element
        }
        setAccessibilityChildren(children)
    }

    private func agent(at point: CGPoint) -> Agent? {
        guard visibleRect.contains(point) else { return nil }
        return positions
            .compactMap { id, center -> (UUID, CGFloat)? in
                let distance = hypot(center.x - point.x, center.y - point.y)
                guard distance < (sizes[id] ?? 58) * 0.55 else { return nil }
                return (id, distance)
            }
            .min { $0.1 < $1.1 }
            .flatMap { item in agents.first { $0.id == item.0 } }
    }

    private func association(at point: CGPoint) -> UUID? {
        guard onAssociation != nil, visibleRect.contains(point) else { return nil }
        return associations.first { group in
            associationPaths[group.id]?.copy(strokingWithWidth: 13, lineCap: .round, lineJoin: .round,
                                              miterLimit: 1).contains(point) == true
        }?.id
    }

    private func hexOffsets(count: Int, spacing: CGFloat) -> [CGPoint] {
        var offsets = [CGPoint.zero]
        var ring = 1
        while offsets.count < count {
            var next: [CGPoint] = []
            for q in -ring...ring {
                for r in -ring...ring where max(abs(q), abs(r), abs(q + r)) == ring {
                    next.append(CGPoint(x: spacing * (CGFloat(q) + CGFloat(r) * 0.5),
                                        y: spacing * CGFloat(r) * 0.866))
                }
            }
            next.sort { atan2($0.y, $0.x) < atan2($1.y, $1.x) }
            let filled = min(next.count, count - offsets.count)
            let first = filled < next.count ? 1 : 0
            for i in 0..<filled {
                offsets.append(next[(first + i * next.count / filled) % next.count])
            }
            ring += 1
        }
        return offsets
    }

    private func restingLayout(in area: CGRect, spacing: CGFloat) -> (centers: [CGPoint], spacing: CGFloat) {
        let offsets = hexOffsets(count: agents.count, spacing: 1)
        let xs = offsets.map(\.x)
        let ys = offsets.map(\.y)
        let minX = xs.min() ?? 0
        let maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0
        let maxY = ys.max() ?? 0
        let fitted = max(25, min(spacing, area.width / (maxX - minX + 1.15),
                                 (area.height - 18) / (maxY - minY + 1.12)))
        let center = CGPoint(x: area.midX - (minX + maxX) * fitted / 2,
                             y: area.midY - (minY + maxY) * fitted / 2)
        return (offsets.map { CGPoint(x: center.x + $0.x * fitted, y: center.y + $0.y * fitted) }, fitted)
    }

    private func overviewCells() -> [CGRect] {
        let area = bounds.insetBy(dx: min(3, bounds.width / 2), dy: min(3, bounds.height / 2))
        let count = agents.count
        var columns = 1
        var closest: CGFloat = 0
        for candidate in 1...max(1, count) {
            let rows = max(1, (count + candidate - 1) / candidate)
            let fitted = min(area.width / CGFloat(candidate), area.height / CGFloat(rows))
            if fitted > closest {
                columns = candidate
                closest = fitted
            }
        }
        let rows = max(1, (count + columns - 1) / columns)
        let height = area.height / CGFloat(rows)
        return agents.indices.map { index in
            let row = index / columns
            let members = min(columns, count - row * columns)
            let width = area.width / CGFloat(members)
            let rect = CGRect(x: area.minX + CGFloat(index % columns) * width, y: area.minY + CGFloat(row) * height,
                              width: width, height: height)
            return rect.insetBy(dx: min(2, width / 2), dy: min(2, height / 2))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !agents.isEmpty else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = ProcessInfo.processInfo.systemUptime
        let welcome = !showsNames && portraitSize == nil
        let mouseInWindow: CGPoint? = window.flatMap { window in
            guard !overviewLayout, window.isKeyWindow, NSApp.isActive, let content = window.contentView else { return nil }
            let pointer = window.mouseLocationOutsideOfEventStream
            return content.bounds.contains(content.convert(pointer, from: nil)) ? pointer : nil
        }
        let cursor = mouseInWindow.map { convert($0, from: nil) }
        let focus = attention.focus(pointer: mouseInWindow, caret: gazeInput?.focusedCaret,
                                    agents: agents.map(\.id), at: now)
        let gazeTarget = focus.point.map { convert($0, from: nil) }
        let hoveringArea = mouseInWindow.flatMap { pointer -> CGPoint? in
            guard let root = window?.contentView else { return nil }
            let hit = root.hitTest(root.superview?.convert(pointer, from: nil) ?? pointer)
            return hit === self ? cursor : nil
        }
        let blend: CGFloat = reduce ? 1 : 0.22
        let area = bounds.insetBy(dx: 22, dy: 16)
        let columns = max(1, min(agents.count, clusters ? max(2, Int(bounds.width / 94)) : agents.count))
        let rows = Int(ceil(Double(agents.count) / Double(columns)))
        let spacing = welcome ? min(99, bounds.width / 3.2) : min(96, max(72, area.width / 5.2))
        let resting = watchLayout ? restingLayout(in: area, spacing: spacing) : (centers: [], spacing: spacing)
        let maxX = resting.centers.map { abs($0.x - area.midX) }.max() ?? 0
        let maxY = resting.centers.map { abs($0.y - area.midY) }.max() ?? 0
        if watchLayout {
            let limitX = max(38, area.width * 0.48 - 30 + maxX * zoom * 0.40)
            let limitY = max(32, area.height * 0.46 - 30 + maxY * zoom * 0.44)
            pan.x = min(limitX, max(-limitX, pan.x))
            pan.y = min(limitY, max(-limitY, pan.y))
        } else if clusters {
            pan.x = min(60, max(-60, pan.x))
            pan.y = min(0, max(-max(0, CGFloat(rows) * 88 - bounds.height + 24), pan.y))
        }
        displayedPan.x += (pan.x - displayedPan.x) * blend
        displayedPan.y += (pan.y - displayedPan.y) * blend
        displayedZoom += (zoom - displayedZoom) * blend

        let visibleAgents = agents.filter { agent in
            guard let point = positions[agent.id] else { return true }
            return visibleRect.insetBy(dx: 16, dy: 16).contains(point)
        }.map(\.id)
        let poses = !reduce && lastMouseDown == nil
            ? motion?.poses(at: now, visible: visibleAgents, excluding: portraitSize == nil ? hovered : nil) ?? [:]
            : [:]
        let cells = overviewLayout ? overviewCells() : []
        positions.removeAll(keepingCapacity: true)
        sizes.removeAll(keepingCapacity: true)
        for (index, agent) in agents.enumerated() {
            let size: CGFloat
            var point: CGPoint
            if watchLayout {
                let home = resting.centers[index]
                point = CGPoint(x: area.midX + (home.x - area.midX) * displayedZoom + displayedPan.x,
                                y: area.midY + (home.y - area.midY) * displayedZoom + displayedPan.y)
                let radial = hypot((point.x - area.midX) / max(area.width * 0.62, 1),
                                   (point.y - area.midY) / max(area.height * 0.65, 1))
                size = min(98, resting.spacing * 0.73 * displayedZoom) * (1.12 - min(0.38, radial * 0.33))
            } else if overviewLayout {
                let cell = cells[index]
                point = CGPoint(x: cell.midX, y: cell.midY)
                size = min(cell.width, cell.height) * 0.82
            } else if let portraitSize {
                size = portraitSize
                point = CGPoint(x: bounds.midX, y: bounds.midY)
            } else {
                let row = index / columns
                let count = min(columns, agents.count - row * columns)
                let rowHeight: CGFloat = clusters ? 88 : 70
                size = welcome ? spacing + 3 : min(68, bounds.width / CGFloat(columns) * 0.72)
                point = CGPoint(x: bounds.midX + (CGFloat(index % columns) - CGFloat(count - 1) / 2) * spacing + displayedPan.x,
                                y: max(size / 2 + 11, (bounds.height - CGFloat(rows - 1) * rowHeight) / 2 - (showsNames ? 12 : 0))
                                   + CGFloat(row) * rowHeight + displayedPan.y)
                if welcome, index == 1 { point.y -= 15 }
            }
            let joinedNod = min(1, max(0, (now - nodTime - Double(index % 3) * 0.035) / 0.39))
            let nod = reduce || joinedNod == 1 ? 0 : sin(joinedNod * .pi) * min(11, size * 0.12)
            let bob = reduce || portraitSize != nil ? 0 : sin(now * 0.81 + Double(index) * 1.31) * 0.75
            let offset = poses[agent.id]?.offset ?? .zero
            point.y += bob + nod + offset.y
            point.x += offset.x
            positions[agent.id] = point
            sizes[agent.id] = overviewLayout ? size : max(22, size - nod * 0.45)
            if let target = accessibilityTargets[agent.id], let window {
                let frame = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
                target.setAccessibilityFrame(window.convertToScreen(convert(frame, to: nil)))
            }
        }
        hovered = didDrag && lastMouseDown != nil ? nil : hoveringArea.flatMap(agent(at:))?.id

        associationPaths.removeAll(keepingCapacity: true)
        let hoveredAssociation = hoveringArea.flatMap { point -> UUID? in
            guard hovered == nil else { return nil }
            return associations.first { group in
                let centers = group.members.compactMap { positions[$0] }
                return zip(centers, centers.dropFirst()).contains { from, to in
                    link(from: from, to: to).copy(strokingWithWidth: 13, lineCap: .round, lineJoin: .round,
                                                  miterLimit: 1).contains(point)
                }
            }?.id
        }
        for association in associations {
            let points = association.members.compactMap { positions[$0] }
            guard points.count > 1, let first = points.first, let last = points.last else { continue }
            let active = hoveredAssociation == association.id || hovered.map { association.members.contains($0) } == true
            let path = CGMutablePath()
            for pair in zip(points, points.dropFirst()) { path.addPath(link(from: pair.0, to: pair.1)) }
            associationPaths[association.id] = path
            let old = associationHighlight[association.id] ?? 0
            let mix = old + ((active ? 1.0 : 0.0) - old) * blend
            associationHighlight[association.id] = mix
            if let context = NSGraphicsContext.current?.cgContext {
                context.setStrokeColor(Palette.accent.withAlphaComponent(0.17 + mix * 0.72).cgColor)
                context.setLineWidth(1 + mix * 0.8)
                context.addPath(path)
                context.strokePath()
            }
            if mix > 0.08 {
                drawText(association.name, at: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2 - 45),
                         size: 12, opacity: mix)
            }
        }

        for (index, agent) in agents.enumerated() {
            guard let point = positions[agent.id], let size = sizes[agent.id] else { continue }
            if overviewLayout && size > 9 {
                Palette.ink.withAlphaComponent(Palette.isLight ? 0.047 : 0.066).setFill()
                NSBezierPath(roundedRect: cells[index], xRadius: 8, yRadius: 8).fill()
            }
            guard size > 1 else { continue }
            let focusPoint = overviewLayout || focus.resting.contains(agent.id) ? nil : gazeTarget
            let eyeBlend: CGFloat = reduce ? 1 : focusPoint == nil ? 0.075 : 0.17
            let dx = (focusPoint?.x ?? point.x) - point.x
            let dy = (focusPoint?.y ?? point.y) - point.y
            let distance = max(125, hypot(dx, dy))
            let desired = CGPoint(x: dx / distance * size * 0.12, y: dy / distance * size * 0.092)
            let prior = gazes[agent.id] ?? .zero
            let gaze = CGPoint(x: prior.x + (desired.x - prior.x) * eyeBlend, y: prior.y + (desired.y - prior.y) * eyeBlend)
            gazes[agent.id] = gaze
            let blinkPhase = (now + Double(index) * 1.47 + size * 0.05).truncatingRemainder(dividingBy: 6.4 + Double(index % 5) * 0.55)
            let blink = !reduce && blinkPhase < 0.18 ? max(0.10, abs(blinkPhase - 0.09) / 0.09) : 1
            let selected = pressed == agent.id && now - pressTime < 0.35
            let lift = selected && !reduce ? sin((now - pressTime) / 0.35 * .pi) * 0.13 : 0
            let target: CGFloat = hovered == agent.id || keyboardSelection == index ? 1.13 : 1
            let last = scales[agent.id] ?? 1
            let scale = last + (target - last) * blend
            scales[agent.id] = scale
            if keyboardSelection == index {
                Palette.ink.withAlphaComponent(0.45).setStroke()
                NSBezierPath(ovalIn: NSRect(x: point.x - size * 0.66, y: point.y - size * 0.66, width: size * 1.32, height: size * 1.32)).stroke()
            }
            if let pose = poses[agent.id] {
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: point.x, yBy: point.y)
                transform.rotate(byDegrees: pose.tilt)
                transform.scaleX(by: pose.width, yBy: pose.height)
                transform.concat()
                Self.drawMascot(agent.mascot, at: .zero, size: size * (scale + lift), gaze: gaze, blink: blink, colored: colored)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                Self.drawMascot(agent.mascot, at: point, size: size * (scale + lift), gaze: gaze, blink: blink, colored: colored)
            }
            if showsNames {
                drawText(agent.name, at: CGPoint(x: point.x, y: point.y + size / 2 + 5), size: watchLayout ? 11 : 12,
                         opacity: hovered == agent.id ? 1 : 0.70)
            }
        }

        if hovered != greeting, greetingOpacity < 0.1 {
            greeting = hovered
            if let agent = agents.first(where: { $0.id == hovered }) {
                let greetings = [
                    "What are we making?", "What’s the plan?", "At your keyboard.", "Good to see you.",
                    "I’m listening.", "Got a thought to share?", agent.name + " reporting in."
                ]
                greetingLine = greetings.filter { $0 != greetingLine }.randomElement() ?? greetings[0]
            }
        }
        let goal = hovered != nil && hovered == greeting ? 1.0 : 0.0
        greetingOpacity += (goal - greetingOpacity) * blend
        if showsGreeting, showsNames, greetingOpacity > 0.03, let greeting,
           let point = positions[greeting] {
            let caption = speaking == greeting ? "Speaking…" : greetingLine
            let width = min(bounds.width - 8, CGFloat(caption.count) * 6.8 + 22)
            let y = point.y - (sizes[greeting] ?? 60) * 0.6 - 24 - greetingOpacity * 4
            let bubble = NSRect(x: min(max(4, point.x - width / 2), bounds.width - width - 4),
                                y: max(2, y), width: width, height: 23)
            Palette.field.withAlphaComponent(greetingOpacity).setFill()
            NSBezierPath(roundedRect: bubble, xRadius: 10, yRadius: 10).fill()
            drawText(caption, at: CGPoint(x: bubble.midX, y: bubble.minY + 4), size: 12, opacity: greetingOpacity)
        }
    }

    private func link(from: CGPoint, to: CGPoint) -> CGPath {
        let path = CGMutablePath()
        let midY = (from.y + to.y) / 2 - 20
        path.move(to: from)
        path.addCurve(to: to, control1: CGPoint(x: from.x, y: midY), control2: CGPoint(x: to.x, y: midY))
        return path
    }

    private func drawText(_ text: String, at point: CGPoint, size: CGFloat, opacity: CGFloat = 1) {
        let value = NSAttributedString(string: text, attributes: [
            .foregroundColor: Palette.ink.withAlphaComponent(opacity), .font: NSFont.systemFont(ofSize: size, weight: .medium)
        ])
        value.draw(at: CGPoint(x: point.x - value.size().width / 2, y: point.y))
    }

    static func drawMascot(_ mascot: Mascot, at p: CGPoint, size: CGFloat, gaze: CGPoint, blink: CGFloat, colored: Bool = false) {
        let rect = NSRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
        let color = colored ? Palette.pastel(mascot.tint) : Palette.color(mascot.tint)
        var eyeSilhouette: NSBezierPath?
        switch mascot.shape {
        case .circle, .square:
            let path = mascot.shape == .circle ? NSBezierPath(ovalIn: rect) : NSBezierPath(roundedRect: rect, xRadius: size * 0.20, yRadius: size * 0.20)
            color.setFill()
            path.fill()
        case .bloom, .cloud:
            let lobes = mascot.shape == .bloom ? 5 : 4
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: size * 0.15, dy: size * 0.15)).fill()
            for i in 0..<lobes {
                let theta = Double(i) * Double.pi * 2 / Double(lobes) - 0.8
                let diameter = size * (mascot.shape == .bloom ? 0.54 : 0.60)
                let dx = cos(theta) * size * 0.23
                let dy = sin(theta) * size * (mascot.shape == .bloom ? 0.23 : 0.17)
                NSBezierPath(ovalIn: NSRect(x: p.x + dx - diameter / 2, y: p.y + dy - diameter / 2,
                                            width: diameter, height: diameter)).fill()
            }
        case .spark:
            let path = NSBezierPath()
            path.move(to: CGPoint(x: p.x, y: rect.minY))
            let corners = [CGPoint(x: rect.maxX, y: p.y), CGPoint(x: p.x, y: rect.maxY),
                           CGPoint(x: rect.minX, y: p.y), CGPoint(x: p.x, y: rect.minY)]
            let inward = [CGPoint(x: p.x + size * 0.09, y: p.y - size * 0.09), CGPoint(x: p.x + size * 0.09, y: p.y + size * 0.09),
                          CGPoint(x: p.x - size * 0.09, y: p.y + size * 0.09), CGPoint(x: p.x - size * 0.09, y: p.y - size * 0.09)]
            for (end, control) in zip(corners, inward) { path.curve(to: end, controlPoint1: control, controlPoint2: control) }
            path.close()
            color.setFill()
            path.fill()
            eyeSilhouette = path
        case .heart, .flame:
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: p.x + size * x, y: p.y + size * y)
            }
            let path = NSBezierPath()
            if mascot.shape == .heart {
                path.move(to: point(0, -0.21))
                path.curve(to: point(-0.49, -0.16), controlPoint1: point(-0.18, -0.48), controlPoint2: point(-0.49, -0.40))
                path.curve(to: point(0, 0.47), controlPoint1: point(-0.50, 0.13), controlPoint2: point(-0.19, 0.30))
                path.curve(to: point(0.49, -0.16), controlPoint1: point(0.19, 0.30), controlPoint2: point(0.50, 0.13))
                path.curve(to: point(0, -0.21), controlPoint1: point(0.49, -0.40), controlPoint2: point(0.18, -0.48))
            } else {
                path.move(to: point(-0.06, -0.49))
                path.curve(to: point(0.22, -0.01), controlPoint1: point(0.17, -0.35), controlPoint2: point(0.32, -0.19))
                path.curve(to: point(0.37, -0.20), controlPoint1: point(0.31, -0.04), controlPoint2: point(0.36, -0.13))
                path.curve(to: point(0.02, 0.47), controlPoint1: point(0.61, 0.19), controlPoint2: point(0.41, 0.47))
                path.curve(to: point(-0.39, -0.02), controlPoint1: point(-0.33, 0.47), controlPoint2: point(-0.51, 0.25))
                path.curve(to: point(-0.28, 0.10), controlPoint1: point(-0.35, 0.01), controlPoint2: point(-0.33, 0.08))
                path.curve(to: point(-0.06, -0.49), controlPoint1: point(-0.34, -0.14), controlPoint2: point(-0.08, -0.22))
            }
            path.close()
            color.setFill()
            path.fill()
            eyeSilhouette = path
        case .triangle, .burst, .hexagon:
            let count = mascot.shape == .triangle ? 3 : mascot.shape == .hexagon ? 6 : 20
            let path = NSBezierPath()
            for i in 0..<count {
                let angle = Double(i) * .pi * 2 / Double(count) - (mascot.shape == .hexagon ? 0 : .pi / 2)
                let radius = size * (mascot.shape == .burst && i % 2 == 1 ? 0.34 : 0.49)
                let point = CGPoint(x: p.x + cos(angle) * radius, y: p.y + sin(angle) * radius)
                if i == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            color.setFill()
            path.fill()
            color.setStroke()
            path.lineJoinStyle = .round
            path.lineWidth = size * 0.065
            path.stroke()
        }

        let eyeInk = NSColor(white: 0.075, alpha: 1)
        for direction in [-1.0, 1.0] {
            let width = size * 0.09
            let height = size * 0.17 * blink
            let center = p.x + direction * size * 0.105 + gaze.x
            let eye = NSBezierPath(ovalIn: NSRect(x: center - width / 2, y: p.y + gaze.y - height / 2,
                                                width: width, height: height))
            if let silhouette = eyeSilhouette {
                let outside = NSBezierPath(rect: rect.insetBy(dx: -size, dy: -size))
                outside.append(silhouette)
                outside.windingRule = .evenOdd
                NSGraphicsContext.saveGraphicsState()
                outside.addClip()
                let darkMode = !Palette.isLight
                (darkMode ? Palette.ink : eyeInk).setFill()
                (darkMode ? eyeInk : Palette.ink).setStroke()
                eye.lineWidth = max(0.8, size * 0.023)
                eye.stroke()
                eye.fill()
                NSGraphicsContext.restoreGraphicsState()

                NSGraphicsContext.saveGraphicsState()
                silhouette.addClip()
                eyeInk.setFill()
                eye.fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                eyeInk.setFill()
                eye.fill()
            }
        }
    }
}

@MainActor
private final class MascotAccessibilityElement: NSAccessibilityElement {
    nonisolated let press: @MainActor @Sendable () -> Void

    init(press: @escaping @MainActor @Sendable () -> Void) {
        self.press = press
        super.init()
    }

    nonisolated override func accessibilityPerformPress() -> Bool {
        let action = press
        Task { @MainActor in action() }
        return true
    }
}
