import AppKit
import RepublicCore

@MainActor
final class RepublicController: NSObject, NSSearchFieldDelegate, NSTouchBarDelegate {
    private enum Page { case welcome, mode, template, connections, roster, organization, preparing, workspace, settings, plugins, projects }
    private enum WorkspaceMode: String, CaseIterable, Codable {
        case work, play

        var choice: SetupChoice {
            switch self {
            case .work: .init(title: "Work", detail: "A space for team projects", symbol: "square.grid.2x2")
            case .play: .init(title: "Play", detail: "A society sandbox", symbol: "gamecontroller")
            }
        }
    }

    private enum SocietyTemplate: String, CaseIterable, Codable {
        case business, trading, code, content

        var choice: SetupChoice {
            switch self {
            case .business: .init(title: "Business & Market Analysis", detail: "Strategies, markets and competitors", symbol: "chart.bar.xaxis")
            case .trading: .init(title: "Trading & Alpha Research", detail: "Market signals and trading ideas", symbol: "chart.line.uptrend.xyaxis")
            case .code: .init(title: "Code & Engineering", detail: "Development, review and maintenance", symbol: "chevron.left.forwardslash.chevron.right")
            case .content: .init(title: "Content Creation & Strategy", detail: "Content ideas, audiences and distribution", symbol: "sparkles.rectangle.stack")
            }
        }
    }

    private struct SetupChoice {
        let title: String
        let detail: String
        let symbol: String
    }

    private struct SetupPreferences: Codable {
        var mode: WorkspaceMode = .work
        var template: SocietyTemplate?

        static func key(for id: UUID) -> String { "societySetup." + id.uuidString }

        static func load(for id: UUID) -> Self {
            guard let data = UserDefaults.standard.data(forKey: key(for: id)),
                  let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
            return value
        }

        func save(for id: UUID) {
            if let data = try? JSONEncoder().encode(self) {
                UserDefaults.standard.set(data, forKey: Self.key(for: id))
            }
        }
    }

    private enum SocietyPlugin: String, CaseIterable {
        case files, vision, ocr, search, fetch, mcp, playwright

        var title: String {
            switch self {
            case .files: "DeepSeek Files API"
            case .vision: "Flash Vision"
            case .ocr: "OCR API"
            case .search: "Search API"
            case .fetch: "Fetch API"
            case .mcp: "MCP Go SDK"
            case .playwright: "Playwright MCP"
            }
        }

        var detail: String {
            switch self {
            case .files: "Attach documents for agents to read."
            case .vision: "Analyze attached images or HTTPS image links."
            case .ocr: "Extract text from a scan or document into the chat draft."
            case .search: "Let agents search the web with DeepSeek."
            case .fetch: "Let agents read public web pages with DeepSeek."
            case .mcp:
                ProcessInfo.processInfo.environment["AGENT_REPUBLIC_MCP_URL"] != nil &&
                ProcessInfo.processInfo.environment["AGENT_REPUBLIC_MCP_TOOLS"] != nil
                    ? "Use the configured third-party MCP tools in group chat."
                    : "Requires a server URL and an allowed tool list."
            case .playwright: "Send an HTTPS link to let an agent browse. Start with /browse to allow clicks and typing."
            }
        }

        func isEnabled(in plugins: SocietyPlugins) -> Bool {
            self == .playwright ? plugins.playwright : plugins.features?.contains(rawValue) == true
        }

        func setEnabled(_ enabled: Bool, in plugins: inout SocietyPlugins) {
            if self == .playwright {
                plugins.playwright = enabled
            } else {
                var features = Set(plugins.features ?? [])
                if enabled { features.insert(rawValue) }
                else { features.remove(rawValue) }
                plugins.features = features.sorted()
            }
        }
    }

    private enum Theme: String, CaseIterable {
        case dark = "Dark", light = "Light", system = "System"

        static var saved: Self {
            if let value = UserDefaults.standard.string(forKey: "appearanceTheme"), let theme = Self(rawValue: value) { return theme }
            return UserDefaults.standard.bool(forKey: "lightTheme") ? .light : .dark
        }
    }

    private let window: NSWindow
    private let library: SQLiteLibrary
    private let engine: RepublicEngine
    private let core: EinoRuntime
    private var page: Page = .welcome
    private var societies: [Society] = []
    private var current: UUID?
    private var models: [String] = []
    private var draftAgents: [Agent] = []
    private var draftPreset: PresetID = .capitalism
    private var draftViews: [String] = []
    private var notice = ""
    private var busy = false
    private var recipient: UUID?
    private var stagedInput = ""
    private var filter = ""
    private var asksAI = false
    private var coloredMascots = UserDefaults.standard.object(forKey: "colorfulMascots") as? Bool ?? true
    private var theme = Theme.saved
    private var setupPrimary: ActionButton?
    private var sharedCredential: CredentialAvailability?
    private weak var credentialLabel: NSTextField?
    private var threadID: UUID?
    private var dashboardRoot: NSView?
    private var dashboardSidebar: NSView?
    private var dashboardDetail: NSView?
    private var sidebarWidthConstraint: NSLayoutConstraint?
    private var drawerWidthConstraint: NSLayoutConstraint?
    private var sidebarWidth = CGFloat(UserDefaults.standard.object(forKey: "sidebarWidth") as? Double ?? 196)
    private var drawerWidth = CGFloat(UserDefaults.standard.object(forKey: "drawerWidth") as? Double ?? 256)
    private var draftSetup = SetupPreferences()

    private var sidebarKey = ""
    private var navigationDirection: CGFloat = 1
    private var onboardingOrigin: Page = .welcome
    private let mascotMotion = MascotMotion()
    private let workspaceAttention = MascotAttention()
    private let directMessageAttention = MascotAttention()
    private lazy var directMessageMotion = MascotMotion()
    private var compactDrawer = false
    private var rosterPrompt = ""
    private var fitPrompt = ""
    private var draftName = ""
    private var previousMapPreset: PresetID?
    private var navigatingFromWelcome = false
    private var showConversation = false
    private var showsChats = false
    private enum SocietyTab: String, CaseIterable {
        case groups = "Groups", tasks = "Tasks", activity = "Activity", rules = "Rules"
    }
    private var showsSociety = false
    private var societyTab = SocietyTab.groups
    private var selectedAssociation: UUID?
    private var inspectedMessage: UUID?
    private var revealedMessage: UUID?
    private var liveTurn: Society?
    private var refocusComposer = false
    private var composerSelection: NSRange?
    private var editor: AgentEditor?
    private weak var connectionField: NSSecureTextField?
    private weak var connectionButton: ActionButton?
    private weak var connectionStatus: NSTextField?
    private weak var connectionKeySurface: NSView?
    private weak var societyNameField: NSTextField?
    private weak var searchResults: NSStackView?
    private var presetCards: [PresetID: PresetCard] = [:]
    private weak var ideologyMap: IdeologyMap?
    private var alarmTimer: Timer?

    private var active: Society? { societies.first { $0.id == current } }

    init(window: NSWindow) throws {
        self.window = window
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        guard let core = EinoRuntime.bundled() else { throw RepublicError.agentRuntime("The bundled core is missing.") }
        self.core = core
        engine = RepublicEngine(runtime: core)
        library = SQLiteLibrary(url: support.appendingPathComponent("Agent Republic/societies.sqlite"), runtime: core)
        super.init()
        applyTheme()
        window.contentMinSize = NSSize(width: 520, height: 375)
        window.setFrameAutosaveName("AgentRepublic.MainWindow")
        if !window.setFrameUsingName("AgentRepublic.MainWindow") { window.center() }
        compactDrawer = window.contentLayoutRect.width < 745
        NotificationCenter.default.addObserver(self, selector: #selector(windowResized),
                                               name: NSWindow.didResizeNotification, object: window)
        render()
        let engine = self.engine
        Task { [weak self] in
            let availability = await engine.credentialAvailability()
            guard let self, sharedCredential == nil else { return }
            sharedCredential = availability
            updateCredentialControls()
        }
        Task {
            do {
                societies = try await library.load()
                for index in societies.indices where societies[index].civic.outbox.contains(where: {
                    $0.status == .running || $0.status == .queued
                }) {
                    let recovered = try await library.update(societies[index].id) { $0.recoverOutgoingTurns() }
                    replaceSociety(recovered)
                }
                if page == .welcome, !navigatingFromWelcome { render() }
            } catch { showError(error) }
        }
        let timer = Timer(timeInterval: 25, target: self, selector: #selector(checkAlarms), userInfo: nil, repeats: true)
        alarmTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private var isSetup: Bool {
        [.mode, .template, .connections, .organization, .roster, .preparing, .projects].contains(page)
    }

    private func go(_ destination: Page) {
        let order: [Page] = [.welcome, .mode, .template, .connections, .organization, .roster, .preparing, .workspace]
        navigationDirection = (order.firstIndex(of: destination) ?? 7) >= (order.firstIndex(of: page) ?? 7) ? 1 : -1
        let changed = page != destination
        notice = ""
        page = destination
        render(animated: changed)
    }

    private func resetDashboard() {
        dashboardRoot = nil
        dashboardSidebar = nil
        dashboardDetail = nil
        sidebarWidthConstraint = nil
        drawerWidthConstraint = nil
        sidebarKey = ""
    }

    private func boundedSidebarWidth(_ proposed: CGFloat) -> CGFloat {
        min(max(154, proposed), min(306, window.contentLayoutRect.width - 320))
    }

    private func boundedDrawerWidth(_ proposed: CGFloat) -> CGFloat {
        let detail = window.contentLayoutRect.width - boundedSidebarWidth(sidebarWidth)
        return min(max(224, proposed), min(380, max(224, detail - (compactDrawer ? 30 : 380))))
    }

    @objc private func windowResized() {
        sidebarWidthConstraint?.constant = boundedSidebarWidth(sidebarWidth)
        let compact = window.contentLayoutRect.width < boundedSidebarWidth(sidebarWidth) + max(224, drawerWidth) + 390
        drawerWidthConstraint?.constant = boundedDrawerWidth(drawerWidth)
        guard compact != compactDrawer else { return }
        compactDrawer = compact
        if showsChats || showsSociety, page == .workspace, editor == nil {
            preserveChatDraft()
            render()
        }
    }

    private func resizeSidebar(by delta: CGFloat, finished: Bool) {
        guard let width = sidebarWidthConstraint else { return }
        if delta != 0 {
            sidebarWidth = boundedSidebarWidth(width.constant + delta)
            width.constant = sidebarWidth
            drawerWidthConstraint?.constant = boundedDrawerWidth(drawerWidth)
        }
        if finished {
            UserDefaults.standard.set(Double(sidebarWidth), forKey: "sidebarWidth")
            windowResized()
        }
    }

    private func resizeDrawer(by delta: CGFloat, finished: Bool) {
        guard let width = drawerWidthConstraint else { return }
        if delta != 0 {
            drawerWidth = boundedDrawerWidth(width.constant - delta)
            width.constant = drawerWidth
        }
        if finished { UserDefaults.standard.set(Double(drawerWidth), forKey: "drawerWidth") }
    }

    private func applyTheme() {
        switch theme {
        case .dark: window.appearance = NSAppearance(named: .darkAqua)
        case .light: window.appearance = NSAppearance(named: .aqua)
        case .system: window.appearance = nil
        }
        Palette.isLight = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        window.backgroundColor = Palette.canvas
    }

    private func systemAppearanceChanged(_ view: NSView) {
        guard theme == .system, window.contentView === view, !busy,
              (window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua) != Palette.isLight
        else { return }
        // Keep the text editor intact while it owns keyboard focus.
        if page == .connections || editor != nil { return }
        rememberDraft()
        applyTheme()
        resetDashboard()
        render()
    }

    private func newRoot() -> NSView {
        let size = window.contentView?.bounds.size ?? window.contentLayoutRect.size
        let view = ThemeHostView(frame: NSRect(origin: .zero, size: size))
        view.appearanceChanged = { [weak self, weak view] in
            if let view { self?.systemAppearanceChanged(view) }
        }
        view.autoresizingMask = [.width, .height]
        Palette.surface(view, color: Palette.canvas, radius: 0)
        return view
    }

    private func render(animated: Bool = false) {
        setupPrimary = nil
        if theme == .system { applyTheme() }
        presetCards.removeAll()
        defer {
            window.recalculateKeyViewLoop()
            updateTouchBar()
            if refocusComposer, chatInputAvailable, page == .workspace, editor == nil, let composerInput {
                refocusComposer = false
                window.makeFirstResponder(composerInput)
                if let selection = composerSelection, selection.location != NSNotFound,
                   NSMaxRange(selection) <= composerInput.string.utf16.count {
                    composerInput.setSelectedRange(selection)
                }
                composerSelection = nil
            }
        }
        if page == .workspace || page == .settings || page == .plugins {
            let root = dashboardRoot ?? newRoot()
            if window.contentView !== root {
                root.setFrameSize(window.contentView?.bounds.size ?? window.contentLayoutRect.size)
                window.contentView = root
            }
            dashboardRoot = root
            dashboard(in: root, animated: animated)
            return
        }

        let root = newRoot()
        window.contentView = root
        if let editor {
            let pane = NSView()
            place(pane, in: root)
            agentEditor(editor, in: pane)
            if animated { reveal(pane, duration: 0.26, offset: CGPoint(x: 28, y: 0)) }
            return
        }
        if page == .welcome {
            welcome(in: root)
            return
        }
        let content = column(spacing: 13)
        switch page {
        case .mode: modeSetup(in: content)
        case .template: templateSetup(in: content)
        case .connections: connections(in: content, onboarding: true)
        case .organization: organization(in: content)
        case .roster: roster(in: content)
        case .preparing: preparing(in: content)
        case .projects: projects(in: content)
        default: break
        }
        let pane = NSView()
        let footer = setupFooter()
        pane.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pane)
        root.addSubview(footer)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pane.topAnchor.constraint(equalTo: root.topAnchor),
            pane.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 62)
        ])

        if page == .connections || page == .preparing {
            place(content, in: pane, width: 410, verticallyCentered: true)
            content.topAnchor.constraint(greaterThanOrEqualTo: pane.topAnchor, constant: 8).isActive = true
            content.bottomAnchor.constraint(lessThanOrEqualTo: pane.bottomAnchor, constant: -8).isActive = true
        } else {
            let choosingSetup = page == .mode || page == .template
            let centered = choosingSetup || page == .organization || page == .roster
            let canvas = scroll(content, inset: choosingSetup ? 14 : page == .roster ? 15 : 17, centerWhenFits: centered)
            place(canvas, in: pane, width: page == .roster ? nil : choosingSetup ? 536 : page == .projects ? 480 : 724)
            if page == .organization, let map = ideologyMap {
                let preferred = map.heightAnchor.constraint(equalToConstant: 385)
                preferred.priority = .init(490)
                NSLayoutConstraint.activate([
                    map.heightAnchor.constraint(greaterThanOrEqualToConstant: 132),
                    map.heightAnchor.constraint(lessThanOrEqualTo: pane.heightAnchor, multiplier: 0.47),
                    preferred
                ])
            }
        }
        if animated {
            reveal(pane, duration: 0.28, offset: CGPoint(x: navigationDirection * 31, y: 0))
        }
    }

    private func setupFooter() -> NSView {
        let footer = NSView()
        Palette.surface(footer, color: Palette.canvas, radius: 0)
        let previous: Page?
        switch page {
        case .mode: previous = onboardingOrigin
        case .template: previous = .mode
        case .connections: previous = .template
        case .projects: previous = .welcome
        case .organization: previous = .connections
        case .roster: previous = .organization
        case .preparing: previous = notice.isEmpty ? nil : .roster
        default: previous = nil
        }
        if let previous {
            let back = ActionButton("Back", symbol: "chevron.left", height: 41) { [weak self] in
                guard let self, !busy else { return }
                if self.page == .mode && previous == .workspace {
                    self.stagedInput = self.drafts[self.draftKey] ?? ""
                }
                self.go(previous)
            }
            back.isEnabled = !busy
            positionEdge(back, in: footer, leading: true)
        }
        if let primary = setupPrimary { positionEdge(primary, in: footer, leading: false) }
        return footer
    }

    private func positionEdge(_ button: ActionButton, in root: NSView, leading: Bool) {
        button.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(button)
        NSLayoutConstraint.activate([
            leading ? button.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 17)
                    : button.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -17),
            button.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])
    }

    private func place(_ view: NSView, in root: NSView, width: CGFloat? = nil,
                       verticallyCentered: Bool = false, centeredOn center: NSView? = nil) {
        view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(view)
        let horizontal: [NSLayoutConstraint]
        if let width {
            let preferred = view.widthAnchor.constraint(equalToConstant: width)
            preferred.priority = .init(490) // Below the window’s size priority.
            horizontal = [view.centerXAnchor.constraint(equalTo: root.centerXAnchor), preferred,
                          view.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -36)]
        } else {
            horizontal = [view.leadingAnchor.constraint(equalTo: root.leadingAnchor), view.trailingAnchor.constraint(equalTo: root.trailingAnchor)]
        }
        let vertical = verticallyCentered || center != nil
            ? [(center ?? view).centerYAnchor.constraint(equalTo: root.centerYAnchor)]
            : [view.topAnchor.constraint(equalTo: root.topAnchor), view.bottomAnchor.constraint(equalTo: root.bottomAnchor)]
        NSLayoutConstraint.activate(horizontal + vertical)
    }

    private func welcome(in root: NSView) {
        let home = column(spacing: 12)
        home.alignment = .centerX
        let board = MascotView()
        board.showsNames = false
        board.colored = coloredMascots
        board.motion = mascotMotion
        board.agents = [
            Agent(name: "luna", mascot: Mascot(shape: .circle, tint: .blue)),
            Agent(name: "astra", mascot: Mascot(shape: .bloom, tint: .green)),
            Agent(name: "iris", mascot: Mascot(shape: .spark, tint: .purple))
        ]
        home.addArrangedSubview(board)
        board.widthAnchor.constraint(equalToConstant: 335).isActive = true
        let boardHeight = board.heightAnchor.constraint(equalToConstant: 140)
        boardHeight.priority = .init(490)
        boardHeight.isActive = true
        home.setCustomSpacing(18, after: board)
        let headline = text("A society of minds.", size: 46, weight: .semibold, centered: true)
        home.addArrangedSubview(headline)
        let subtitle = text("Independent agents. Shared ambitions.\nEndless possibilities.",
                            size: 16, color: Palette.muted, centered: true)
        home.addArrangedSubview(subtitle)
        home.setCustomSpacing(18, after: subtitle)
        let create = ActionButton("Create a society", prominent: true, symbol: "arrow.right", height: 49) { [weak self, weak board] in
            guard let self, !navigatingFromWelcome else { return }
            navigatingFromWelcome = true
            board?.nod()
            Task {
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    try? await Task.sleep(for: .milliseconds(450))
                }
                self.navigatingFromWelcome = false
                if self.page == .welcome { self.newSociety() }
            }
        }
        create.font = .systemFont(ofSize: 16, weight: .semibold)
        home.addArrangedSubview(create)
        create.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let existing = ActionButton("Open an existing society", height: 46) { [weak self] in self?.go(.projects) }
        existing.isBordered = false
        home.addArrangedSubview(existing)
        home.setCustomSpacing(4, after: create)
        existing.widthAnchor.constraint(equalTo: create.widthAnchor).isActive = true
        place(home, in: root, width: 580, verticallyCentered: true)
        board.heightAnchor.constraint(lessThanOrEqualTo: root.heightAnchor, multiplier: 0.30).isActive = true
    }

    private func newSociety() {
        guard !busy else { return }
        rememberDraft()
        onboardingOrigin = [.workspace, .settings, .plugins, .projects].contains(page) ? page : .welcome
        draftSetup = SetupPreferences()
        draftAgents = []
        draftPreset = .capitalism
        draftViews = []
        stagedInput = ""
        rosterPrompt = ""
        fitPrompt = ""
        draftName = ""
        previousMapPreset = nil
        filter = ""
        showsChats = false
        asksAI = false
        go(.mode)
    }

    private func modeSetup(in stack: NSStackView) {
        let choices = WorkspaceMode.allCases
        setupChoices(title: "Choose a mode", choices: choices.map(\.choice), selected: draftSetup.mode.choice.title,
                     illustrated: true, next: .template, in: stack) { [weak self] index in
            self?.draftSetup.mode = choices[index]
        }
    }

    private func templateSetup(in stack: NSStackView) {
        let choices = SocietyTemplate.allCases
        setupChoices(title: "Choose a society template", choices: choices.map(\.choice),
                     selected: draftSetup.template?.choice.title, illustrated: false, next: .connections, in: stack) { [weak self] index in
            self?.draftSetup.template = choices[index]
        }
    }

    private func setupChoices(title: String, choices: [SetupChoice], selected: String?, illustrated: Bool,
                              next: Page, in stack: NSStackView, select: @escaping (Int) -> Void) {
        let heading = text(title, size: 26, weight: .semibold, centered: true)
        let panel = column([heading], spacing: 16)
        panel.edgeInsets = NSEdgeInsets(top: 20, left: 18, bottom: 18, right: 18)
        Palette.surface(panel, color: Palette.ink.withAlphaComponent(0.032), radius: 22)
        let options = illustrated ? row(spacing: 10) : column(spacing: 8)
        if illustrated { options.distribution = .fillEqually }

        let primary = ActionButton("Continue", prominent: true, symbol: "arrow.right", height: 43) { [weak self] in
            self?.go(next)
        }
        primary.isEnabled = selected != nil
        if primary.isEnabled { primary.keyEquivalent = "\r" }
        setupPrimary = primary

        for (index, choice) in choices.enumerated() {
            let button = ActionButton(choice.title, symbol: illustrated ? nil : choice.symbol, leading: !illustrated,
                                      height: illustrated ? 152 : 47) { [weak options, weak primary] in
                select(index)
                for (offset, view) in (options?.arrangedSubviews ?? []).enumerated() {
                    if let option = view as? ActionButton {
                        option.choiceSelected = offset == index
                        option.isCurrent = offset == index
                    }
                }
                primary?.isEnabled = true
                primary?.keyEquivalent = "\r"
            }
            button.subtitle = choice.detail
            button.setAccessibilityHelp(choice.detail)
            button.choicePreview = illustrated ? choice.symbol : nil
            button.choiceSelected = choice.title == selected
            button.isCurrent = choice.title == selected
            options.addArrangedSubview(button)
            if !illustrated { stretch(button, in: options) }
        }
        panel.addArrangedSubview(options)
        stretch(heading, in: panel)
        stretch(options, in: panel)
        stack.addArrangedSubview(panel)
        stretch(panel, in: stack)
    }

    private func title(_ title: String, _ detail: String, in stack: NSStackView) {
        let centered = isSetup && editor == nil
        let heading = text(title, size: 32, weight: .semibold, centered: centered)
        stack.addArrangedSubview(heading)
        stretch(heading, in: stack)
        let description = text(detail, size: 14, color: Palette.muted, centered: centered)
        stack.addArrangedSubview(description)
        stretch(description, in: stack)
        if !notice.isEmpty {
            let status = text(notice, color: Palette.accent)
            stack.addArrangedSubview(status)
            stretch(status, in: stack)
        }
    }

    private func connections(in stack: NSStackView, onboarding: Bool) {
        let options = ModelPicker(items: Provider.allCases.map(\.rawValue), selected: Provider.deepSeek.rawValue)
        options.compact = true
        for item in options.itemArray where item.title != Provider.deepSeek.rawValue {
            item.title += " — unavailable"
            item.isEnabled = false
        }
        options.menu?.autoenablesItems = false
        options.setAccessibilityLabel("Provider")
        let field = NSSecureTextField()
        field.placeholderString = "API key"
        field.setAccessibilityLabel("DeepSeek API key")
        field.delegate = self
        connectionField = field
        let next = ActionButton(onboarding ? "Continue" : "Connect",
                                prominent: true, symbol: onboarding ? "arrow.right" : nil, height: 43) { [weak self, weak field] in
            guard let self, let field, !busy else { return }
            validateConnection(field, onboarding: onboarding)
        }
        connectionButton = next

        let key = fieldSurface(field, height: 43)
        let keyRow = onboarding ? key : row([key, next], spacing: 9)
        let status = text(" ", size: 12, color: Palette.muted)
        status.setAccessibilityElement(false)
        status.isHidden = !onboarding
        connectionStatus = status
        connectionKeySurface = key
        let state = text("DeepSeek API", size: 11, color: Palette.muted)
        credentialLabel = state
        let providerName = column([text("Provider", size: 13, weight: .medium), state], spacing: 3)
        let provider = row([providerName, horizontalSpace(), options], spacing: 12)
        let form = column([provider, keyRow, status], spacing: 9)
        if !onboarding {
            form.edgeInsets = NSEdgeInsets(top: 11, left: 13, bottom: 13, right: 13)
            Palette.surface(form, color: Palette.ink.withAlphaComponent(0.027), radius: 12)
        }
        for view in form.arrangedSubviews { stretch(view, in: form) }
        stack.addArrangedSubview(form)
        stretch(form, in: stack)
        if onboarding {
            let heading = text("Connect a model", size: 31, weight: .semibold, centered: true)
            stack.insertArrangedSubview(heading, at: 0)
            stretch(heading, in: stack)
            stack.setCustomSpacing(20, after: heading)
            setupPrimary = next
            if !busy { next.keyEquivalent = "\r" }
        }
        updateCredentialControls()
    }

    private func updateCredentialControls() {
        guard let field = connectionField, let button = connectionButton else { return }
        let canUseSaved = sharedCredential == .available || sharedCredential == .locked
        let typed = !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        field.placeholderString = canUseSaved ? "Replace saved API key" : "API key"
        credentialLabel?.stringValue = switch sharedCredential {
        case .available: "Key available"
        case .locked: "Saved key is locked"
        case .missing: "DeepSeek API"
        case nil: "Checking saved connection…"
        }
        button.title = page == .connections ? "Continue" : typed ? "Connect"
            : sharedCredential == .locked ? "Unlock key" : canUseSaved ? "Check connection" : "Connect"
        button.invalidateIntrinsicContentSize()
        button.needsDisplay = true
        button.isEnabled = !busy && (typed || canUseSaved)
    }

    private func validateConnection(_ field: NSSecureTextField, onboarding: Bool) {
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty || sharedCredential == .available || sharedCredential == .locked else { return }
        busy = true
        connectionButton?.isEnabled = false
        field.isEnabled = false
        showConnectionStatus("Checking DeepSeek…", failure: false)
        Task { [weak self, weak field] in
            guard let self else { return }
            do {
                if key.isEmpty {
                    if sharedCredential == .locked { models = try await engine.unlockModels() }
                    else { models = try await engine.models() }
                } else {
                    models = try await engine.connect(key)
                }
                sharedCredential = .available
                busy = false
                if onboarding { go(.organization) }
                else {
                    field?.stringValue = ""
                    field?.isEnabled = true
                    updateCredentialControls()
                    showConnectionStatus("Connected · \(models.count) models available", failure: false)
                }
            } catch {
                busy = false
                field?.isEnabled = true
                if case .some(.credentialLocked) = error as? RepublicError { sharedCredential = .locked }
                if case .some(.missingCredential) = error as? RepublicError { sharedCredential = .missing }
                updateCredentialControls()
                let message = switch error as? RepublicError {
                case .http(401), .http(403): "Check your DeepSeek API key and try again."
                default: error.localizedDescription
                }
                if let field { window.makeFirstResponder(field) }
                showConnectionStatus(message, failure: true)
            }
        }
    }

    private func showConnectionStatus(_ message: String, failure: Bool) {
        connectionStatus?.stringValue = message
        let visible = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        connectionStatus?.setAccessibilityElement(visible)
        connectionStatus?.isHidden = page == .settings && !visible
        connectionStatus?.textColor = failure ? Palette.danger : Palette.muted
        if let layer = connectionKeySurface?.layer {
            let border = failure ? Palette.danger.withAlphaComponent(0.65) : Palette.ink.withAlphaComponent(0.065)
            layerColor(layer, key: "borderColor", to: border.cgColor)
        }
    }

    private func pluginSettings(in root: NSView) {
        let header = workspaceHeader("Plugins", subtitle: active?.name)
        let content = column(spacing: 14)
        let body = NSView()
        place(scroll(content, inset: 20), in: body, width: 610)
        let shell = column([header, separator(horizontal: true), body], spacing: 0)
        place(shell, in: root)
        for view in shell.arrangedSubviews { stretch(view, in: shell) }

        guard let society = active else {
            let empty = text("Open a society to configure its plugins.", size: 14, color: Palette.muted)
            content.addArrangedSubview(empty)
            stretch(empty, in: content)
            return
        }

        let saved = society.civic.plugins ?? SocietyPlugins()
        for plugin in SocietyPlugin.allCases {
            let toggle = PluginSwitch(enabled: plugin.isEnabled(in: saved), label: plugin.title) { [weak self] enabled in
                guard let self else { return }
                perform {
                    try await self.updateSociety(society.id) { project in
                        var plugins = project.civic.plugins ?? SocietyPlugins()
                        plugin.setEnabled(enabled, in: &plugins)
                        project.civic.plugins = plugins
                    }
                }
            }
            toggle.isEnabled = !busy
            let labels = column([text(plugin.title, size: 15, weight: .semibold),
                                 text(plugin.detail, size: 12, color: Palette.muted)], spacing: 4)
            let item = row([labels, horizontalSpace(), toggle], spacing: 14)
            item.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
            Palette.surface(item, color: Palette.ink.withAlphaComponent(0.035), radius: 14)
            content.addArrangedSubview(item)
            stretch(item, in: content)
        }
        if !notice.isEmpty {
            let status = text(notice, size: 12, color: Palette.danger)
            content.addArrangedSubview(status)
            stretch(status, in: content)
        }
    }

    private func settings(in root: NSView) {
        let header = workspaceHeader("Settings", subtitle: nil)
        let content = column(spacing: 13)
        content.addArrangedSubview(text("Model connections", size: 18, weight: .semibold))
        if !notice.isEmpty {
            let status = text(notice, size: 12, color: Palette.muted)
            content.addArrangedSubview(status)
            stretch(status, in: content)
        }
        connections(in: content, onboarding: false)
        let heading = text("Appearance", size: 18, weight: .semibold)
        if let last = content.arrangedSubviews.last { content.setCustomSpacing(26, after: last) }
        content.addArrangedSubview(heading)

        let theme = ModelPicker(items: Theme.allCases.map(\.rawValue), selected: theme.rawValue) { [weak self] value in
            guard let self, !busy, let selected = Theme(rawValue: value) else { return }
            self.theme = selected
            UserDefaults.standard.set(selected.rawValue, forKey: "appearanceTheme")
            applyTheme()
            resetDashboard()
            render()
        }
        theme.compact = true
        theme.controlHeight = 30
        theme.setAccessibilityLabel("Theme")
        let toggle = NSSwitch()
        toggle.state = coloredMascots ? .on : .off
        toggle.target = self
        toggle.action = #selector(changeMascotColors(_:))
        toggle.setAccessibilityLabel("Colorful mascots")
        let appearance = column(spacing: 10)
        appearance.edgeInsets = NSEdgeInsets(top: 11, left: 15, bottom: 11, right: 15)
        Palette.surface(appearance, color: Palette.ink.withAlphaComponent(0.027), radius: 12)
        let themeRow = row([text("Theme", size: 14), horizontalSpace(), theme])
        let colorsRow = row([text("Colorful mascots", size: 14), horizontalSpace(), toggle])
        for setting in [themeRow, colorsRow] { setting.heightAnchor.constraint(equalToConstant: 34).isActive = true }
        for view in [themeRow, separator(horizontal: true), colorsRow] {
            appearance.addArrangedSubview(view)
            stretch(view, in: appearance)
        }
        content.addArrangedSubview(appearance)
        stretch(appearance, in: content)
        if let active {
            let item = ActionButton("Delete Society…", symbol: "trash", height: 39) { [weak self] in
                self?.confirmDeleteSociety(active)
            }
            item.isBordered = false
            item.destructive = true
            content.setCustomSpacing(22, after: appearance)
            content.addArrangedSubview(item)
        }

        let body = NSView()
        place(scroll(content, inset: 20), in: body, width: 620)
        let shell = column([header, separator(horizontal: true), body], spacing: 0)
        place(shell, in: root)
        for view in shell.arrangedSubviews { stretch(view, in: shell) }
    }

    @objc private func changeMascotColors(_ control: NSSwitch) {
        coloredMascots = control.state == .on
        UserDefaults.standard.set(coloredMascots, forKey: "colorfulMascots")
    }

    private func roster(in stack: NSStackView) {
        title("Meet your agents", "Add agents, then select a mascot to edit its profile.", in: stack)
        let tools = column(spacing: 8)
        let prompt = NSTextField(string: rosterPrompt)
        prompt.placeholderString = "Create 10 random mascots"
        let interpret = ActionButton(busy ? "Creating…" : "Generate", symbol: "sparkle", height: 43) { [weak self, weak prompt] in
            guard let self, let command = prompt?.stringValue, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let model = models.first else { return }
            rosterPrompt = command
            perform {
                let count = try await self.engine.interpretRoster(command, model: model)
                self.draftAgents += MascotFactory.create(count: count, alongside: self.draftAgents)
                self.rosterPrompt = ""
            }
        }
        interpret.isEnabled = !busy
        let promptRow = row([fieldSurface(prompt, height: 43), interpret])
        tools.addArrangedSubview(promptRow)
        stretch(promptRow, in: tools)

        let add = ActionButton("Add random", symbol: "plus", height: 41) { [weak self, weak prompt] in
            guard let self else { return }
            rosterPrompt = prompt?.stringValue ?? rosterPrompt
            draftAgents += MascotFactory.create(count: 1, alongside: draftAgents)
            render()
        }
        add.isBordered = false
        add.isEnabled = !busy
        let name = NSTextField(string: draftName)
        name.placeholderString = "Society name"
        name.delegate = self
        societyNameField = name
        let launch = ActionButton("Create society", prominent: true, symbol: "arrow.right", height: 44) { [weak self, weak name] in
            guard let self, let model = models.first, !draftAgents.isEmpty else { return }
            let title = name?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let society = Society(name: title.isEmpty ? "New Society" : title, agents: draftAgents, preset: draftPreset, model: model)
            var configured = society
            configured.views = draftViews
            let new = configured
            let preferences = draftSetup
            go(.preparing)
            perform {
                try await self.store(new)
                preferences.save(for: new.id)
                try await Task.sleep(for: .milliseconds(520))
                self.current = new.id
                self.recipient = nil
                self.threadID = nil
                self.showConversation = false
                self.go(.workspace)
            }
        }
        launch.isEnabled = !draftAgents.isEmpty && !busy
        let names = row([fieldSurface(name, height: 41), add], spacing: 10)
        tools.insertArrangedSubview(names, at: 0)
        stretch(names, in: tools)
        add.widthAnchor.constraint(equalTo: interpret.widthAnchor).isActive = true
        add.setAccessibilityLabel("Add random agent")

        let toolHost = NSView()
        stack.addArrangedSubview(toolHost)
        stretch(toolHost, in: stack)
        place(tools, in: toolHost, width: 480)

        let tally = text(draftAgents.isEmpty ? "Add your first agent" : "\(draftAgents.count) " + (draftAgents.count == 1 ? "agent" : "agents"),
                         size: 12, weight: .medium, color: Palette.muted, centered: true)
        stack.addArrangedSubview(tally)
        stretch(tally, in: stack)
        if !draftAgents.isEmpty {
            let count = draftAgents.count
            let fieldHeight: CGFloat = count < 4 ? 150 : count < 8 ? 229 : count < 15 ? 325 : 395
            let board = mascotBoard(draftAgents, height: fieldHeight, watch: true) { [weak self] agent in
                self?.edit(agent, in: nil)
            }
            stack.addArrangedSubview(board)
            stretch(board, in: stack)
        }
        setupPrimary = launch
    }

    private func organization(in stack: NSStackView) {
        title("Choose an organization", "Set how agents make decisions and work together.", in: stack)
        let map = IdeologyMap()
        map.setAccessibilityElement(true)
        map.setAccessibilityRole(.image)
        stack.addArrangedSubview(map)
        stretch(map, in: stack)
        let selection = Preset.get(draftPreset)
        map.select(Preset.get(previousMapPreset ?? draftPreset), animated: false)
        if previousMapPreset != nil {
            DispatchQueue.main.async { [weak map] in map?.select(selection) }
            if !busy { previousMapPreset = nil }
        }
        ideologyMap = map

        let mode = ActionButton("", symbol: asksAI ? "xmark" : "questionmark.circle", height: 39) { [weak self] in
            guard let self else { return }
            asksAI.toggle()
            render(animated: true)
        }
        mode.setAccessibilityLabel(asksAI ? "Close AI assistance" : "Ask AI to find a fit")
        mode.toolTip = asksAI ? "Browse presets" : "Ask AI to find a fit"
        mode.isBordered = false
        mode.isEnabled = !busy
        if asksAI {
            let command = NSTextField(string: fitPrompt)
            command.placeholderString = "Describe the kind of society you imagine"
            let recommend = ActionButton(busy ? "Looking…" : "Find a preset", prominent: true, height: 43) { [weak self, weak command] in
                guard let self, let prompt = command?.stringValue, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let model = models.first else { return }
                fitPrompt = prompt
                perform {
                    let result = try await self.engine.suggestPreset(prompt, model: model)
                    self.previousMapPreset = self.draftPreset
                    self.draftPreset = result.id
                    self.draftViews = Array(result.views.prefix(12)).map { String($0.prefix(180)) }
                    self.asksAI = false
                    self.filter = ""
                }
            }
            recommend.isEnabled = !busy
            let controls = row([fieldSurface(command, height: 43), recommend, mode])
            stack.addArrangedSubview(controls)
            stretch(controls, in: stack)
        } else {
            let search = NSSearchField()
            search.placeholderString = "Search presets"
            search.stringValue = filter
            search.delegate = self
            let field = fieldSurface(search, height: 39)
            let searchRow = row([field, mode])
            stack.addArrangedSubview(searchRow)
            stretch(searchRow, in: stack)
            let results = column(spacing: 4)
            stack.addArrangedSubview(results)
            stretch(results, in: stack)
            searchResults = results
            drawPresets(animated: false)
        }
        let next = ActionButton("Continue to agents", prominent: true, symbol: "arrow.right", height: 44) { [weak self] in
            self?.go(.roster)
        }
        next.isEnabled = !busy && !asksAI
        setupPrimary = next
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === connectionField {
            updateCredentialControls()
            showConnectionStatus(" ", failure: false)
        } else if field === societyNameField {
            draftName = field.stringValue
        } else if field is NSSearchField {
            filter = field.stringValue
            drawPresets(animated: false)
        }
    }

    private func drawPresets(animated: Bool) {
        guard let results = searchResults else { return }
        let visible = Preset.catalogue.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
        if !animated || Set(presetCards.keys) != Set(visible.map(\.id)) {
            for item in results.arrangedSubviews {
                results.removeArrangedSubview(item)
                item.removeFromSuperview()
            }
            presetCards.removeAll()
            for preset in visible {
                let extras = preset.id == draftPreset ? draftViews : []
                let card = PresetCard(title: preset.name + (preset.id == .capitalism ? "  ·  Recommended" : ""),
                                      description: preset.description, features: preset.features, extra: extras) { [weak self] in
                    guard let self, draftPreset != preset.id, !busy else { return }
                    draftPreset = preset.id
                    draftViews = []
                    ideologyMap?.select(preset)
                    drawPresets(animated: true)
                }
                presetCards[preset.id] = card
                results.addArrangedSubview(card)
                stretch(card, in: results)
            }
            if visible.isEmpty {
                results.addArrangedSubview(text("No matching presets.", size: 13, color: Palette.muted))
            }
        }
        for (id, card) in presetCards {
            card.setSelected(id == draftPreset, animated: animated, enabled: !busy)
        }
    }

    private func preparing(in stack: NSStackView) {
        title("Preparing your workspace", "Your society is coming together.", in: stack)
        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.startAnimation(nil)
        stack.addArrangedSubview(indicator)
    }

    private func projects(in stack: NSStackView) {
        title("Open a society", societies.isEmpty ? "Your local societies will appear here." : "Choose a saved society.", in: stack)
        for society in societies {
            let card = ActionButton(society.name, symbol: "folder", leading: true, height: 53) { [weak self] in self?.open(society) }
            stack.addArrangedSubview(card)
            stretch(card, in: stack)
        }
    }

    private func open(_ society: Society) {
        guard !busy else { return }
        rememberDraft()
        current = society.id
        recipient = nil
        threadID = nil
        stagedInput = drafts[draftKey] ?? ""
        showConversation = false
        showsChats = false
        showsSociety = false
        selectedAssociation = nil
        go(.workspace)
        if models.isEmpty {
            Task {
                let fetched = try? await engine.models(connection: society.connection)
                guard current == society.id, let fetched else { return }
                models = fetched
                if let picker = workspacePicker, let selection = picker.titleOfSelectedItem {
                    picker.removeAllItems()
                    picker.addItems(withTitles: modelOptions(including: selection))
                    picker.selectItem(withTitle: selection)
                }
            }
        }
    }

    private func mascotBoard(_ agents: [Agent], height: CGFloat? = nil, watch: Bool = false,
                             associations: [Association] = [], speaking: UUID? = nil,
                             select: @escaping (Agent) -> Void) -> MascotView {
        let board = MascotView()
        board.agents = agents
        board.associations = associations
        board.speaking = speaking
        board.watchLayout = watch
        board.colored = coloredMascots
        board.motion = watch ? mascotMotion : nil
        board.onSelect = select
        if let height { board.heightAnchor.constraint(equalToConstant: height).isActive = true }
        board.wantsLayer = true
        board.layer?.masksToBounds = false
        if watch {
            board.setAccessibilityElement(true)
            board.setAccessibilityRole(.group)
            board.setAccessibilityLabel("Agent field")
            board.setAccessibilityHelp("Use arrow keys to select an agent and Return to open a direct message.")
        }
        return board
    }

    private func pinColumns(_ columns: [NSView], in parent: NSView) {
        var leading = parent.leadingAnchor
        for column in columns {
            column.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(column)
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: leading),
                column.topAnchor.constraint(equalTo: parent.topAnchor),
                column.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
            ])
            leading = column.trailingAnchor
        }
        leading.constraint(equalTo: parent.trailingAnchor).isActive = true
    }

    private func dashboard(in root: NSView, animated: Bool) {
        let sidebar: NSView
        let detail: NSView
        if let installedSidebar = dashboardSidebar, let installedDetail = dashboardDetail {
            sidebar = installedSidebar
            detail = installedDetail
        } else {
            sidebar = NSView()
            detail = NSView()
            let line = SidebarGrip(label: "Main sidebar width") { [weak self] delta, finished in
                self?.resizeSidebar(by: delta, finished: finished)
            }
            line.widthAnchor.constraint(equalToConstant: 8).isActive = true
            let width = sidebar.widthAnchor.constraint(equalToConstant: boundedSidebarWidth(sidebarWidth))
            width.isActive = true
            sidebarWidthConstraint = width
            detail.wantsLayer = true
            detail.layer?.masksToBounds = true
            pinColumns([sidebar, line, detail], in: root)
            dashboardSidebar = sidebar
            dashboardDetail = detail
        }
        let key = [String(busy), current?.uuidString ?? "", String(describing: page), String(showConversation),
                   societies.map { $0.id.uuidString + $0.name }.joined()].joined(separator: "|")
        if sidebarKey != key {
            sidebarKey = key
            sidebar.subviews.forEach { $0.removeFromSuperview() }
            place(projectSidebar(), in: sidebar)
        }
        detail.subviews.forEach { $0.removeFromSuperview() }
        let content = NSView()
        place(content, in: detail)
        if let editor {
            agentEditor(editor, in: content)
        } else if page == .settings {
            settings(in: content)
        } else if page == .plugins {
            pluginSettings(in: content)
        } else if let active {
            workspace(active, in: content)
        }
        if animated {
            reveal(content, duration: 0.25, offset: CGPoint(x: 28 * navigationDirection, y: 0))
        }
    }

    private func projectSidebar() -> NSStackView {
        let sidebar = column(spacing: 5)
        sidebar.edgeInsets = NSEdgeInsets(top: 19, left: 12, bottom: 12, right: 12)
        Palette.surface(sidebar, color: Palette.sidebar, radius: 0)
        let brand = text("Agent Republic", size: 16, weight: .semibold)
        sidebar.addArrangedSubview(brand)
        stretch(brand, in: sidebar)
        sidebar.setCustomSpacing(16, after: brand)

        let list = ModelPicker(items: societies.map { $0.id.uuidString }, selected: nil)
        list.compact = true
        for (index, item) in list.itemArray.enumerated() {
            item.title = societies[index].name
            item.representedObject = societies[index].id
        }
        if let current, let index = societies.firstIndex(where: { $0.id == current }) { list.selectItem(at: index) }
        if societies.isEmpty { list.addItem(withTitle: "No projects") }
        list.menu?.addItem(.separator())
        list.addItem(withTitle: "New Society…")
        if active != nil { list.addItem(withTitle: "Delete Current Society…") }
        list.onChange = { [weak self, weak list] selected in
            guard let self, let list else { return }
            if let id = list.selectedItem?.representedObject as? UUID {
                openProject(id)
            } else if selected == "New Society…" || selected == "Delete Current Society…" {
                if let current, let index = societies.firstIndex(where: { $0.id == current }) { list.selectItem(at: index) }
                else { list.selectItem(withTitle: "No projects") }
                if selected == "New Society…" { createProject() }
                else if let active { confirmDeleteSociety(active) }
            }
        }
        list.isEnabled = !busy
        list.setAccessibilityLabel("Projects")
        sidebar.addArrangedSubview(text("Projects", size: 11, weight: .medium, color: Palette.muted))
        sidebar.addArrangedSubview(list)
        stretch(list, in: sidebar)

        let chat = ActionButton("New chat", symbol: "square.and.pencil", leading: true, height: 44) { [weak self] in self?.startNewChat() }
        let home = ActionButton("Workspace", symbol: "square.grid.2x2", leading: true, height: 44) { [weak self] in self?.goHome() }
        let plugins = ActionButton("Plugins", symbol: "puzzlepiece.extension", leading: true, height: 44) { [weak self] in
            self?.openPlugins()
        }
        home.isCurrent = page == .workspace && !showConversation
        plugins.isCurrent = page == .plugins
        for item in [chat, home, plugins] {
            item.navigationStyle = true
            item.isBordered = false
            item.isEnabled = !busy
            sidebar.addArrangedSubview(item)
            stretch(item, in: sidebar)
        }

        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .vertical)
        sidebar.addArrangedSubview(space)

        let settings = ActionButton("Settings", symbol: "gearshape", leading: true, height: 44) { [weak self] in self?.openSettings() }
        settings.navigationStyle = true
        settings.isCurrent = page == .settings
        settings.isBordered = false
        settings.isEnabled = !busy
        sidebar.addArrangedSubview(settings)
        stretch(settings, in: sidebar)
        return sidebar
    }

    private func confirmDeleteSociety(_ society: Society) {
        guard !busy, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “" + society.name + "”?"
        alert.informativeText = "The society, its agents, and its conversations will be permanently deleted."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Society").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self else { return }
            self.perform {
                try await self.library.remove(society.id)
                UserDefaults.standard.removeObject(forKey: SetupPreferences.key(for: society.id))
                self.societies.removeAll { $0.id == society.id }
                let prefix = society.id.uuidString + "/"
                self.drafts = self.drafts.filter { !$0.key.hasPrefix(prefix) }
                for agent in society.agents { self.alarmRetries.removeValue(forKey: agent.id) }
                self.current = self.societies.first?.id
                self.recipient = nil
                self.threadID = nil
                self.stagedInput = ""
                self.showConversation = false
                self.showsChats = false
                self.editor = nil
                self.go(self.current == nil ? .projects : .workspace)
            }
        }
    }

    private func workspaceHeader(_ title: String, subtitle: String?) -> NSStackView {
        let labels = column([text(title, size: 16, weight: .semibold)], spacing: 3)
        if let subtitle { labels.addArrangedSubview(text(subtitle, size: 11, color: Palette.muted)) }
        let header = row([labels, horizontalSpace()])
        header.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 12)
        header.heightAnchor.constraint(equalToConstant: 52).isActive = true
        return header
    }

    var projectMenuEntries: [(UUID, String)] { societies.map { ($0.id, $0.name) } }
    var acceptsNavigation: Bool { !busy }
    var hasProjects: Bool { !societies.isEmpty }

    func createProject() {
        guard !busy else { return }
        editor = nil
        newSociety()
    }

    func openProject(_ id: UUID) {
        guard !busy, let society = societies.first(where: { $0.id == id }) else { return }
        editor = nil
        open(society)
    }

    func openSettings() {
        guard !busy else { return }
        if current == nil { current = societies.first?.id }
        editor = nil
        rememberDraft()
        go(.settings)
    }

    private func openPlugins() {
        guard !busy else { return }
        if current == nil { current = societies.first?.id }
        editor = nil
        rememberDraft()
        go(.plugins)
    }

    func startNewChat() {
        guard !busy else { return }
        if current == nil { current = societies.first?.id }
        guard current != nil else { createProject(); return }
        editor = nil
        rememberDraft()
        recipient = nil
        threadID = UUID()
        stagedInput = ""
        showConversation = false
        refocusComposer = true
        if page == .workspace { render(animated: true) }
        else { go(.workspace) }
    }

    private weak var workspacePicker: ModelPicker?
    private weak var composerInput: ComposerText?
    private var drafts: [String: String] = [:]
    private var animateChats = false

    private var draftKey: String {
        [current?.uuidString ?? "", recipient?.uuidString ?? "collective", threadID?.uuidString ?? "default"].joined(separator: "/")
    }

    private func rememberDraft() {
        if let composerInput, page == .workspace {
            stagedInput = composerInput.string
            drafts[draftKey] = stagedInput
        }
    }

    private func separator(horizontal: Bool = false) -> NSView {
        let line = NSView()
        Palette.surface(line, color: Palette.edge.withAlphaComponent(0.65), radius: 0)
        (horizontal ? line.heightAnchor : line.widthAnchor).constraint(equalToConstant: 1).isActive = true
        return line
    }

    private func workspace(_ society: Society, in root: NSView) {
        let peer = society.agents.first { $0.id == recipient }
        let messages: [Message]
        if let liveTurn, liveTurn.id == society.id {
            let live = liveTurn.messages(recipientID: recipient, threadID: threadID)
            let ids = Set(live.map(\.id))
            messages = live + society.messages(recipientID: recipient, threadID: threadID).filter { !ids.contains($0.id) }
        } else {
            messages = society.messages(recipientID: recipient, threadID: threadID)
        }
        let archivedProfile = recipient.flatMap { profile($0, in: society) }
        let privateChat = recipient != nil
        let showsTimeline = showConversation && (!messages.isEmpty || busy || (privateChat && peer == nil))
        let shell = column(spacing: 0)
        var headerPortrait: MascotView?

        let title: NSView
        if privateChat {
            title = text(archivedProfile?.name ?? society.name, size: 15, weight: .semibold)
        } else {
            let id = society.id
            let field = InlineNameField(society.name, label: "Rename society", size: 15) { [weak self] name in
                DispatchQueue.main.async { [weak self] in self?.renameSociety(id, to: name) }
            }
            field.isEnabled = !busy
            title = field
        }
        let summary = column([
            title,
            text(privateChat ? "Archived chat" : Preset.get(society.preset).name, size: 11, color: Palette.muted)
        ], spacing: 3)
        let header = row()
        header.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 12)
        if showConversation {
            let back = ActionButton("", symbol: "chevron.left", height: 36) { [weak self] in self?.goHome() }
            back.isBordered = false
            back.setAccessibilityLabel("Back to agents")
            back.toolTip = "Back to agents"
            back.isEnabled = !busy
            header.addArrangedSubview(back)
        }
        if let peer {
            let profile = ActionButton(peer.name, mascot: peer.mascot, coloredMascot: coloredMascots,
                                       leading: true, height: 43) { [weak self] in self?.edit(peer, in: society) }
            profile.subtitle = "Direct message"
            profile.isBordered = false
            profile.isEnabled = !busy
            profile.setAccessibilityLabel(peer.name + " profile")
            profile.toolTip = "Open agent profile"
            if showsTimeline {
                let face = portrait(peer, size: 20, motion: directMessageMotion)
                face.attention = directMessageAttention
                profile.showAnimatedPortrait(face)
                headerPortrait = face
            }
            header.addArrangedSubview(profile)
        } else {
            header.addArrangedSubview(summary)
        }
        header.addArrangedSubview(horizontalSpace())
        if !privateChat && !showConversation {
            let add = ActionButton("", symbol: "person.badge.plus", height: 36) { [weak self] in self?.addAgent(to: society) }
            add.setAccessibilityLabel("Add agent")
            add.toolTip = "Add agent"
            add.isBordered = false
            add.isEnabled = !busy
            header.addArrangedSubview(add)
        }
        let chats = ActionButton("", prominent: showsChats, symbol: "bubble.left.and.bubble.right", height: 36) { [weak self] in
            guard let self else { return }
            rememberDraft()
            showsChats.toggle()
            if showsChats { showsSociety = false }
            animateChats = showsChats
            render()
        }
        chats.setAccessibilityLabel(showsChats ? "Hide conversations" : "Show conversations")
        chats.toolTip = showsChats ? "Hide conversations" : "Show conversations"
        chats.isBordered = false
        chats.isEnabled = !busy
        header.addArrangedSubview(chats)
        let societyButton = ActionButton("", prominent: showsSociety, symbol: "point.3.connected.trianglepath.dotted", height: 36) { [weak self] in
            self?.openSocietyPanel()
        }
        societyButton.isBordered = false
        societyButton.toolTip = "Society"
        societyButton.setAccessibilityLabel(showsSociety ? "Close society panel" : "Open society panel")
        header.addArrangedSubview(societyButton)

        Palette.surface(header, color: Palette.canvas, radius: 0)
        let line = separator(horizontal: true)
        for view in [header, line] {
            shell.addArrangedSubview(view)
            stretch(view, in: shell)
        }
        header.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let floating = !privateChat && !showsTimeline
        composerSurface = nil
        workspaceBoard = nil
        let composer: NSStackView
        if privateChat && peer == nil {
            let archived = text("This agent was removed. Its conversation is archived.", size: 12, color: Palette.muted, centered: true)
            composer = column([archived])
            stretch(archived, in: composer)
        } else if society.agents.isEmpty {
            let action = ActionButton("Add your first agent", prominent: true, symbol: "person.badge.plus", height: 41) { [weak self] in
                self?.addAgent(to: society)
            }
            composer = column([action])
            composer.alignment = .centerX
        } else {
            composer = messageComposer(society, peer: peer, floating: floating)
        }
        headerPortrait?.gazeInput = composerInput
        var transitionViews: (dock: NSView, timeline: NSView)?
        if showsTimeline {
            transitionViews = conversation(messages, society: society, composer: composer, in: shell)
        } else if let peer {
            let blank = NSView()
            shell.addArrangedSubview(blank)
            stretch(blank, in: shell)
            let face = portrait(peer, size: 70, motion: directMessageMotion)
            face.attention = directMessageAttention
            face.gazeInput = composerInput
            let content = column([face, text("Message " + peer.name, size: 26, weight: .semibold, centered: true),
                                  composer], spacing: 14)
            content.alignment = .centerX
            stretch(composer, in: content)
            place(content, in: blank, width: 590, verticallyCentered: true)
        } else {
            let body = NSView()
            body.wantsLayer = true
            body.layer?.masksToBounds = true
            shell.addArrangedSubview(body)
            stretch(body, in: shell)
            if society.agents.isEmpty {
                let heading = text("Build your team", size: 22, weight: .semibold, centered: true)
                let empty = column([heading, composer], spacing: 9)
                stretch(heading, in: empty)
                stretch(composer, in: empty)
                place(empty, in: body, width: 590, verticallyCentered: true)
            } else {
                let board = mascotBoard(society.agents, watch: true, associations: society.associations) { [weak self] agent in
                    self?.selectConversation(agent.id)
                }
                board.onAssociation = { [weak self] id in self?.openSocietyPanel(association: id) }
                board.pansWithVerticalScroll = true
                board.attention = workspaceAttention
                board.gazeInput = composerInput
                workspaceBoard = board
                place(board, in: body)
                place(composer, in: body, width: 590, verticallyCentered: true, centeredOn: composerSurface)
            }
        }

        if showsChats || showsSociety {
            let drawer = showsSociety ? societyDrawer(society) : conversationDrawer(society)
            let width = drawer.widthAnchor.constraint(equalToConstant: boundedDrawerWidth(drawerWidth))
            width.isActive = true
            drawerWidthConstraint = width
            let grip = SidebarGrip(label: "Right sidebar width") { [weak self] delta, finished in
                self?.resizeDrawer(by: delta, finished: finished)
            }
            grip.widthAnchor.constraint(equalToConstant: 8).isActive = true
            if compactDrawer {
                place(shell, in: root)
                drawer.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(drawer)
                NSLayoutConstraint.activate([
                    drawer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                    drawer.topAnchor.constraint(equalTo: root.topAnchor),
                    drawer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
                ])
                grip.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(grip)
                NSLayoutConstraint.activate([
                    grip.trailingAnchor.constraint(equalTo: drawer.leadingAnchor),
                    grip.topAnchor.constraint(equalTo: root.topAnchor),
                    grip.bottomAnchor.constraint(equalTo: root.bottomAnchor)
                ])
                drawer.layer?.borderWidth = 0.75
                drawer.layer?.borderColor = Palette.edge.cgColor
            } else {
                pinColumns([shell, grip, drawer], in: root)
            }
            if animateChats {
                reveal(drawer, duration: 0.24, offset: CGPoint(x: 18, y: 0))
                animateChats = false
            }
        } else {
            drawerWidthConstraint = nil
            place(shell, in: root)
        }
        if let transitionViews {
            transitionToConversation(in: root, shell: shell, dock: transitionViews.dock, timeline: transitionViews.timeline)
        } else {
            composerSlide = nil
        }
    }

    private func renameSociety(_ id: UUID, to name: String) {
        guard !busy, var society = societies.first(where: { $0.id == id }), name != society.name else { return }
        rememberDraft()
        society.name = name
        let renamed = society
        perform { try await self.store(renamed) }
    }

    private func addAgent(to society: Society) {
        guard !busy else { return }
        rememberDraft()
        guard let agent = MascotFactory.create(count: 1, alongside: society.agents).first else { return }
        edit(agent, in: society, isNew: true)
    }

    private func portrait(_ agent: Agent, size: CGFloat, motion: MascotMotion? = nil) -> MascotView {
        let face = MascotView()
        face.agents = [agent]
        face.showsNames = false
        face.showsGreeting = false
        face.portraitSize = size
        face.colored = coloredMascots
        face.motion = motion
        let boundsSize = size + (motion == nil ? 8 : 24)
        face.widthAnchor.constraint(equalToConstant: boundsSize).isActive = true
        face.heightAnchor.constraint(equalToConstant: boundsSize).isActive = true
        return face
    }

    private func profile(_ id: UUID, in society: Society) -> Agent? {
        if let agent = society.agents.first(where: { $0.id == id }) { return agent }
        guard let last = society.messages.last(where: { $0.agentID == id }),
              let name = last.senderName, let mascot = last.senderMascot else { return nil }
        var agent = Agent(name: name, mascot: mascot)
        agent.id = id
        return agent
    }

    private func openSocietyPanel(association: UUID? = nil) {
        preserveChatDraft()
        if showsSociety, association == nil {
            showsSociety = false
        } else {
            showsSociety = true
            showsChats = false
            selectedAssociation = association
            societyTab = .groups
            animateChats = true
        }
        render()
    }

    private func participantName(_ id: UUID, in society: Society) -> String {
        society.agents.first { $0.id == id }?.name ??
            society.messages.last { $0.agentID == id }?.senderName ?? "Former member"
    }

    private func societyDrawer(_ society: Society) -> NSView {
        let drawer = column(spacing: 8)
        drawer.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        Palette.surface(drawer, color: Palette.sidebar, radius: 0)
        let close = ActionButton("", symbol: "xmark", height: 32) { [weak self] in self?.openSocietyPanel() }
        close.isBordered = false
        close.setAccessibilityLabel("Close society panel")
        let top = row([text("Society", size: 15, weight: .semibold), horizontalSpace(), close])
        drawer.addArrangedSubview(top)
        stretch(top, in: drawer)

        let tabs = row(spacing: 4)
        for tab in SocietyTab.allCases {
            let switcher = ActionButton(tab.rawValue, height: 32) { [weak self] in
                guard let self else { return }
                preserveChatDraft()
                societyTab = tab
                selectedAssociation = nil
                render()
            }
            switcher.font = .systemFont(ofSize: 11, weight: .medium)
            switcher.isBordered = false
            switcher.isCurrent = tab == societyTab
            switcher.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tabs.addArrangedSubview(switcher)
        }
        tabs.distribution = .fillEqually
        drawer.addArrangedSubview(tabs)
        stretch(tabs, in: drawer)

        let layout = column(spacing: 10)
        func add(_ view: NSView) {
            layout.addArrangedSubview(view)
            stretch(view, in: layout)
        }
        switch societyTab {
        case .groups:
            if let id = selectedAssociation, let group = society.associations.first(where: { $0.id == id }) {
                let back = ActionButton("All associations", symbol: "chevron.left", leading: true, height: 34) { [weak self] in
                    self?.preserveChatDraft()
                    self?.selectedAssociation = nil
                    self?.render()
                }
                back.isBordered = false
                add(back)
                add(text(group.name, size: 18, weight: .semibold))
                if let purpose = group.purpose { add(text(purpose, size: 12)) }
                let members = group.members.map { participantName($0, in: society) }
                add(panelCard("Members", members.isEmpty ? "This association has no active members." : members.joined(separator: "  ·  ")))
                for invite in society.civic.invitations.filter({ $0.association == group.id }).suffix(12).reversed() {
                    let inviter = participantName(invite.from, in: society)
                    let guest = participantName(invite.to, in: society)
                    add(panelCard("\(inviter) → \(guest)", invite.status.rawValue.capitalized))
                }
                let resources = society.civic.pools[group.id] ?? [:]
                if !resources.isEmpty {
                    let values = resources.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }
                    add(panelCard("Shared pool", values.joined(separator: "  ·  ")))
                }
                for decision in society.civic.decisions.filter({ $0.association == group.id }).suffix(10).reversed() {
                    add(decisionCard(decision, in: society))
                }
                let events = society.civic.events.filter { $0.association == group.id }
                if !events.isEmpty { add(text("History", size: 13, weight: .semibold)) }
                for event in events.suffix(16).reversed() { add(eventCard(event, in: society)) }
            } else {
                if society.associations.isEmpty {
                    add(text("When an agent starts an association, it appears here.", size: 12, color: Palette.muted))
                }
                for group in society.associations {
                    let invitations = society.civic.invitations.count { $0.association == group.id && $0.status == .pending }
                    let summary = "\(group.members.count) members" + (invitations == 0 ? "" : "  ·  \(invitations) open")
                    let card = ActionButton(group.name, symbol: "point.3.connected.trianglepath.dotted",
                                            leading: true, height: 48) { [weak self] in
                        self?.preserveChatDraft()
                        self?.selectedAssociation = group.id
                        self?.render()
                    }
                    card.subtitle = summary
                    card.isBordered = false
                    add(card)
                }
            }
        case .tasks:
            let tasks = society.tasks().sorted { $0.updated > $1.updated }
            if tasks.isEmpty {
                add(text("Tasks agents add during group conversations appear here.", size: 12, color: Palette.muted))
            }
            for task in tasks.prefix(40) {
                add(taskCard(task, owner: participantName(task.agentID, in: society)))
            }
        case .activity:
            if society.civic.events.isEmpty {
                add(text("Decisions, invitations and changes in membership appear here.", size: 12, color: Palette.muted))
            }
            for event in society.civic.events.suffix(60).reversed() { add(eventCard(event, in: society)) }
        case .rules:
            let policy: String
            switch society.preset {
            case .capitalism: policy = "An agreement takes effect when the named recipient accepts its terms."
            case .collectivism: policy = "Members contribute simulated resources to a shared pool. Allocations require a majority of eligible members."
            case .primitivism: policy = "Personal circles have up to five members."
            }
            add(panelCard(Preset.get(society.preset).name, policy))
            let setup = SetupPreferences.load(for: society.id)
            if let template = setup.template {
                add(panelCard(setup.mode.choice.title, template.choice.title))
            }
            let continuous = "Continuous"
            let limit = society.civic.requestLimit
            let selection = limit == 0 ? continuous : String(limit)
            let choices = Array(Set([6, 12, 18, limit].filter { $0 > 0 })).sorted().map(String.init) + [continuous]
            let cap = ModelPicker(items: choices, selected: selection) { [weak self] selected in
                guard let self, !busy, let limit = selected == continuous ? 0 : Int(selected) else { return }
                preserveChatDraft()
                perform { try await self.updateSociety(society.id) { $0.civic.requestLimit = limit } }
            }
            cap.compact = true
            cap.isEnabled = !busy
            cap.setAccessibilityLabel("Discussion budget")
            add(row([text("Discussion budget", size: 12), horizontalSpace(), cap]))
            if limit == 0 {
                add(text("Group discussions keep using API requests while agents have something to add. Stop pauses the thread.", size: 11, color: Palette.muted))
            }
            let retryable = society.civic.outbox.filter { $0.status.canRetry }
            if !retryable.isEmpty { add(text("Paused and failed turns", size: 13, weight: .semibold)) }
            for turn in retryable.suffix(12).reversed() {
                guard let source = society.messages.first(where: { $0.id == turn.id }) else { continue }
                let retry = ActionButton(turn.status == .stopped ? "Continue" : "Retry", symbol: "arrow.clockwise", height: 28) { [weak self] in
                    self?.retryTurn(turn.id, societyID: society.id)
                }
                retry.isBordered = false
                retry.isEnabled = !busy && (source.recipientID.map { id in society.agents.contains { $0.id == id } } ?? true)
                let detail = column([panelCard(String(source.text.prefix(125)), turn.error ?? "Reply paused."), row([horizontalSpace(), retry])], spacing: 3)
                for child in detail.arrangedSubviews { stretch(child, in: detail) }
                add(detail)
            }
            let decisions = society.civic.decisions
            if !decisions.isEmpty { add(text("Decisions", size: 13, weight: .semibold)) }
            for decision in decisions.suffix(25).reversed() { add(decisionCard(decision, in: society)) }
        }
        let scrolling = scroll(layout, indicator: false)
        drawer.addArrangedSubview(scrolling)
        stretch(scrolling, in: drawer)
        return drawer
    }

    private func panelCard(_ title: String, _ detail: String) -> NSStackView {
        let content = column([text(title, size: 12, weight: .semibold), text(detail, size: 11, color: Palette.muted)], spacing: 4)
        content.edgeInsets = NSEdgeInsets(top: 8, left: 9, bottom: 8, right: 9)
        for view in content.arrangedSubviews { stretch(view, in: content) }
        Palette.surface(content, color: Palette.ink.withAlphaComponent(0.042), radius: 9)
        return content
    }

    private func eventCard(_ event: SocietyEvent, in society: Society) -> NSView {
        let actor = participantName(event.actor, in: society)
        let date = event.date.formatted(date: .abbreviated, time: .shortened)
        let card = panelCard(actor + "  ·  " + date, event.detail)
        guard let id = event.message, let source = society.messages.first(where: { $0.id == id }) else { return card }
        let open = ActionButton("Open message", symbol: "bubble.left", height: 26) { [weak self] in
            guard let self, !busy else { return }
            inspectedMessage = id
            selectConversation(source.recipientID, thread: source.threadID)
        }
        open.isBordered = false
        open.isEnabled = !busy
        card.addArrangedSubview(open)
        return card
    }

    private func decisionCard(_ decision: SocietyDecision, in society: Society) -> NSView {
        let author = participantName(decision.author, in: society)
        let target = decision.target.map { participantName($0, in: society) } ?? ""
        let vote = decision.kind == .allocation ? "  ·  \(decision.approvals.count)/\(decision.voters.count / 2 + 1) approvals" : ""
        let state = decision.status.rawValue.capitalized
        return panelCard(decision.title, "\(state)\(vote)\n\(author) → \(target)\n\(decision.terms)")
    }

    private func taskCard(_ task: AgentTask, owner: String? = nil) -> NSView {
        let scope = task.privateChat ? "Private chat" : "Society chat"
        let subtitle = [task.status.rawValue.capitalized, owner ?? scope].joined(separator: "  ·  ")
        return panelCard(task.title, subtitle)
    }

    private func insightSection(for agent: Agent, in society: Society) -> NSStackView? {
        let insights = society.civic.insights.filter { $0.agent == agent.id }.suffix(20).reversed()
        let own = society.associations.filter { $0.members.contains(agent.id) }
        let tasks = society.tasks(for: agent.id, includePrivate: true).sorted { $0.updated > $1.updated }
        guard !insights.isEmpty || !own.isEmpty || !agent.memories.isEmpty || !agent.traits.isEmpty || !tasks.isEmpty else { return nil }
        let box = column(spacing: 8)
        if !tasks.isEmpty {
            box.addArrangedSubview(text("Tasks", size: 14, weight: .semibold))
            for task in tasks.prefix(20) { box.addArrangedSubview(taskCard(task)) }
        }
        if !own.isEmpty {
            box.addArrangedSubview(panelCard("Associations", own.map(\.name).joined(separator: "  ·  ")))
        }
        if !insights.isEmpty || !agent.memories.isEmpty || !agent.traits.isEmpty {
            box.addArrangedSubview(text("Memory and traits", size: 14, weight: .semibold))
        }
        for insight in insights {
            let source = society.messages.first { $0.id == insight.source }
            let scope = insight.privateChat ? "Private chat" : "Society chat"
            let date = insight.date.formatted(date: .abbreviated, time: .omitted)
            let citation = source.map { "\n\(scope) · \(date) · “\($0.text.prefix(146))”" } ?? "\n\(scope) · \(date)"
            box.addArrangedSubview(panelCard(insight.kind == .memory ? "Memory" : "Trait", insight.text + citation))
        }
        let earlier = Array(agent.memories.suffix(4)) + Array(agent.traits.suffix(4))
        if !earlier.isEmpty {
            box.addArrangedSubview(panelCard("Earlier notes", earlier.joined(separator: "\n")))
        }
        for view in box.arrangedSubviews { stretch(view, in: box) }
        return box
    }

    private func conversationDrawer(_ society: Society) -> NSView {
        let drawer = column(spacing: 9)
        drawer.edgeInsets = NSEdgeInsets(top: 15, left: 10, bottom: 10, right: 10)
        Palette.surface(drawer, color: Palette.sidebar, radius: 0)
        let compose = ActionButton("", symbol: "square.and.pencil", height: 33) { [weak self] in self?.startNewChat() }
        compose.isBordered = false
        compose.isEnabled = !busy
        compose.setAccessibilityLabel("New conversation")
        let close = ActionButton("", symbol: "xmark", height: 32) { [weak self] in
            guard let self else { return }
            rememberDraft()
            showsChats = false
            render()
        }
        close.setAccessibilityLabel("Hide conversation panel")
        close.isBordered = false
        let headerActions: [NSView] = compactDrawer ? [compose, close] : [compose]
        let top = row([text("Conversations", size: 14, weight: .semibold), horizontalSpace()] + headerActions, spacing: 4)
        drawer.addArrangedSubview(top)
        stretch(top, in: drawer)

        let list = column(spacing: 4)
        func add(_ button: ActionButton, selected: Bool, subtitle: String?) {
            button.subtitle = subtitle?.replacingOccurrences(of: "\n", with: " ")
            button.isBordered = false
            button.isCurrent = selected
            button.isEnabled = !busy
            list.addArrangedSubview(button)
            stretch(button, in: list)
        }

        let collective = society.messages.filter { $0.recipientID == nil }
        var threads = Dictionary(grouping: collective, by: \.threadID)
        if threads[nil] == nil { threads[nil] = [] }
        for item in threads.sorted(by: { ($0.value.last?.date ?? .distantPast) > ($1.value.last?.date ?? .distantPast) }) {
            let id = item.key
            let title = id == nil ? "Collective" : String((item.value.first?.text ?? "New chat").prefix(44))
            let entry = ActionButton(title, symbol: "bubble.left", leading: true, height: 45) { [weak self] in
                self?.selectConversation(nil, thread: id)
            }
            add(entry, selected: showConversation && recipient == nil && threadID == id,
                subtitle: item.value.last?.text ?? "Society chat")
        }

        var latest: [UUID: Message] = [:]
        for message in society.messages {
            if let recipient = message.recipientID { latest[recipient] = message }
        }
        var ids = Set(latest.keys)
        if let recipient { ids.insert(recipient) }
        let people = ids.compactMap { profile($0, in: society) }.sorted {
            (latest[$0.id]?.date ?? .distantFuture) > (latest[$1.id]?.date ?? .distantFuture)
        }
        for agent in people {
            let item = ActionButton(agent.name, mascot: agent.mascot,
                                    coloredMascot: coloredMascots, leading: true, height: 47) { [weak self] in
                self?.selectConversation(agent.id)
            }
            let archived = !society.agents.contains { $0.id == agent.id }
            add(item, selected: recipient == agent.id, subtitle: archived ? "Archived" : latest[agent.id]?.text ?? "Direct message")
        }
        let scrolling = scroll(list, indicator: false)
        drawer.addArrangedSubview(scrolling)
        stretch(scrolling, in: drawer)
        return drawer
    }

    private func conversation(_ messages: [Message], society: Society, composer: NSStackView, in shell: NSStackView)
        -> (dock: NSView, timeline: NSView) {
        let history = column(spacing: 14)
        var sourceRow: NSView?
        for message in messages {
            let agent = message.agentID.flatMap { profile($0, in: society) }
            let target = message.addressedAgentID.flatMap { profile($0, in: society)?.name }
            let queued = society.civic.outbox.contains { $0.id == message.id && $0.status == .queued }
            let row = addMessage(message.text, from: agent, addressing: target, to: history,
                                 animated: revealedMessage == message.id || inspectedMessage == message.id, queued: queued)
            if inspectedMessage == message.id { sourceRow = row }
        }
        let jobs = Dictionary(uniqueKeysWithValues: society.civic.outbox.map { ($0.id, $0) })
        let usage = society.usage(recipientID: recipient, threadID: threadID)
        if usage.requests > 0 {
            let tokens = usage.reportedRequests > 0 ? "  ·  \(usage.input) in / \(usage.output) out" : ""
            let coverage = usage.reportedRequests < usage.requests ? "  ·  partial usage" : ""
            let meter = text("\(usage.requests) requests" + tokens + coverage, size: 11,
                             color: Palette.muted, centered: true)
            history.insertArrangedSubview(meter, at: 0)
            stretch(meter, in: history)
        }
        for message in messages where jobs[message.id]?.status.canRetry == true {
            guard let job = jobs[message.id] else { continue }
            let label = text(job.error ?? "Reply paused.", size: 11, color: Palette.muted)
            let retry = ActionButton(job.status == .stopped ? "Continue" : "Retry", symbol: "arrow.clockwise", height: 29) { [weak self] in
                self?.retryTurn(message.id, societyID: society.id)
            }
            retry.isBordered = false
            retry.isEnabled = !busy
            let status = row([label, horizontalSpace(), retry])
            history.addArrangedSubview(status)
            stretch(status, in: history)
        }
        for message in unsavedOutgoing where !messages.contains(where: { $0.id == message.id }) {
            addMessage(message.text, from: nil, to: history, animated: false, queued: true)
        }
        if pendingMessage != nil {
            let label = liveTurn != nil ? "Agents are discussing…" : "Waiting for a reply…"
            let status = text(label, size: 12, color: Palette.muted)
            let stop = ActionButton("Stop", symbol: "stop.fill", height: 30) { [weak self] in self?.chatTask?.cancel() }
            stop.isBordered = false
            stop.isEnabled = chatTask?.isCancelled == false
            let activity = row([status, horizontalSpace(), stop])
            history.addArrangedSubview(activity)
            stretch(activity, in: history)
        }
        revealedMessage = nil
        let timeline = NSView()
        shell.addArrangedSubview(timeline)
        stretch(timeline, in: shell)
        timeline.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        let transcript = scroll(history, inset: 15, indicator: false)
        place(transcript, in: timeline, width: 645)
        inspectedMessage = nil
        DispatchQueue.main.async { [weak transcript, weak sourceRow] in
            guard let transcript, let document = transcript.documentView else { return }
            transcript.layoutSubtreeIfNeeded()
            let height = transcript.contentView.bounds.height
            let bottom = max(0, document.bounds.height - height)
            let target = sourceRow.map { row in row.convert(row.bounds, to: document).midY - height / 2 } ?? bottom
            transcript.contentView.scroll(to: NSPoint(x: 0, y: min(bottom, max(0, target))))
            transcript.reflectScrolledClipView(transcript.contentView)
        }

        let dock = NSView()
        shell.addArrangedSubview(dock)
        stretch(dock, in: shell)
        let controls = column([composer], spacing: 0)
        controls.edgeInsets = NSEdgeInsets(top: 5, left: 0, bottom: 11, right: 0)
        stretch(composer, in: controls)
        place(controls, in: dock, width: 590)
        return (dock, timeline)
    }

    private struct ComposerSlide {
        let centerInWindow: CGPoint
        var started: CFTimeInterval?
        let canvas: (image: NSImage, frameInWindow: CGRect)?
        static let duration: CFTimeInterval = 0.52
    }

    private var composerSlide: ComposerSlide?
    private weak var composerSurface: NSView?
    private weak var workspaceBoard: MascotView?

    private func captureWorkspace() -> (image: NSImage, frameInWindow: CGRect)? {
        guard let board = workspaceBoard, !board.bounds.isEmpty,
              let bitmap = board.bitmapImageRepForCachingDisplay(in: board.bounds) else { return nil }
        board.cacheDisplay(in: board.bounds, to: bitmap)
        let image = NSImage(size: board.bounds.size)
        image.addRepresentation(bitmap)
        return (image, board.convert(board.bounds, to: nil))
    }

    private func transitionToConversation(in root: NSView, shell: NSView, dock: NSView, timeline: NSView) {
        guard var slide = composerSlide, let surface = composerSurface, let parent = dock.superview else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        dock.wantsLayer = true
        guard let layer = dock.layer else { return }

        // Start at the first laid-out frame and keep that clock when a reply redraws the chat.
        let now = CACurrentMediaTime()
        let start = slide.started ?? now
        guard now - start < ComposerSlide.duration else {
            composerSlide = nil
            return
        }
        slide.started = start
        composerSlide = slide
        let source = parent.convertToLayer(parent.convert(slide.centerInWindow, from: nil))
        let destination = parent.convertToLayer(surface.convert(
            CGPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: parent))
        let motion = CABasicAnimation(keyPath: "position")
        motion.fromValue = CGPoint(x: layer.position.x + source.x - destination.x,
                                   y: layer.position.y + source.y - destination.y)
        motion.toValue = layer.position
        motion.beginTime = layer.convertTime(start, from: nil)
        motion.duration = ComposerSlide.duration
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 0.72, 0.26, 1)
        layer.add(motion, forKey: "composerSlide")

        if let canvas = slide.canvas {
            let outgoing = NSImageView(image: canvas.image)
            outgoing.imageScaling = .scaleAxesIndependently
            outgoing.frame = root.convert(canvas.frameInWindow, from: nil)
            outgoing.setAccessibilityHidden(true)
            root.addSubview(outgoing, positioned: .below, relativeTo: shell)
            outgoing.wantsLayer = true
            if let backdrop = outgoing.layer {
                backdrop.opacity = 0
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.beginTime = backdrop.convertTime(start, from: nil)
                fade.duration = 0.37
                fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
                backdrop.add(fade, forKey: "canvasFade")
            }
            let remaining = max(0, start + ComposerSlide.duration - CACurrentMediaTime())
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self, weak outgoing] in
                outgoing?.removeFromSuperview()
                if self?.composerSlide?.started == start { self?.composerSlide = nil }
            }
        }

        timeline.wantsLayer = true
        if let transcript = timeline.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.beginTime = transcript.convertTime(start + 0.11, from: nil)
            fade.duration = 0.38
            fade.fillMode = .backwards
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            transcript.add(fade, forKey: "transcriptFade")
        }
    }

    @discardableResult
    private func addMessage(_ message: String, from agent: Agent?, addressing target: String? = nil,
                            to history: NSStackView, animated: Bool, queued: Bool = false) -> NSView {
        let body = text(message, size: 14)
        body.isSelectable = true
        let heading = (agent?.name ?? (queued ? "You  ·  Queued" : "You")) + (target.map { "  →  " + $0 } ?? "")
        let name = text(heading, size: 11, weight: .semibold, color: Palette.muted)
        let bubble = column([name, body], spacing: 4)
        bubble.edgeInsets = NSEdgeInsets(top: 8, left: 11, bottom: 9, right: 11)
        Palette.surface(bubble, color: agent == nil ? Palette.field : Palette.panel, radius: 13)
        stretch(body, in: bubble)
        let line = row(spacing: 7)
        line.alignment = .top
        if let agent {
            let face = portrait(agent, size: 26)
            line.addArrangedSubview(face)
            line.addArrangedSubview(bubble)
            line.addArrangedSubview(horizontalSpace())
            if animated { face.nod() }
        } else {
            line.addArrangedSubview(horizontalSpace())
            line.addArrangedSubview(bubble)
        }
        history.addArrangedSubview(line)
        stretch(line, in: history)
        bubble.widthAnchor.constraint(lessThanOrEqualTo: line.widthAnchor, multiplier: agent == nil ? 0.82 : 0.85).isActive = true
        if animated { reveal(line, duration: 0.32, offset: CGPoint(x: -8, y: -3)) }
        return line
    }

    private func messageComposer(_ society: Society, peer: Agent?, floating: Bool) -> NSStackView {
        let group = column(spacing: 6)
        let box = column(spacing: 10)
        box.edgeInsets = NSEdgeInsets(top: 13, left: 13, bottom: 8, right: 13)
        let glass = glassComposerSurface(box)
        composerSurface = glass
        group.addArrangedSubview(glass)
        stretch(glass, in: group)

        let (inputScroll, input) = NSTextView.scrollableTextViewWithComposer()
        input.string = stagedInput
        input.placeholder = peer.map { "Message " + $0.name + "…" }
            ?? (floating ? "Give the society a task…" : "Message the society…")
        input.isEditable = chatInputAvailable
        inputScroll.hasVerticalScroller = false
        input.setAccessibilityLabel(peer.map { "Message " + $0.name } ?? "Message the society")
        let inputHeight = inputScroll.heightAnchor.constraint(equalToConstant: 26)
        inputHeight.isActive = true
        let measure = { [weak input, weak inputHeight] in
            guard let input, let inputHeight else { return }
            let height = input.requiredHeight()
            if abs(inputHeight.constant - height) > 0.5 { inputHeight.constant = height }
        }
        input.onWidthChange = measure
        box.addArrangedSubview(inputScroll)
        stretch(inputScroll, in: box)
        composerInput = input
        input.onFocus = { [weak box] focused in
            if let layer = box?.layer {
                let shade = focused ? Palette.neutral(0.126, 0.935) : Palette.neutral(0.107, 0.951)
                layerColor(layer, key: "backgroundColor", to: shade.withAlphaComponent(0.975).cgColor)
            }
        }

        let effective = peer?.model ?? society.model
        let picker = ModelPicker(items: modelOptions(including: effective), selected: effective) { [weak self] model in
            guard let self else { return }
            rememberDraft()
            var changed = society
            if let peer, let index = changed.agents.firstIndex(where: { $0.id == peer.id }) {
                changed.agents[index].model = model
            } else {
                changed.model = model
            }
            let revised = changed
            perform { try await self.store(revised) }
        }
        picker.compact = true
        picker.toolbarStyle = true
        picker.controlHeight = 32
        workspacePicker = picker
        picker.isEnabled = !busy
        picker.setAccessibilityLabel("Model")
        input.submit = { [weak self] value in
            self?.send(value, society: society, fromFloatingComposer: floating)
        }
        let send = ActionButton("", prominent: chatInputAvailable, symbol: "arrow.up", height: 37) { [weak self, weak input] in
            if let input { self?.send(input.string, society: society, fromFloatingComposer: floating) }
        }
        send.setAccessibilityLabel("Send message")
        send.toolTip = "Send message"
        send.isEnabled = chatInputAvailable && !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        input.onTextChange = { [weak self, weak send] value in
            measure()
            send?.isEnabled = self?.chatInputAvailable == true && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let enabled = society.civic.plugins ?? SocietyPlugins()
        let attachmentOptions = [SocietyPlugin.files, .vision, .ocr].filter { $0.isEnabled(in: enabled) }
        var actions: [NSView] = [picker]
        if !attachmentOptions.isEmpty {
            let attach = ActionButton("", symbol: "paperclip", height: 32) { [weak self] in
                self?.attachFile(using: attachmentOptions, in: society, peer: peer)
            }
            attach.isBordered = false
            attach.isEnabled = chatInputAvailable
            attach.setAccessibilityLabel("Attach file")
            attach.toolTip = "Attach file"
            actions.append(attach)
        }
        actions += [horizontalSpace(), send]
        let toolbar = row(actions)
        box.addArrangedSubview(toolbar)
        stretch(toolbar, in: box)
        let shortcut = "Return to send  ·  Shift–Return for a new line"
        input.setAccessibilityHelp(shortcut)
        if floating { input.toolTip = shortcut }
        if !floating || !notice.isEmpty {
            let hint = text(notice.isEmpty ? shortcut : notice, size: 11, color: Palette.muted, centered: true)
            group.addArrangedSubview(hint)
            stretch(hint, in: group)
        }
        return group
    }

    private func modelOptions(including model: String?) -> [String] {
        Array(Set(models + (model.map { [$0] } ?? []))).sorted()
    }

    private func selectConversation(_ agent: UUID?, thread: UUID? = nil) {
        guard !busy else { return }
        rememberDraft()
        composerSlide = nil
        recipient = agent
        threadID = thread
        navigationDirection = 1
        showConversation = true
        refocusComposer = agent != nil
        stagedInput = drafts[draftKey] ?? ""
        notice = ""
        render(animated: true)
    }

    private func goHome() {
        guard !busy else { return }
        editor = nil
        rememberDraft()
        recipient = nil
        threadID = nil
        stagedInput = drafts[draftKey] ?? ""
        showConversation = false
        navigationDirection = -1
        notice = ""
        if current == nil { go(.projects) }
        else if page == .workspace { render(animated: true) }
        else { go(.workspace) }
    }

    private var pendingMessage: Message?
    private var unsavedOutgoing: [Message] = []
    private var outgoingWriter: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?
    private var chatInputAvailable: Bool {
        !busy || chatTask?.isCancelled == false || !unsavedOutgoing.isEmpty
    }

    private func attachFile(using options: [SocietyPlugin], in society: Society, peer: Agent?) {
        guard chatInputAvailable, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Send to DeepSeek"
        panel.message = "Choose a file for DeepSeek to process."
        let picker = NSPopUpButton()
        picker.addItems(withTitles: options.map(\.title))
        if options.count > 1 {
            panel.accessoryView = picker
            panel.isAccessoryViewDisclosed = true
        }
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            let plugin = options[max(0, picker.indexOfSelectedItem)]
            let slot = (peer?.connection ?? society.connection).slot
            self.rememberDraft()
            let key = self.draftKey
            self.perform {
                let content = try await self.core.prepareAttachment(at: url, mode: plugin.rawValue, slot: slot)
                let insert: String
                if plugin == .ocr { insert = "Recognized text from \(url.lastPathComponent):\n\(content)" }
                else { insert = "[Attachment: \(url.lastPathComponent)] \(content)" }
                let existing = self.drafts[key] ?? ""
                let draft = existing.isEmpty ? insert : existing + "\n\n" + insert
                self.drafts[key] = draft
                if self.draftKey == key { self.stagedInput = draft }
                self.refocusComposer = true
            }
        }
    }

    private func send(_ value: String, society: Society, fromFloatingComposer: Bool) {
        let prompt = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, chatInputAvailable, page == .workspace, editor == nil,
              current == society.id, !society.agents.isEmpty else { return }
        let message = Message(recipientID: recipient, threadID: threadID, text: prompt)
        let id = society.id
        stagedInput = ""
        drafts.removeValue(forKey: draftKey)
        composerSelection = nil
        refocusComposer = true
        if fromFloatingComposer, let surface = composerSurface,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.contentView?.layoutSubtreeIfNeeded()
            let center = surface.convert(CGPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
            composerSlide = ComposerSlide(centerInWindow: center, started: nil, canvas: captureWorkspace())
        }
        showConversation = true
        busy = true
        notice = ""
        unsavedOutgoing.append(message)
        render()

        let previous = outgoingWriter
        outgoingWriter = Task {
            await previous?.value
            do {
                try await updateSociety(id) { value in
                    value.messages.append(message)
                    value.civic.outbox.append(OutgoingTurn(messageID: message.id))
                }
            } catch {
                preserveChatDraft()
                stagedInput = [message.text, stagedInput].filter { !$0.isEmpty }.joined(separator: "\n\n")
                drafts[draftKey] = stagedInput
                notice = "Couldn’t save the message. " + error.localizedDescription
            }
            unsavedOutgoing.removeAll { $0.id == message.id }
            if unsavedOutgoing.isEmpty { outgoingWriter = nil }
            if chatTask == nil, !hasQueuedTurn(in: id) { busy = !unsavedOutgoing.isEmpty }
            preserveChatDraftUnlessRestoring(message.id)
            startChatWorker(in: id)
            render()
        }
    }

    private func preserveChatDraftUnlessRestoring(_ messageID: UUID) {
        if active?.messages.contains(where: { $0.id == messageID }) == true {
            preserveChatDraft()
        } else {
            refocusComposer = true
            composerSelection = nil
        }
    }

    private func retryTurn(_ messageID: UUID, societyID: UUID) {
        guard !busy, active?.id == societyID,
              let restored = active?.messages.first(where: { $0.id == messageID }),
              restored.recipientID.map({ id in active?.agents.contains(where: { $0.id == id }) == true }) ?? true
        else { return }
        preserveChatDraft()
        busy = true
        recipient = restored.recipientID
        threadID = restored.threadID
        stagedInput = drafts[draftKey] ?? ""
        showConversation = true
        refocusComposer = true
        composerSelection = nil
        notice = ""
        render()
        Task {
            do {
                try await updateSociety(societyID) { value in
                    guard let index = value.civic.outbox.firstIndex(where: { $0.id == messageID && $0.status.canRetry })
                    else { return }
                    value.civic.outbox[index].status = .queued
                    value.civic.outbox[index].error = nil
                }
                startChatWorker(in: societyID)
            } catch { notice = error.localizedDescription }
            if chatTask == nil { busy = false }
            render()
        }
    }

    private func preserveChatDraft() {
        rememberDraft()
        if let input = composerInput, window.firstResponder === input {
            refocusComposer = true
            composerSelection = input.selectedRange()
        }
    }

    private func hasQueuedTurn(in id: UUID) -> Bool {
        nextQueuedTurn(in: id) != nil
    }

    private func nextQueuedTurn(in id: UUID) -> Message? {
        guard let society = societies.first(where: { $0.id == id }) else { return nil }
        let queued = Set(society.civic.outbox.filter { $0.status == .queued }.map(\.id))
        return society.messages(recipientID: recipient, threadID: threadID).first { queued.contains($0.id) }
    }

    private func startChatWorker(in societyID: UUID) {
        guard chatTask == nil, hasQueuedTurn(in: societyID) else { return }
        busy = true
        chatTask = Task {
            defer {
                preserveChatDraft()
                pendingMessage = nil
                liveTurn = nil
                chatTask = nil
                busy = !unsavedOutgoing.isEmpty
                render()
            }
            do {
                while !Task.isCancelled, let message = nextQueuedTurn(in: societyID) {
                    try await deliver(message, in: societyID)
                }
                if Task.isCancelled {
                    await outgoingWriter?.value
                    let selectedRecipient = recipient
                    let selectedThread = threadID
                    try await updateSociety(societyID) { value in
                        let ids = Set(value.messages(recipientID: selectedRecipient, threadID: selectedThread).map(\.id))
                        for index in value.civic.outbox.indices where ids.contains(value.civic.outbox[index].id) &&
                            value.civic.outbox[index].status == .queued {
                            value.civic.outbox[index].status = .stopped
                            value.civic.outbox[index].error = "Paused by you."
                        }
                    }
                }
            } catch {
                notice = "Couldn’t update the conversation. " + error.localizedDescription
            }
        }
    }

    private func deliver(_ message: Message, in societyID: UUID) async throws {
        preserveChatDraft()
        pendingMessage = message
        liveTurn = nil
        notice = ""
        render()
        let stored = try await updateSociety(societyID) { value in
            if let index = value.civic.outbox.firstIndex(where: { $0.id == message.id }) {
                value.civic.outbox[index].status = .running
                value.civic.outbox[index].attempts += 1
            }
        }
        var context = stored
        let after = stored.messages.drop(while: { $0.id != message.id }).dropFirst()
        let unfinished = Set(stored.civic.outbox.filter { $0.status != .completed }.map(\.id))
        let future = Set(after.map(\.id)).intersection(unfinished)
        context.messages.removeAll { future.contains($0.id) }
        let continuous = stored.civic.requestLimit == 0 && message.recipientID == nil
        let meter = RequestMeter(limit: stored.civic.requestLimit == 0 ? 12 : stored.civic.requestLimit)

        let outcome: (reply: Society?, error: String?)
        do {
            let revised = try await engine.respond(to: message, in: context, meter: meter) { [weak self] progress in
                await self?.presentTurn(progress)
            }
            outcome = (revised, nil)
        } catch {
            outcome = (liveTurn, error.localizedDescription)
        }
        let stopped = Task.isCancelled
        let latestReply = outcome.reply?.messages.last { $0.inReplyTo == message.id }
        let hasHandoff = latestReply?.discussionHandoff != nil
        let canAutoContinue = continuous && page == .workspace && active?.id == societyID && recipient == message.recipientID &&
            threadID == message.threadID && unsavedOutgoing.isEmpty
        let usage = await meter.usage
        let originalIDs = Set(context.messages.map(\.id))
        let replies = outcome.reply?.messages.filter { !originalIDs.contains($0.id) } ?? []
        let reply = outcome.reply
        let saved = try await updateSociety(societyID) { latest in
            if let reply {
                latest.agents = reply.agents
                latest.associations = reply.associations
                var social = reply.civic
                let current = latest.civic
                social.outbox = current.outbox
                social.revision = current.revision
                social.requestLimit = current.requestLimit
                social.plugins = current.plugins
                latest.civic = social
                if let latestReply, let index = latest.messages.firstIndex(where: { $0.id == latestReply.id }) {
                    latest.messages[index].discussionHandoff = latestReply.discussionHandoff
                }
                if let index = latest.messages.lastIndex(where: { $0.id == message.id || $0.inReplyTo == message.id }) {
                    latest.messages.insert(contentsOf: replies, at: index + 1)
                }
            }
            if let index = latest.civic.outbox.firstIndex(where: { $0.id == message.id }) {
                latest.civic.outbox[index].usage.add(usage)
                let otherQueued = latest.civic.outbox.contains { $0.id != message.id && $0.status == .queued }
                let shouldStop = stopped || Task.isCancelled
                let state: OutgoingTurn.Status
                let failure: String?
                if shouldStop {
                    state = .stopped
                    failure = "Stopped by you."
                } else if let error = outcome.error {
                    state = .failed
                    failure = error
                } else if hasHandoff && canAutoContinue && !otherQueued {
                    state = .queued
                    failure = nil
                } else if hasHandoff {
                    state = .stopped
                    failure = otherQueued ? "Discussion paused for your next message." : "Discussion paused. A reply is still open."
                } else {
                    state = .completed
                    failure = nil
                }
                latest.civic.outbox[index].status = state
                latest.civic.outbox[index].error = failure
            }
        }
        if let last = replies.last, last.id != liveTurn?.messages.last?.id { revealedMessage = last.id }
        if replies.isEmpty && latestReply == nil && message.recipientID == nil &&
            saved.civic.outbox.first(where: { $0.id == message.id })?.status == .completed {
            notice = "No agent volunteered for this task."
        }
        pendingMessage = nil
        liveTurn = nil
    }

    private func presentTurn(_ progress: Society) {
        guard pendingMessage != nil else { return }
        liveTurn = progress
        guard busy, page == .workspace, current == progress.id, !Task.isCancelled else { return }
        preserveChatDraft()
        revealedMessage = progress.messages.last?.id
        render()
    }

    private final class AgentEditor {
        var agent: Agent
        let society: Society?
        let isNew: Bool
        var separateKey: Bool

        init(agent: Agent, society: Society?, isNew: Bool) {
            self.agent = agent
            self.society = society
            self.isNew = isNew
            separateKey = agent.connection != nil
        }
    }

    private func edit(_ agent: Agent, in society: Society?, isNew: Bool = false) {
        guard !busy else { return }
        rememberDraft()
        notice = ""
        editor = AgentEditor(agent: agent, society: society, isNew: isNew)
        render(animated: true)
    }

    private func agentEditor(_ session: AgentEditor, in root: NSView) {
        let agent = session.agent
        let preview = portrait(agent, size: 87)
        let name = InlineNameField(agent.name, label: "Rename agent", size: 25, centered: true) { [weak session] value in
            session?.agent.name = value
        }
        name.isEnabled = !busy
        let focus = agent.discussionFocus.label
        let subtitle = text(focus + "  ·  " + (agent.model ?? "Society default model"),
                            size: 13, color: Palette.muted, centered: true)
        let identity = column([preview, name, subtitle], spacing: 5)
        identity.alignment = .centerX
        identity.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 10, right: 10)
        stretch(name, in: identity)
        stretch(subtitle, in: identity)
        identity.setCustomSpacing(7, after: preview)

        let (instructionsBox, instructions) = editMemo(agent.instructions, label: "User instructions")
        let (notesBox, notes) = editMemo(agent.userNote, label: "Private user note")
        let overrideKey = NSSecureTextField()
        overrideKey.placeholderString = "DeepSeek API key"
        overrideKey.setAccessibilityLabel("Agent API key")

        let shape = ModelPicker(items: Shape.allCases.map(\.rawValue), selected: agent.mascot.shape.rawValue) { [weak preview, weak session] item in
            guard let session, let value = Shape(rawValue: item) else { return }
            session.agent.mascot.shape = value
            preview?.agents = [session.agent]
            preview?.nod()
        }
        shape.compact = true
        shape.controlHeight = 32
        touchShapePicker = shape
        shape.setAccessibilityLabel("Mascot shape")
        func finishName(_ tint: Tint) -> String {
            coloredMascots ? tint.rawValue.capitalized : Palette.toneName(tint)
        }
        let tones = Tint.allCases.map(finishName)
        let tone = ModelPicker(items: tones, selected: finishName(agent.mascot.tint)) { [weak preview, weak session] item in
            guard let session, let index = tones.firstIndex(of: item) else { return }
            session.agent.mascot.tint = Tint.allCases[index]
            preview?.agents = [session.agent]
            preview?.nod()
        }
        tone.compact = true
        tone.controlHeight = 32
        touchTonePicker = tone
        tone.setAccessibilityLabel("Mascot tone")

        let inherited = "Society default"
        let model = ModelPicker(items: [inherited] + modelOptions(including: agent.model), selected: agent.model ?? inherited)
        model.compact = true
        model.controlHeight = 32
        model.onChange = { [weak subtitle] value in
            subtitle?.stringValue = focus + "  ·  " + (value == inherited ? "Society default model" : value)
        }
        model.setAccessibilityLabel("Model")
        let keyChoice = ModelPicker(items: ["Use society key", "Use a separate key"],
                                    selected: session.separateKey ? "Use a separate key" : "Use society key")
        keyChoice.compact = true
        keyChoice.controlHeight = 32
        keyChoice.setAccessibilityLabel("API key source")

        let keyField = fieldSurface(overrideKey, height: 35)
        keyField.isHidden = !session.separateKey
        let form = column(spacing: 0)
        form.edgeInsets = NSEdgeInsets(top: 2, left: 13, bottom: 2, right: 13)
        Palette.surface(form, color: Palette.panel, radius: 13)
        for (index, item) in [
            ("Shape", shape),
            ("Color", tone),
            ("Model", model),
            ("API key", keyChoice)
        ].enumerated() {
            if index > 0 {
                let line = separator(horizontal: true)
                form.addArrangedSubview(line)
                stretch(line, in: form)
            }
            let label = text(item.0, size: 12, color: Palette.muted)
            label.widthAnchor.constraint(equalToConstant: 78).isActive = true
            let field = row([label, horizontalSpace(), item.1], spacing: 8)
            field.heightAnchor.constraint(equalToConstant: 39).isActive = true
            let width = item.1.widthAnchor.constraint(greaterThanOrEqualToConstant: 132)
            width.priority = .defaultHigh
            width.isActive = true
            form.addArrangedSubview(field)
            stretch(field, in: form)
        }
        let keyGroup = column([keyField], spacing: 5)
        keyGroup.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 9, right: 0)
        stretch(keyField, in: keyGroup)
        if let connection = session.agent.connection {
            let note = text("Leave blank to keep the current key.", size: 11, color: Palette.muted)
            var unlocking = false
            let unlock = ActionButton("Unlock key", height: 28) { [weak self, weak note] in
                guard let self, let note, !busy, !unlocking else { return }
                unlocking = true
                note.stringValue = "Checking saved key…"
                Task {
                    defer { unlocking = false }
                    do {
                        _ = try await self.engine.unlockModels(connection: connection)
                        note.stringValue = "Key unlocked for this session."
                    } catch {
                        note.stringValue = error.localizedDescription
                    }
                }
            }
            unlock.isBordered = false
            unlock.isEnabled = !busy
            let keyControls = row([horizontalSpace(), unlock], spacing: 8)
            for view in [keyControls, note] {
                keyGroup.addArrangedSubview(view)
                stretch(view, in: keyGroup)
            }
        }
        keyGroup.isHidden = !session.separateKey
        keyChoice.onChange = { [weak session, weak keyGroup, weak keyField] option in
            guard let session, let keyGroup, let keyField else { return }
            session.separateKey = option == "Use a separate key"
            keyField.isHidden = !session.separateKey
            keyGroup.isHidden = !session.separateKey
            if !keyGroup.isHidden { reveal(keyGroup, duration: 0.19) }
        }
        form.addArrangedSubview(keyGroup)
        stretch(keyGroup, in: form)

        let notesPanel = column(spacing: 6)
        notesPanel.edgeInsets = NSEdgeInsets(top: 8, left: 13, bottom: 4, right: 13)
        Palette.surface(notesPanel, color: Palette.panel, radius: 13)
        for (label, field) in [("User instructions", instructionsBox), ("Private user note", notesBox)] {
            notesPanel.addArrangedSubview(text(label, size: 11, weight: .medium, color: Palette.muted))
            notesPanel.addArrangedSubview(field)
            stretch(field, in: notesPanel)
        }
        let holder = column([identity, form, notesPanel], spacing: 11)
        if let source = session.society,
           let latest = societies.first(where: { $0.id == source.id }),
           let insights = insightSection(for: agent, in: latest) {
            holder.addArrangedSubview(insights)
        }
        for view in holder.arrangedSubviews { stretch(view, in: holder) }
        if !notice.isEmpty {
            let status = text(notice, size: 12, color: Palette.muted)
            holder.addArrangedSubview(status)
            stretch(status, in: holder)
        }

        let cancel = ActionButton("Back", symbol: "chevron.left", height: 41) { [weak self] in
            guard let self else { return }
            editor = nil
            notice = ""
            navigationDirection = -1
            render(animated: true)
        }
        cancel.isEnabled = !busy
        let save = ActionButton(busy ? "Saving…" : session.isNew ? "Add agent" : "Done", prominent: true, height: 42) { [weak self, weak session] in
            guard let self, let session else { return }
            session.agent.name = name.editedName
            session.agent.instructions = instructions.string
            session.agent.userNote = notes.string
            session.agent.model = model.titleOfSelectedItem == inherited ? nil : model.titleOfSelectedItem
            let secret = session.separateKey ? overrideKey.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !session.separateKey { session.agent.connection = nil }
            if session.separateKey, session.agent.connection == nil, secret.isEmpty {
                notice = "Enter the separate DeepSeek key."
                render()
                return
            }
            perform {
                var edited = session.agent
                if !secret.isEmpty {
                    let connection = Connection(slot: "deepseek.agent." + agent.id.uuidString)
                    let available = try await self.engine.connect(secret, connection: connection)
                    if let selected = edited.model, !available.contains(selected) { edited.model = nil }
                    edited.connection = connection
                }
                if let original = session.society {
                    var updated = self.societies.first { $0.id == original.id } ?? original
                    if session.isNew { updated.agents.append(edited) }
                    else if let index = updated.agents.firstIndex(where: { $0.id == edited.id }) {
                        updated.agents[index] = edited
                    }
                    try await self.store(updated)
                } else if let index = self.draftAgents.firstIndex(where: { $0.id == edited.id }) {
                    self.draftAgents[index] = edited
                }
                self.editor = nil
            }
        }
        save.isEnabled = !busy
        let header = row([cancel, horizontalSpace(), save])
        header.edgeInsets = NSEdgeInsets(top: 7, left: 14, bottom: 7, right: 14)
        header.heightAnchor.constraint(equalToConstant: 55).isActive = true
        if !session.isNew {
            let remove = ActionButton("Remove agent", symbol: "trash", height: 40) { [weak self, weak session] in
                guard let session else { return }
                self?.confirmRemoval(session)
            }
            remove.destructive = true
            remove.isBordered = false
            remove.isEnabled = !busy
            holder.addArrangedSubview(remove)
            stretch(remove, in: holder)
        }
        let body = NSView()
        place(scroll(holder, inset: 11, indicator: false), in: body, width: 515)
        let shell = column([header, separator(horizontal: true), body], spacing: 0)
        place(shell, in: root)
        for view in shell.arrangedSubviews { stretch(view, in: shell) }
    }

    private func confirmRemoval(_ session: AgentEditor) {
        guard !busy else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove " + session.agent.name + "?"
        alert.informativeText = session.society == nil ? "This agent will be removed from the draft roster."
            : "This removes the agent and its scheduled actions. Existing messages remain in the project."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Agent").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self, weak session] response in
            guard response == .alertSecondButtonReturn, let self, let session else { return }
            if let original = session.society {
                perform {
                    guard var updated = self.societies.first(where: { $0.id == original.id }) else { return }
                    updated.removeAgent(session.agent.id)
                    try await self.store(updated)
                    self.editor = nil
                    self.alarmRetries.removeValue(forKey: session.agent.id)
                    self.drafts.removeValue(forKey: self.draftKey)
                    self.recipient = nil
                    self.threadID = nil
                    self.stagedInput = ""
                    self.showConversation = false
                }
            } else {
                self.draftAgents.removeAll { $0.id == session.agent.id }
                self.editor = nil
                self.render(animated: true)
            }
        }
    }

    private func editMemo(_ value: String, label: String) -> (NSScrollView, ComposerText) {
        let (view, input) = NSTextView.scrollableTextViewWithComposer()
        input.string = value
        input.placeholder = label == "User instructions" ? "How should this agent work?" : "Only visible to you"
        input.textContainerInset = .zero
        input.textContainer?.lineFragmentPadding = 0
        input.minSize = NSSize(width: 0, height: 35)
        input.setAccessibilityLabel(label)
        view.heightAnchor.constraint(equalToConstant: label == "Private user note" ? 36 : 41).isActive = true
        view.hasVerticalScroller = false
        return (view, input)
    }

    private weak var touchShapePicker: ModelPicker?
    private weak var touchTonePicker: ModelPicker?

    private func updateTouchBar() {
        let bar = NSTouchBar()
        bar.delegate = self
        let key: String
        if editor != nil { key = "customize" }
        else if page == .roster { key = "roster" }
        else if page == .workspace { key = "agents" }
        else { window.touchBar = nil; return }
        bar.defaultItemIdentifiers = [NSTouchBarItem.Identifier("com.agentrepublic." + key)]
        window.touchBar = bar
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let controls: [NSButton]
        if identifier.rawValue.hasSuffix(".customize") {
            controls = [
                NSButton(title: "Shape", target: self, action: #selector(nextTouchShape)),
                NSButton(title: "Color", target: self, action: #selector(nextTouchColor)),
                NSButton(title: "Shuffle", target: self, action: #selector(shuffleTouchMascot))
            ]
        } else if identifier.rawValue.hasSuffix(".roster") {
            controls = [NSButton(title: "Add random agent", target: self, action: #selector(addTouchDraftAgent))]
        } else {
            guard active?.agents.isEmpty == false else { return nil }
            controls = [
                NSButton(title: "Previous agent", target: self, action: #selector(previousTouchAgent)),
                NSButton(title: "Workspace", target: self, action: #selector(openTouchWorkspace)),
                NSButton(title: "Next agent", target: self, action: #selector(nextTouchAgent))
            ]
        }
        for control in controls { control.isEnabled = !busy }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = row(controls)
        return item
    }

    private func advanceTouchPicker(_ picker: ModelPicker?, randomly: Bool = false) {
        guard !busy, let picker, picker.numberOfItems > 1 else { return }
        let current = max(picker.indexOfSelectedItem, 0)
        let shift = randomly ? Int.random(in: 1..<picker.numberOfItems) : 1
        picker.selectItem(at: (current + shift) % picker.numberOfItems)
        picker.invalidateIntrinsicContentSize()
        picker.needsDisplay = true
        if let title = picker.titleOfSelectedItem { picker.onChange?(title) }
    }

    @objc private func nextTouchShape() { advanceTouchPicker(touchShapePicker) }
    @objc private func nextTouchColor() { advanceTouchPicker(touchTonePicker) }
    @objc private func shuffleTouchMascot() {
        advanceTouchPicker(touchShapePicker, randomly: true)
        advanceTouchPicker(touchTonePicker, randomly: true)
    }

    @objc private func addTouchDraftAgent() {
        guard !busy, page == .roster else { return }
        draftAgents += MascotFactory.create(count: 1, alongside: draftAgents)
        render()
    }

    @objc private func openTouchWorkspace() { goHome() }
    @objc private func previousTouchAgent() { navigateTouchAgent(-1) }
    @objc private func nextTouchAgent() { navigateTouchAgent(1) }

    private func navigateTouchAgent(_ offset: Int) {
        guard !busy, let agents = active?.agents, !agents.isEmpty else { return }
        let index = agents.firstIndex { $0.id == recipient } ?? (offset > 0 ? -1 : 0)
        selectConversation(agents[(index + offset + agents.count) % agents.count].id)
    }

    private func replaceSociety(_ society: Society) {
        if let index = societies.firstIndex(where: { $0.id == society.id }) {
            if society.civic.revision >= societies[index].civic.revision { societies[index] = society }
        } else {
            societies.insert(society, at: 0)
        }
    }

    @discardableResult
    private func updateSociety(_ id: UUID, _ mutation: @Sendable (inout Society) throws -> Void) async throws -> Society {
        let society = try await library.update(id, mutation)
        replaceSociety(society)
        return society
    }

    private func store(_ society: Society) async throws {
        try await library.save(society)
        replaceSociety(society)
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = ""
        render()
        Task {
            defer { busy = false; render() }
            do { try await operation() }
            catch { notice = error.localizedDescription }
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    private struct AlarmResult {
        let society: UUID
        let agent: UUID
        let date: Date
        let message: Message
        let memories: [String]
        let traits: [String]
        let insights: [AgentInsight]
    }

    private var alarmRetries: [UUID: Date] = [:]
    private var awaitingAlarm = false
    private var completedAlarm: AlarmResult?

    @objc private func checkAlarms() {
        guard !busy, editor == nil, page == .workspace || page == .welcome else { return }
        if let result = completedAlarm {
            commitAlarm(result)
            return
        }
        guard !awaitingAlarm else { return }
        let now = Date()
        for society in societies {
            guard let agent = society.agents.first(where: { candidate in
                candidate.alarms.contains(where: { $0 <= now }) && (alarmRetries[candidate.id] ?? .distantPast) <= now
            }), let alarm = agent.alarms.first(where: { $0 <= now }) else { continue }
            awaitingAlarm = true
            alarmRetries[agent.id] = now.addingTimeInterval(300)
            Task {
                defer { awaitingAlarm = false }
                let revised = try? await engine.respond(
                    to: "Your scheduled wake-up is due. Follow up only if you have a useful update.",
                    in: society, recipient: agent.id, isAlarm: true)
                guard let revised, let message = revised.messages.last, message.id != society.messages.last?.id,
                      let changed = revised.agents.first(where: { $0.id == agent.id }) else { return }
                let result = AlarmResult(society: society.id, agent: agent.id, date: alarm, message: message,
                    memories: Array(changed.memories.dropFirst(agent.memories.count)), traits: Array(changed.traits.dropFirst(agent.traits.count)),
                    insights: revised.civic.insights.filter { $0.source == message.id })
                completedAlarm = result
                if !busy, editor == nil { commitAlarm(result) }
            }
            return
        }
    }

    private func commitAlarm(_ result: AlarmResult) {
        completedAlarm = nil
        guard var currentSociety = societies.first(where: { $0.id == result.society }),
              let index = currentSociety.agents.firstIndex(where: { $0.id == result.agent }),
              let alarm = currentSociety.agents[index].alarms.firstIndex(of: result.date) else {
            alarmRetries.removeValue(forKey: result.agent)
            return
        }
        currentSociety.agents[index].alarms.remove(at: alarm)
        for memory in result.memories where !currentSociety.agents[index].memories.contains(memory) {
            currentSociety.agents[index].memories.append(memory)
        }
        for trait in result.traits where !currentSociety.agents[index].traits.contains(trait) {
            currentSociety.agents[index].traits.append(trait)
        }
        currentSociety.messages.append(result.message)
        for insight in result.insights where !currentSociety.civic.insights.contains(where: {
            $0.agent == insight.agent && $0.kind == insight.kind && $0.text.caseInsensitiveCompare(insight.text) == .orderedSame
        }) {
            currentSociety.civic.insights.append(insight)
        }
        awaitingAlarm = true
        // Lock mutations only while committing the updated snapshot. The network operation runs in the background.
        busy = true
        Task {
            defer {
                busy = false
                awaitingAlarm = false
            }
            do {
                try await store(currentSociety)
                alarmRetries.removeValue(forKey: result.agent)
                busy = false
                if page == .workspace, current == result.society,
                   recipient == result.agent || showsChats {
                    rememberDraft()
                    if recipient == result.agent { revealedMessage = result.message.id }
                    render()
                }
            } catch {
                completedAlarm = result
            }
        }
    }

}

@MainActor
private extension NSTextView {
    static func scrollableTextViewWithComposer() -> (NSScrollView, ComposerText) {
        let input = ComposerText()
        input.isRichText = false
        input.font = .systemFont(ofSize: 15)
        input.textColor = Palette.ink
        input.insertionPointColor = Palette.accent
        input.drawsBackground = false
        input.textContainerInset = .zero
        input.textContainer?.lineFragmentPadding = 0
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.minSize = NSSize(width: 0, height: 24)
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.frame = NSRect(x: 0, y: 0, width: 300, height: 48)
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = input
        return (scroll, input)
    }
}
