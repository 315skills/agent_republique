import AppKit
import RepublicCore

@MainActor
final class RepublicController: NSObject, NSSearchFieldDelegate, NSTouchBarDelegate {
    enum Page { case welcome, mode, template, connections, roster, organization, preparing, workspace, settings, plugins, projects }
    enum WorkspaceMode: String, CaseIterable, Codable {
        case work, play

        var choice: SetupChoice {
            switch self {
            case .work: .init(title: "Work", detail: "A space for team projects", symbol: "square.grid.2x2")
            case .play: .init(title: "Game", detail: "A society sandbox", symbol: "gamecontroller")
            }
        }
    }

    enum SocietyTemplate: String, CaseIterable, Codable {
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

    struct SetupChoice {
        let title: String
        let detail: String
        let symbol: String
    }

    struct SetupPreferences: Codable {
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

    enum SocietyPlugin: String, CaseIterable {
        case files, vision, ocr, search, fetch, mcp, playwright

        var title: String {
            switch self {
            case .files: "Files"
            case .vision: "Vision"
            case .ocr: "OCR"
            case .search: "Web Search"
            case .fetch: "Web Fetch"
            case .mcp: "MCP Go SDK"
            case .playwright: "Playwright MCP"
            }
        }

        var detail: String {
            switch self {
            case .files: "Attach documents for agents to read."
            case .vision: "Analyze attached images or HTTPS image links."
            case .ocr: "Extract text from a scan or document into the chat draft."
            case .search: "Search with DeepSeek or the configured Jina provider."
            case .fetch: "Read public pages with DeepSeek or the configured Jina provider."
            case .mcp:
                ProcessInfo.processInfo.environment["AGENT_REPUBLIQUE_MCP_URL"] != nil &&
                ProcessInfo.processInfo.environment["AGENT_REPUBLIQUE_MCP_TOOLS"] != nil
                    ? "Use the configured third-party MCP tools in group chat."
                    : "Requires a server URL and an allowed tool list."
            case .playwright: "Read HTTPS pages. Use /browse to interact."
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

    enum Theme: String, CaseIterable {
        case dark = "Dark", light = "Light", system = "System"

        static var saved: Self {
            if let value = UserDefaults.standard.string(forKey: "appearanceTheme"), let theme = Self(rawValue: value) { return theme }
            return UserDefaults.standard.bool(forKey: "lightTheme") ? .light : .dark
        }
    }

    let window: NSWindow
    let library: SQLiteLibrary
    let engine: RepublicEngine
    let core: CoreRuntime
    var page: Page = .welcome
    var societies: [Society] = []
    var workspaces: [RepublicWorkspace] = []
    var currentWorkspace: UUID?
    var overview = false
    var workspaceMessages: [WorkspaceChatEntry] = []
    var workspaceHistoryLoad: Task<Void, Never>?
    static let workspaceContentWidth: CGFloat = 590
    var visibleWorkspaceOverview: UUID? {
        overview && page == .workspace ? currentWorkspace : nil
    }
    var draftWorkspace: RepublicWorkspace?
    var draftWorkspaceName = ""
    weak var workspaceNameField: NSTextField?
    var current: UUID?
    var models: [String] = []
    var draftAgents: [Agent] = []
    var draftPreset: PresetID = .capitalism
    var draftViews: [String] = []
    var notice = ""
    var busy = false
    var recipient: UUID?
    var stagedInput = ""
    var filter = ""
    var asksAI = false
    var coloredMascots = UserDefaults.standard.object(forKey: "colorfulMascots") as? Bool ?? true
    var theme = Theme.saved
    var setupPrimary: ActionButton?
    var sharedCredential: CredentialAvailability?
    weak var credentialLabel: NSTextField?
    var threadID: UUID?
    var dashboardRoot: NSView?
    var dashboardSidebar: NSView?
    var dashboardDetail: NSView?
    var sidebarWidthConstraint: NSLayoutConstraint?
    var drawerWidthConstraint: NSLayoutConstraint?
    var sidebarWidth = CGFloat(UserDefaults.standard.object(forKey: "sidebarWidth") as? Double ?? 196)
    var drawerWidth = CGFloat(UserDefaults.standard.object(forKey: "drawerWidth") as? Double ?? 256)
    var draftSetup = SetupPreferences()

    weak var workspaceShell: NSView?
    weak var workspaceContainer: NSView?
    weak var workspaceDrawer: NSView?
    weak var workspaceDrawerGrip: NSView?
    weak var societyToggle: ActionButton?
    var workspaceTrailing: NSLayoutConstraint?
    var sidebarKey = ""
    var navigationDirection: CGFloat = 1
    var onboardingOrigin: Page = .welcome
    let mascotMotion = MascotMotion()
    let workspaceAttention = MascotAttention()
    let directMessageAttention = MascotAttention()
    lazy var directMessageMotion = MascotMotion()
    var compactDrawer = false
    var rosterPrompt = ""
    var fitPrompt = ""
    var draftName = ""
    var previousMapPreset: PresetID?
    var navigatingFromWelcome = false
    var showConversation = false
    var showsChats = false
    enum SocietyTab: String, CaseIterable {
        case members = "Members", groups = "Groups", tasks = "Tasks", activity = "Activity", rules = "Rules", state = "States", game = "Game"
    }
    var showsSociety = false
    var societyTab = SocietyTab.groups
    var selectedAssociation: UUID?
    var inspectedMessage: UUID?
    var revealedMessage: UUID?
    var liveTurn: Society?
    var refocusComposer = false
    var composerSelection: NSRange?
    var editor: AgentEditor?
    weak var connectionField: NSSecureTextField?
    weak var connectionButton: ActionButton?
    weak var connectionStatus: NSTextField?
    weak var connectionKeySurface: NSView?
    weak var societyNameField: NSTextField?
    weak var searchResults: NSStackView?
    var presetCards: [PresetID: PresetCard] = [:]
    weak var ideologyMap: IdeologyMap?
    var alarmTimer: Timer?

    var active: Society? { societies.first { $0.id == current } }

    var availableWorkspaces: [RepublicWorkspace] {
        var result = workspaces
        var known = Set(workspaces.map(\.id))
        for society in societies where known.insert(society.containingWorkspaceID).inserted {
            let mode = SetupPreferences.load(for: society.id).mode
            result.append(RepublicWorkspace(id: society.containingWorkspaceID, name: society.name,
                                            mode: mode == .play ? .play : .work))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var activeWorkspace: RepublicWorkspace? {
        let id = currentWorkspace ?? active?.containingWorkspaceID
        return availableWorkspaces.first { $0.id == id }
    }

    var workspaceSocieties: [Society] {
        guard let id = activeWorkspace?.id else { return [] }
        return societies.filter { $0.containingWorkspaceID == id }
    }

    init(window: NSWindow) throws {
        self.window = window
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        guard let core = CoreRuntime.bundled() else { throw RepublicError.agentRuntime("The bundled core is missing.") }
        self.core = core
        engine = RepublicEngine(runtime: core)
        let database = support.appendingPathComponent("Agent Republique/societies.sqlite")
        let legacy = support.appendingPathComponent("Agent " + "Republic/societies.sqlite")
        let files = FileManager.default
        library = SQLiteLibrary(url: !files.fileExists(atPath: database.path) && files.fileExists(atPath: legacy.path)
                                ? legacy : database, runtime: core)
        super.init()
        applyTheme()
        window.contentMinSize = NSSize(width: 520, height: 375)
        window.setFrameAutosaveName("AgentRepublique.MainWindow")
        if !window.setFrameUsingName("AgentRepublique.MainWindow") { window.center() }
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
                workspaces = try await library.loadWorkspaces()
                societies = try await library.load()
                for index in societies.indices where societies[index].civic.outbox.contains(where: {
                    $0.status == .running || $0.status == .queued
                }) {
                    let recovered = try await library.update(societies[index].id) { $0.recoverOutgoingTurns() }
                    replaceSociety(recovered)
                }
                if (page == .welcome || page == .projects), !navigatingFromWelcome { render() }
            } catch { showError(error) }
        }
        let timer = Timer(timeInterval: 25, target: self, selector: #selector(checkAlarms), userInfo: nil, repeats: true)
        alarmTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    var isSetup: Bool {
        [.mode, .template, .connections, .organization, .roster, .preparing, .projects].contains(page)
    }

    func go(_ destination: Page) {
        let order: [Page] = [.welcome, .mode, .template, .connections, .organization, .roster, .preparing, .workspace]
        navigationDirection = (order.firstIndex(of: destination) ?? 7) >= (order.firstIndex(of: page) ?? 7) ? 1 : -1
        let changed = page != destination
        notice = ""
        page = destination
        render(animated: changed)
    }

    func resetDashboard() {
        dashboardRoot = nil
        dashboardSidebar = nil
        dashboardDetail = nil
        sidebarWidthConstraint = nil
        drawerWidthConstraint = nil
        sidebarKey = ""
    }

    func boundedSidebarWidth(_ proposed: CGFloat) -> CGFloat {
        min(max(154, proposed), min(306, window.contentLayoutRect.width - 320))
    }

    func boundedDrawerWidth(_ proposed: CGFloat) -> CGFloat {
        let detail = window.contentLayoutRect.width - boundedSidebarWidth(sidebarWidth)
        return min(max(224, proposed), min(380, max(224, detail - (compactDrawer ? 30 : 380))))
    }

    @objc func windowResized() {
        sidebarWidthConstraint?.constant = boundedSidebarWidth(sidebarWidth)
        let compact = window.contentLayoutRect.width < boundedSidebarWidth(sidebarWidth) + max(224, drawerWidth) + 390
        drawerWidthConstraint?.constant = boundedDrawerWidth(drawerWidth)
        guard compact != compactDrawer else { return }
        compactDrawer = compact
        if showsSociety, page == .workspace, editor == nil {
            refreshWorkspaceDrawer()
        }
    }

    func resizeSidebar(by delta: CGFloat, finished: Bool) {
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

    func resizeDrawer(by delta: CGFloat, finished: Bool) {
        guard let width = drawerWidthConstraint else { return }
        if delta != 0 {
            drawerWidth = boundedDrawerWidth(width.constant - delta)
            width.constant = drawerWidth
        }
        if finished { UserDefaults.standard.set(Double(drawerWidth), forKey: "drawerWidth") }
    }

    func applyTheme() {
        switch theme {
        case .dark: window.appearance = NSAppearance(named: .darkAqua)
        case .light: window.appearance = NSAppearance(named: .aqua)
        case .system: window.appearance = nil
        }
        Palette.isLight = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        window.backgroundColor = Palette.canvas
    }

    func systemAppearanceChanged(_ view: NSView) {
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

    func newRoot() -> NSView {
        let size = window.contentView?.bounds.size ?? window.contentLayoutRect.size
        let view = ThemeHostView(frame: NSRect(origin: .zero, size: size))
        view.appearanceChanged = { [weak self, weak view] in
            if let view { self?.systemAppearanceChanged(view) }
        }
        view.autoresizingMask = [.width, .height]
        Palette.surface(view, color: Palette.canvas, radius: 0)
        return view
    }

    func render(animated: Bool = false) {
        setupPrimary = nil
        if theme == .system { applyTheme() }
        presetCards.removeAll()
        defer {
            window.recalculateKeyViewLoop()
            updateTouchBar()
            if refocusComposer, canNavigateChats, page == .workspace, editor == nil, let composerInput {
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

        if page == .preparing {
            place(content, in: root, width: 410, verticallyCentered: true)
        } else if page == .connections {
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

    func setupFooter() -> NSView {
        let footer = NSView()
        Palette.surface(footer, color: Palette.canvas, radius: 0)
        let previous: Page?
        switch page {
        case .mode: previous = onboardingOrigin
        case .template: previous = draftWorkspace == nil ? .mode : onboardingOrigin
        case .connections:
            previous = draftSetup.mode == .play ? (draftWorkspace == nil ? .mode : onboardingOrigin) : .template
        case .projects: previous = .welcome
        case .organization: previous = .connections
        case .roster: previous = .organization
        case .preparing: previous = notice.isEmpty ? nil : .roster
        default: previous = nil
        }
        if let previous {
            let back = ActionButton("Back", symbol: "chevron.left", height: 41) { [weak self] in
                guard let self, !busy else { return }
                if previous == .workspace {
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

    func positionEdge(_ button: ActionButton, in root: NSView, leading: Bool) {
        button.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(button)
        NSLayoutConstraint.activate([
            leading ? button.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 17)
                    : button.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -17),
            button.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])
    }

    func place(_ view: NSView, in root: NSView, width: CGFloat? = nil,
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

    func open(_ society: Society, afterCreation: Bool = false) {
        guard afterCreation || canNavigateChats else { return }
        rememberDraft()
        overview = false
        currentWorkspace = society.containingWorkspaceID
        current = society.id
        recipient = nil
        threadID = nil
        showConversation = false
        stagedInput = drafts[draftKey] ?? ""
        showsChats = false
        showsSociety = false
        selectedAssociation = nil
        go(.workspace)
        let democratic = Preset.get(society.preset).isDemocratic
        if !busy, let scope = activeWorkspace,
           (society.simulation == nil && (scope.mode == .play || democratic)) ||
           (democratic && scope.mode == .work && society.simulation?.legacyStatesMigrated != true) {
            Task { [weak self] in
                guard let self else { return }
                if let refreshed = try? await library.simulate(.init("initialize"), society: society.id, workspace: scope) {
                    replaceSociety(refreshed)
                    if current == society.id && !busy { preserveChatDraft(); render() }
                }
            }
        }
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

    func mascotBoard(_ agents: [Agent], height: CGFloat? = nil, watch: Bool = false,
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

    func pinColumns(_ columns: [NSView], in parent: NSView) {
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

    func dashboard(in root: NSView, animated: Bool, sidebarOnly: Bool = false) {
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
            let width = sidebar.widthAnchor.constraint(equalToConstant: boundedSidebarWidth(sidebarWidth))
            width.isActive = true
            sidebarWidthConstraint = width
            detail.wantsLayer = true
            detail.layer?.masksToBounds = true
            pinColumns([sidebar, line, detail], in: root)
            dashboardSidebar = sidebar
            dashboardDetail = detail
        }
        let chatListKey: String
        if showsChats, let active {
            chatListKey = [recipient?.uuidString ?? "", threadID?.uuidString ?? "",
                           active.messages.map { $0.id.uuidString }.joined()].joined(separator: "/")
        } else {
            chatListKey = ""
        }
        let key = [String(busy), String(showsChats), chatListKey, current?.uuidString ?? "", activeWorkspace?.id.uuidString ?? "", String(describing: page), String(showConversation), String(overview), String(editor != nil),
                   availableWorkspaces.map { $0.id.uuidString + $0.name }.joined(),
                   workspaceSocieties.map { $0.id.uuidString + $0.name }.joined()].joined(separator: "|")
        if sidebarKey != key {
            sidebarKey = key
            sidebar.subviews.forEach { $0.removeFromSuperview() }
            place(projectSidebar(), in: sidebar)
        }
        if sidebarOnly { return }
        detail.subviews.forEach { $0.removeFromSuperview() }
        let content = NSView()
        place(content, in: detail)
        if let editor {
            agentEditor(editor, in: content)
        } else if page == .settings {
            settings(in: content)
        } else if page == .plugins {
            pluginSettings(in: content)
        } else if overview, let selected = activeWorkspace {
            workspaceOverview(selected, in: content)
        } else if let active {
            workspace(active, in: content)
        } else if let selected = activeWorkspace {
            let heading = text(selected.name, size: 23, weight: .semibold, centered: true)
            let add = ActionButton("Add a society", prominent: true, symbol: "plus", height: 42) { [weak self] in
                self?.createProject()
            }
            let empty = column([heading, add], spacing: 15)
            empty.alignment = .centerX
            place(empty, in: content, width: 420, verticallyCentered: true)
        }
        if animated {
            reveal(content, duration: 0.25, offset: CGPoint(x: 28 * navigationDirection, y: 0))
        }
    }

    func workspaceOverview(_ workspace: RepublicWorkspace, in root: NSView) {
        let game = workspace.mode == .play
        let header = workspaceHeader(workspace.name, subtitle: game ? "Gamespace" : "Workspace")
        if game, !workspaceSocieties.isEmpty {
            let advance = ActionButton("Advance day", symbol: "sun.max", height: 36) { [weak self] in
                guard let self else { return }
                rememberDraft()
                perform {
                    for society in try await self.library.advance(workspace) { self.replaceSociety(society) }
                }
            }
            advance.isEnabled = !busy
            advance.toolTip = "Advance the simulation and resolve active conflicts"
            header.addArrangedSubview(advance)
        }

        let content = column(spacing: 13)
        let members = workspaceSocieties
        let addWeight = max(1, members.reduce(0) { $0 + $1.agents.count } / 28)
        let tiles = members.map { society in
            overviewTile(society: society, weight: max(1, society.agents.count)) { [weak self] in self?.open(society) }
        } + [overviewTile(society: nil, weight: addWeight) { [weak self] in self?.createProject() }]
        let field = SocietyTreemapView(tiles: tiles)
        let fieldHost = NSView()
        place(field, in: fieldHost, width: Self.workspaceContentWidth)
        field.heightAnchor.constraint(equalToConstant: field.fieldHeight).isActive = true
        content.addArrangedSubview(fieldHost)
        stretch(fieldHost, in: content)
        if game {
            for (index, society) in members.enumerated() {
                for other in members.dropFirst(index + 1) {
                    let outgoing = society.simulation?.relations[other.id.uuidString]
                    let incoming = other.simulation?.relations[society.id.uuidString]
                    if outgoing == "conflict" || incoming == "conflict" {
                        let line = text("\(society.name) ↔ \(other.name)  ·  War", size: 12, color: Palette.danger)
                        content.addArrangedSubview(line)
                        stretch(line, in: content)
                    } else {
                        for (source, target, status) in [(society, other, outgoing), (other, society, incoming)] {
                            if let status {
                                let line = text("\(source.name) → \(target.name)  ·  \(status.capitalized)", size: 12, color: Palette.muted)
                                content.addArrangedSubview(line)
                                stretch(line, in: content)
                            }
                        }
                    }
                }
                for loss in (society.simulation?.fallen ?? []).filter({ $0.day == society.simulation?.day }) {
                    let line = text("\(society.name) · \(loss.name) died in the conflict with \(loss.front)",
                                    size: 12, color: Palette.muted)
                    content.addArrangedSubview(line)
                    stretch(line, in: content)
                }
            }
        }
        if !workspaceMessages.isEmpty {
            let heading = text(game ? "Gamespace chat history" : "Workspace chat history", size: 15, weight: .semibold)
            let remove = conversationTrash(label: "Delete " + (game ? "gamespace" : "workspace") + " conversation") { [weak self] in
                self?.confirmConversationDeletion(game ? "Gamespace conversation" : "Workspace conversation") {
                    guard let self else { return }
                    self.workspaceHistoryLoad?.cancel()
                    try await self.library.clearWorkspaceChat(workspace.id)
                    self.workspaceMessages = []
                }
            }
            let historyHeader = row([heading, horizontalSpace(), remove], spacing: 6)
            content.addArrangedSubview(historyHeader)
            stretch(historyHeader, in: content)
            for entry in workspaceMessages.suffix(28) {
                let card = panelCard(entry.author ?? "You", entry.text)
                content.addArrangedSubview(card)
                stretch(card, in: content)
            }
        }
        let canvas = scroll(content, inset: 18, centerWhenFits: workspaceMessages.isEmpty)
        canvas.heightAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        let shell = column([header, separator(horizontal: true), canvas], spacing: 0)
        if !notice.isEmpty {
            let status = text(notice, size: 12, color: Palette.muted, centered: true)
            let footer = row([status])
            footer.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 9, right: 12)
            shell.addArrangedSubview(footer)
        }
        for view in shell.arrangedSubviews { stretch(view, in: shell) }
        place(shell, in: root)
    }

    func overviewTile(society: Society?, weight: Int, activate: @escaping () -> Void) -> SocietyMapTile {
        func cover(_ label: String, tooltip: String, symbol: String? = nil, enabled: Bool) -> ActionButton {
            let button = ActionButton("", symbol: symbol, height: 44, handler: activate)
            button.isBordered = false
            button.quietHover = true
            button.isEnabled = enabled
            button.setAccessibilityLabel(label)
            button.toolTip = tooltip
            return button
        }
        guard let society else {
            let add = cover("New society", tooltip: "New society", symbol: "plus", enabled: !busy)
            return SocietyMapTile(weight: weight, tint: Palette.field, button: add, sections: [])
        }

        let groups = visibleGroups(in: society).map { (name: $0.name, members: $0.members) }
        let grouped = Set(groups.flatMap(\.members))
        let unaffiliated = society.agents.filter { !grouped.contains($0.id) }
        var entries: [(String?, [Agent])] = groups.map { group in
            let members = Set(group.members)
            return (group.name, society.agents.filter { members.contains($0.id) })
        }
        if groups.isEmpty || !unaffiliated.isEmpty {
            entries.append((groups.isEmpty ? nil : "Independent", unaffiliated))
        }
        let societyLabel = "Open " + society.name
        let count = society.agents.count
        let membersLabel = count == 1 ? "1 agent" : "\(count) agents"
        let baseTooltip = society.name + " · " + membersLabel
        let tileButton = cover(societyLabel, tooltip: baseTooltip, enabled: canNavigateChats)
        let sections = entries.map { name, agents in
            let board = mascotBoard(agents) { _ in }
            board.showsGreeting = false
            board.showsNames = false
            board.overviewLayout = true
            board.passesPointerThrough = true
            let description = name.map { baseTooltip + "\n" + $0 } ?? baseTooltip
            let button = cover(name.map { societyLabel + ", " + $0 } ?? societyLabel,
                               tooltip: description, enabled: canNavigateChats)
            return SocietyMapSection(name: name, board: board, button: button, nested: !groups.isEmpty)
        }
        let accent = Palette.pastel(Preset.get(society.preset).accent)
        let mix: CGFloat = Palette.isLight ? 0.32 : 0.21
        let tint = Palette.panel.blended(withFraction: mix, of: accent) ?? Palette.field
        return SocietyMapTile(weight: weight, tint: tint, button: tileButton, sections: sections)
    }

    func projectSidebar() -> NSStackView {
        let sidebar = column(spacing: 5)
        sidebar.edgeInsets = NSEdgeInsets(top: 19, left: 12, bottom: 12, right: 12)
        Palette.surface(sidebar, color: Palette.sidebar, radius: 0)
        let brand = text(applicationDisplayName, size: 16, weight: .semibold, centered: true)
        sidebar.addArrangedSubview(brand)
        stretch(brand, in: sidebar)
        sidebar.setCustomSpacing(16, after: brand)

        let spaces = availableWorkspaces
        let spacePicker = ModelPicker(items: spaces.map { $0.id.uuidString }, selected: activeWorkspace?.id.uuidString)
        spacePicker.compact = true
        for (index, item) in spacePicker.itemArray.enumerated() {
            item.title = spaces[index].name
            item.representedObject = spaces[index].id
        }
        if spaces.isEmpty { spacePicker.addItem(withTitle: "Choose workspace") }
        if !busy {
            spacePicker.menu?.addItem(.separator())
            spacePicker.addItem(withTitle: "New Workspace…")
            if let scope = activeWorkspace {
                spacePicker.addItem(withTitle: scope.mode == .play ? "Delete Gamespace…" : "Delete Workspace…")
            }
        }
        spacePicker.onChange = { [weak self, weak spacePicker] selected in
            guard let self, let spacePicker else { return }
            if let id = spacePicker.selectedItem?.representedObject as? UUID { openProject(id) }
            else {
                if let index = spaces.firstIndex(where: { $0.id == self.activeWorkspace?.id }) { spacePicker.selectItem(at: index) }
                else { spacePicker.selectItem(at: 0) }
                if selected == "New Workspace…" { createWorkspace() }
                else if let scope = activeWorkspace { confirmDeleteWorkspace(scope) }
            }
        }
        spacePicker.isEnabled = canNavigateChats
        spacePicker.setAccessibilityLabel("Workspace")
        spacePicker.toolTip = "Open a workspace"
        sidebar.addArrangedSubview(spacePicker)
        stretch(spacePicker, in: sidebar)

        let members = workspaceSocieties
        let list = ModelPicker(items: members.map { $0.id.uuidString }, selected: current?.uuidString)
        list.compact = true
        for (index, item) in list.itemArray.enumerated() {
            item.title = members[index].name
            item.representedObject = members[index].id
        }
        list.menu?.insertItem(NSMenuItem(title: "Overview", action: nil, keyEquivalent: ""), at: 0)
        if overview || current == nil { list.selectItem(at: 0) }
        if !busy, active != nil {
            list.menu?.addItem(.separator())
            list.addItem(withTitle: "Delete Current Society…")
        }
        list.onChange = { [weak self, weak list] selected in
            guard let self, let list else { return }
            if let id = list.selectedItem?.representedObject as? UUID,
               let society = members.first(where: { $0.id == id }) {
                if current != id || page != .workspace || editor != nil {
                    editor = nil
                    open(society)
                }
            } else if selected == "Overview", let space = activeWorkspace {
                openProject(space.id, showOverview: true)
            } else {
                if let index = members.firstIndex(where: { $0.id == self.current }) { list.selectItem(at: index + 1) }
                else { list.selectItem(at: 0) }
                if selected == "Delete Current Society…", let active { confirmDeleteSociety(active) }
            }
        }
        list.isEnabled = canNavigateChats
        list.setAccessibilityLabel("Society")
        sidebar.addArrangedSubview(list)
        stretch(list, in: sidebar)

        let chat = ActionButton("New chat", symbol: "square.and.pencil", leading: true, height: 44) { [weak self] in self?.startNewChat() }
        let plugins = ActionButton("Plugins", symbol: "puzzlepiece.extension", leading: true, height: 44) { [weak self] in
            self?.openPlugins()
        }
        chat.isCurrent = page == .workspace && draftingNewChat && !overview
        plugins.isCurrent = page == .plugins
        for item in overview ? [] : [chat, plugins] {
            item.navigationStyle = true
            item.isBordered = false
            item.isEnabled = item === chat ? canNavigateChats : !busy
            sidebar.addArrangedSubview(item)
            stretch(item, in: sidebar)
        }

        let showsConversationList = !overview && page == .workspace && editor == nil && active != nil
        if showsConversationList, let active {
            let disclosure = ActionButton("Conversations", symbol: showsChats ? "chevron.down" : "chevron.right", leading: true, height: 40) { [weak self] in
                guard let self else { return }
                showsChats.toggle()
                if let root = dashboardRoot {
                    dashboard(in: root, animated: false, sidebarOnly: true)
                    window.recalculateKeyViewLoop()
                }
            }
            disclosure.isBordered = false
            disclosure.isCurrent = showsChats
            disclosure.setAccessibilityValue(showsChats ? "Expanded" : "Collapsed")
            sidebar.addArrangedSubview(disclosure)
            stretch(disclosure, in: sidebar)
            if showsChats {
                let box = conversationList(active)
                sidebar.addArrangedSubview(box)
                stretch(box, in: sidebar)
            }
        }
        if !showsConversationList || !showsChats {
            let space = NSView()
            space.setContentHuggingPriority(.init(1), for: .vertical)
            sidebar.addArrangedSubview(space)
        }

        let settings = ActionButton("Settings", symbol: "gearshape", leading: true, height: 44) { [weak self] in self?.openSettings() }
        settings.navigationStyle = true
        settings.isCurrent = page == .settings
        settings.isBordered = false
        settings.isEnabled = !busy
        sidebar.addArrangedSubview(settings)
        stretch(settings, in: sidebar)
        return sidebar
    }

    func confirmDeleteWorkspace(_ workspace: RepublicWorkspace) {
        guard !busy, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(workspace.name)”?"
        alert.informativeText = "This permanently deletes the space, all its societies, and their conversations."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Space").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self else { return }
            self.perform { try await self.deleteWorkspace(workspace.id) }
        }
    }

    func deleteWorkspace(_ id: UUID) async throws {
        let removed = societies.filter { $0.containingWorkspaceID == id }
        try await library.removeWorkspace(id)
        societies.removeAll { $0.containingWorkspaceID == id }
        workspaces.removeAll { $0.id == id }
        let prefixes = removed.map { $0.id.uuidString + "/" }
        drafts = drafts.filter { draft in !prefixes.contains(where: draft.key.hasPrefix) }
        for society in removed {
            UserDefaults.standard.removeObject(forKey: SetupPreferences.key(for: society.id))
        }
        currentWorkspace = availableWorkspaces.first?.id
        current = nil
        recipient = nil
        threadID = nil
        overview = currentWorkspace != nil
        showConversation = false
        showsChats = false
        showsSociety = false
        selectedAssociation = nil
        editor = nil
        stagedInput = ""
        workspaceMessages = []
        if let next = currentWorkspace {
            workspaceMessages = (try? await library.workspaceChat(next)) ?? []
        }
        go(overview ? .workspace : .projects)
    }

    func confirmDeleteSociety(_ society: Society) {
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
                self.current = self.workspaceSocieties.first?.id
                self.recipient = nil
                self.threadID = nil
                self.stagedInput = ""
                self.showConversation = false
                self.showsChats = false
                self.editor = nil
                if self.activeWorkspace == nil { self.currentWorkspace = self.availableWorkspaces.first?.id }
                self.current = self.workspaceSocieties.first?.id
                self.overview = self.current == nil && self.activeWorkspace != nil
                self.go(self.activeWorkspace == nil ? .projects : .workspace)
            }
        }
    }

    func workspaceHeader(_ title: String, subtitle: String?) -> NSStackView {
        let labels = column([text(title, size: 16, weight: .semibold)], spacing: 3)
        if let subtitle { labels.addArrangedSubview(text(subtitle, size: 11, color: Palette.muted)) }
        let header = row([labels, horizontalSpace()])
        header.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 12)
        header.heightAnchor.constraint(equalToConstant: 52).isActive = true
        return header
    }

    var projectMenuEntries: [(UUID, String)] { availableWorkspaces.map { ($0.id, $0.name) } }
    var acceptsNavigation: Bool { !busy }
    var acceptsChatNavigation: Bool { canNavigateChats }
    var canStartSocietyChat: Bool { canNavigateChats && !overview && current != nil }

    func createWorkspace() {
        guard !busy else { return }
        editor = nil
        newSociety(in: nil)
    }

    func createProject() {
        guard !busy else { return }
        guard let workspace = activeWorkspace else { createWorkspace(); return }
        editor = nil
        newSociety(in: workspace)
    }

    func openProject(_ id: UUID, showOverview: Bool = false) {
        guard canNavigateChats, availableWorkspaces.contains(where: { $0.id == id }) else { return }
        if !showOverview {
            let members = societies.filter { $0.containingWorkspaceID == id }
            if members.count == 1, let member = members.first {
                if current != member.id || page != .workspace || editor != nil {
                    editor = nil
                    open(member)
                }
                return
            }
        }
        if currentWorkspace == id, overview, page == .workspace, editor == nil { return }
        rememberDraft()
        editor = nil
        let sameSpace = currentWorkspace == id
        overview = true
        currentWorkspace = id
        current = nil
        recipient = nil
        threadID = nil
        showConversation = false
        showsChats = false
        showsSociety = false
        stagedInput = ""
        if !sameSpace { workspaceMessages = [] }
        go(.workspace)
        workspaceHistoryLoad?.cancel()
        workspaceHistoryLoad = Task { [weak self] in
            guard let self else { return }
            do {
                let messages = try await library.workspaceChat(id)
                guard !Task.isCancelled, visibleWorkspaceOverview == id,
                      workspaceMessages.map(\.id) != messages.map(\.id) else { return }
                workspaceMessages = messages
                render()
            } catch {
                guard !Task.isCancelled, visibleWorkspaceOverview == id else { return }
                notice = error.localizedDescription
                render()
            }
        }
    }

    func selectDefaultWorkspaceIfNeeded() {
        guard activeWorkspace == nil, let first = availableWorkspaces.first else { return }
        openProject(first.id)
    }

    func needsSocietySelection() -> Bool {
        guard overview else { return false }
        notice = "Select a society to open its settings."
        render()
        return true
    }

    func openSettings() {
        guard !busy, page != .settings else { return }
        selectDefaultWorkspaceIfNeeded()
        editor = nil
        rememberDraft()
        go(.settings)
    }

    func openPlugins() {
        guard !busy, page != .plugins else { return }
        selectDefaultWorkspaceIfNeeded()
        guard !needsSocietySelection() else { return }
        editor = nil
        rememberDraft()
        go(.plugins)
    }

    func startNewChat() {
        guard canStartSocietyChat else { return }
        goHome(focusComposer: true)
    }

    var draftingNewChat: Bool { !showConversation && recipient == nil }

    weak var workspacePicker: ModelPicker?
    weak var composerInput: ComposerText?
    var drafts: [String: String] = [:]
    var animateChats = false

    var draftKey: String {
        let threadKey = draftingNewChat ? "new" : threadID?.uuidString ?? "default"
        return [current?.uuidString ?? "", recipient?.uuidString ?? "collective", threadKey].joined(separator: "/")
    }

    func rememberDraft() {
        guard editor == nil, !overview, page == .workspace, let composerInput else { return }
        stagedInput = composerInput.string
        drafts[draftKey] = stagedInput
    }

    func separator(horizontal: Bool = false) -> NSView {
        let line = NSView()
        Palette.surface(line, color: Palette.edge.withAlphaComponent(0.65), radius: 0)
        (horizontal ? line.heightAnchor : line.widthAnchor).constraint(equalToConstant: 1).isActive = true
        return line
    }

    func workspace(_ society: Society, in root: NSView) {
        let peer = society.agents.first { $0.id == recipient }
        let messages: [Message]
        if draftingNewChat {
            messages = []
        } else if visibleChatIsSending, let liveTurn, liveTurn.id == society.id {
            let live = liveTurn.messages(recipientID: recipient, threadID: threadID)
            let ids = Set(live.map(\.id))
            messages = live + society.messages(recipientID: recipient, threadID: threadID).filter { !ids.contains($0.id) }
        } else {
            messages = society.messages(recipientID: recipient, threadID: threadID)
        }
        let archivedProfile = recipient.flatMap { profile($0, in: society) }
        let privateChat = recipient != nil
        let showsTimeline = showConversation && (!messages.isEmpty || visibleChatIsSending || (privateChat && peer == nil))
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
            text(privateChat ? (society.simulation?.fallen?.contains { $0.id == recipient } == true ? "Fallen in conflict" : "Archived chat")
                 : Preset.get(society.preset).name, size: 11, color: Palette.muted)
        ], spacing: 3)
        let header = row()
        header.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 12)
        if let scope = activeWorkspace {
            let overviewButton = ActionButton("", symbol: "square.grid.2x2", height: 36) { [weak self] in self?.openProject(scope.id, showOverview: true) }
            overviewButton.isBordered = false
            overviewButton.toolTip = scope.mode == .play ? "Gamespace overview" : "Workspace overview"
            overviewButton.setAccessibilityLabel(overviewButton.toolTip)
            overviewButton.isEnabled = canNavigateChats
            header.addArrangedSubview(overviewButton)
        }
        if showConversation {
            let back = ActionButton("", symbol: "chevron.left", height: 36) { [weak self] in self?.goHome() }
            back.isBordered = false
            back.setAccessibilityLabel("Back to agents")
            back.toolTip = "Back to agents"
            back.isEnabled = canNavigateChats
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
        let societyButton = ActionButton("", prominent: showsSociety, symbol: "point.3.connected.trianglepath.dotted", height: 36) { [weak self] in
            self?.openSocietyPanel()
        }
        societyButton.isBordered = false
        societyButton.toolTip = "Society"
        societyButton.setAccessibilityLabel(showsSociety ? "Close society panel" : "Open society panel")
        header.addArrangedSubview(societyButton)
        societyToggle = societyButton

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
                let board = mascotBoard(society.agents, watch: true, associations: visibleGroups(in: society)) { [weak self] agent in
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

        workspaceShell = shell
        workspaceContainer = root
        workspaceDrawer = nil
        workspaceDrawerGrip = nil
        shell.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(shell)
        NSLayoutConstraint.activate([
            shell.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            shell.topAnchor.constraint(equalTo: root.topAnchor),
            shell.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        refreshWorkspaceDrawer()
        if let transitionViews {
            transitionToConversation(in: root, shell: shell, dock: transitionViews.dock, timeline: transitionViews.timeline)
        } else {
            composerSlide = nil
        }
    }

    func conversationList(_ society: Society) -> NSView {
        let list = column(spacing: 3)
        func add(_ button: ActionButton, selected: Bool, subtitle: String?, deletion: ActionButton?) {
            button.subtitle = subtitle?.replacingOccurrences(of: "\n", with: " ")
            button.isBordered = false
            button.isCurrent = selected
            button.isEnabled = canNavigateChats
            let entry = deletion.map { row([button, $0], spacing: 4) } ?? row([button])
            entry.distribution = .fill
            button.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            if let deletion {
                deletion.setContentHuggingPriority(.required, for: .horizontal)
                deletion.widthAnchor.constraint(equalToConstant: 32).isActive = true
            }
            list.addArrangedSubview(entry)
            stretch(entry, in: list)
        }

        let collective = society.messages.filter { $0.recipientID == nil }
        let threads = Dictionary(grouping: collective, by: \.threadID)
        for item in threads.sorted(by: { ($0.value.last?.date ?? .distantPast) > ($1.value.last?.date ?? .distantPast) }) {
            let id = item.key
            let title = id == nil ? "Collective" : String((item.value.first?.text ?? "New chat").prefix(44))
            let entry = ActionButton(title, symbol: "bubble.left", leading: true, height: 45) { [weak self] in
                self?.selectConversation(nil, thread: id)
            }
            add(entry, selected: showConversation && recipient == nil && threadID == id,
                subtitle: item.value.last?.text ?? "Society chat",
                deletion: conversationTrash(label: "Delete " + title) { [weak self] in
                    self?.deleteSocietyConversation(society.id, title: title, recipient: nil, thread: id)
                })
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
            let deletion = latest[agent.id].map { _ in
                conversationTrash(label: "Delete chat with " + agent.name) { [weak self] in
                    self?.deleteSocietyConversation(society.id, title: agent.name, recipient: agent.id, thread: nil)
                }
            }
            add(item, selected: recipient == agent.id, subtitle: archived ? "Archived" : latest[agent.id]?.text ?? "Direct message",
                deletion: deletion)
        }
        if list.arrangedSubviews.isEmpty {
            list.addArrangedSubview(text("No conversations yet", size: 12, color: Palette.muted))
        }
        let scrolling = scroll(list, inset: 3, indicator: false)
        Palette.surface(scrolling, color: Palette.canvas, radius: 11)
        scrolling.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        scrolling.setContentHuggingPriority(.defaultLow, for: .vertical)
        return scrolling
    }

    func conversationTrash(label: String, action: @escaping () -> Void) -> ActionButton {
        let button = ActionButton("", symbol: "trash", height: 32, handler: action)
        button.isBordered = false
        button.isEnabled = !busy
        button.toolTip = label
        button.setAccessibilityLabel(label)
        return button
    }

    func confirmConversationDeletion(_ title: String, delete: @escaping @MainActor () async throws -> Void) {
        guard !busy, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete chat “\(title)”?"
        alert.informativeText = "The conversation history will be permanently deleted."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Chat").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self else { return }
            self.rememberDraft()
            self.perform(delete)
        }
    }

    func deleteSocietyConversation(_ society: UUID, title: String, recipient: UUID?, thread: UUID?) {
        confirmConversationDeletion(title) { [weak self] in
            guard let self else { return }
            let revised = try await library.removeConversation(in: society, recipientID: recipient, threadID: thread)
            replaceSociety(revised)
            let deletedDraft = [society.uuidString, recipient?.uuidString ?? "collective", thread?.uuidString ?? "default"]
                .joined(separator: "/")
            drafts.removeValue(forKey: deletedDraft)
            if current == society, showConversation, self.recipient == recipient, threadID == thread {
                self.recipient = nil
                self.threadID = nil
                showConversation = false
                composerSlide = nil
                composerSelection = nil
                stagedInput = drafts[draftKey] ?? ""
            }
        }
    }

    func conversation(_ messages: [Message], society: Society, composer: NSStackView, in shell: NSStackView)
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
        if visibleChatIsSending {
            for message in unsavedOutgoing where !messages.contains(where: { $0.id == message.id }) {
                addMessage(message.text, from: nil, to: history, animated: false, queued: true)
            }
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

    struct ComposerSlide {
        let centerInWindow: CGPoint
        var started: CFTimeInterval?
        let canvas: (image: NSImage, frameInWindow: CGRect)?
        static let duration: CFTimeInterval = 0.52
    }

    var composerSlide: ComposerSlide?
    weak var composerSurface: NSView?
    weak var workspaceBoard: MascotView?

    func captureWorkspace() -> (image: NSImage, frameInWindow: CGRect)? {
        guard let board = workspaceBoard, !board.bounds.isEmpty,
              let bitmap = board.bitmapImageRepForCachingDisplay(in: board.bounds) else { return nil }
        board.cacheDisplay(in: board.bounds, to: bitmap)
        let image = NSImage(size: board.bounds.size)
        image.addRepresentation(bitmap)
        return (image, board.convert(board.bounds, to: nil))
    }

    func transitionToConversation(in root: NSView, shell: NSView, dock: NSView, timeline: NSView) {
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
    func addMessage(_ message: String, from agent: Agent?, addressing target: String? = nil,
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

    func composerFrame(status: String?) -> (NSStackView, NSStackView, NSView) {
        let group = column(spacing: 6)
        let box = column(spacing: 10)
        box.edgeInsets = NSEdgeInsets(top: 17, left: 13, bottom: 8, right: 13)
        let glass = glassComposerSurface(box)
        if let status {
            let label = text(status, size: 12, color: Palette.muted, centered: true)
            group.addArrangedSubview(label)
            stretch(label, in: group)
        }
        group.addArrangedSubview(glass)
        stretch(glass, in: group)
        return (group, box, glass)
    }

    func composerField(in box: NSStackView) -> (ComposerText, () -> Void) {
        let (inputScroll, input) = NSTextView.scrollableTextViewWithComposer()
        input.textContainerInset.width = 8
        inputScroll.hasVerticalScroller = false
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
        input.onFocus = { [weak box] focused in
            if let layer = box?.layer {
                let shade = focused ? Palette.neutral(0.126, 0.935) : Palette.neutral(0.107, 0.951)
                layerColor(layer, key: "backgroundColor", to: shade.withAlphaComponent(0.975).cgColor)
            }
        }
        return (input, measure)
    }

    func messageComposer(_ society: Society, peer: Agent?, floating: Bool) -> NSStackView {
        let status = visibleChatIsSending ? (liveTurn == nil ? "Waiting for reply…" : "Agents are discussing…") : nil
        let (group, box, glass) = composerFrame(status: status)
        composerSurface = glass
        let (input, measure) = composerField(in: box)
        input.string = stagedInput
        input.placeholder = peer.map { "Message " + $0.name + "…" }
            ?? (floating ? "Give the society a task…" : "Message the society…")
        input.isEditable = canNavigateChats
        input.setAccessibilityLabel(peer.map { "Message " + $0.name } ?? "Message the society")
        composerInput = input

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
        let canStop = visibleChatIsSending
        let submitLabel = canStop ? "Stop reply" : "Send message"
        let send = ActionButton("", prominent: true, symbol: canStop ? "stop.fill" : "arrow.up", height: 37) { [weak self, weak input] in
            if canStop { self?.chatTask?.cancel() }
            else if let input { self?.send(input.string, society: society, fromFloatingComposer: floating) }
        }
        send.setAccessibilityLabel(submitLabel)
        send.toolTip = submitLabel
        send.isEnabled = canStop ? chatTask?.isCancelled == false :
            chatInputAvailable && !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        input.onTextChange = { [weak self, weak send] value in
            measure()
            guard !canStop else { return }
            send?.isEnabled = self?.chatInputAvailable == true && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let enabled = society.civic.plugins ?? SocietyPlugins()
        let attachmentOptions = [SocietyPlugin.files, .vision, .ocr].filter { $0.isEnabled(in: enabled) }
        var actions: [NSView] = [picker, horizontalSpace()]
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
        actions.append(send)
        let toolbar = row(actions)
        box.addArrangedSubview(toolbar)
        stretch(toolbar, in: box)
        let replyInAnotherChat = outgoingScope != nil && !visibleChatIsSending
        let shortcut = replyInAnotherChat
            ? "Reply in progress in another chat"
            : "Return to send  ·  Shift–Return for a new line"
        let composerHelp = peer == nil ? shortcut + "  ·  @name to wake an agent" : shortcut
        input.setAccessibilityHelp(composerHelp)
        input.toolTip = composerHelp
        if !floating || !notice.isEmpty || replyInAnotherChat {
            let hint = text(notice.isEmpty ? shortcut : notice, size: 11, color: Palette.muted, centered: true)
            group.addArrangedSubview(hint)
            stretch(hint, in: group)
        }
        return group
    }

    func modelOptions(including model: String?) -> [String] {
        Array(Set(models + (model.map { [$0] } ?? []))).sorted()
    }

    func selectConversation(_ agent: UUID?, thread: UUID? = nil) {
        guard canNavigateChats else { return }
        rememberDraft()
        composerSlide = nil
        recipient = agent
        if agent != nil { showsChats = true }
        threadID = thread
        navigationDirection = 1
        showConversation = true
        refocusComposer = agent != nil
        stagedInput = drafts[draftKey] ?? ""
        notice = ""
        render(animated: true)
    }

    func goHome(focusComposer: Bool = false) {
        guard canNavigateChats else { return }
        if page == .workspace, editor == nil, draftingNewChat {
            if focusComposer, let composerInput { window.makeFirstResponder(composerInput) }
            return
        }
        editor = nil
        rememberDraft()
        recipient = nil
        threadID = nil
        showConversation = false
        stagedInput = drafts[draftKey] ?? ""
        refocusComposer = focusComposer
        composerSelection = nil
        composerSlide = nil
        navigationDirection = -1
        notice = ""
        if current == nil, activeWorkspace == nil { go(.projects) }
        else if page == .workspace { render(animated: true) }
        else { go(.workspace) }
    }

    struct ChatScope: Equatable {
        let society: UUID
        let recipient: UUID?
        let thread: UUID?

        var draftKey: String {
            [society.uuidString, recipient?.uuidString ?? "collective", thread?.uuidString ?? "default"].joined(separator: "/")
        }
    }

    var visibleChat: ChatScope? {
        guard page == .workspace, editor == nil, !overview, showConversation, let current else { return nil }
        return ChatScope(society: current, recipient: recipient, thread: threadID)
    }

    var outgoingScope: ChatScope?
    var pendingMessage: Message?
    var unsavedOutgoing: [Message] = []
    var outgoingWriter: Task<Void, Never>?
    var chatTask: Task<Void, Never>?
    var canNavigateChats: Bool { !busy || outgoingScope != nil }
    var visibleChatIsSending: Bool { outgoingScope != nil && visibleChat == outgoingScope }
    var chatInputAvailable: Bool {
        !busy || visibleChatIsSending && (chatTask?.isCancelled == false || !unsavedOutgoing.isEmpty)
    }

    func attachFile(using options: [SocietyPlugin], in society: Society, peer: Agent?) {
        guard chatInputAvailable, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Prepare attachment"
        panel.message = "Choose a file and how to process it."
        let picker = NSPopUpButton()
        picker.addItems(withTitles: options.flatMap { [$0.title + " · DeepSeek", $0.title + " · On This Mac"] })
        panel.accessoryView = picker
        panel.isAccessoryViewDisclosed = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            let selection = max(0, picker.indexOfSelectedItem)
            let plugin = options[selection / 2]
            let slot = (peer?.connection ?? society.connection).slot
            self.rememberDraft()
            let key = self.draftKey
            self.perform {
                let content: String
                if selection.isMultiple(of: 2) {
                    content = try await self.core.prepareAttachment(at: url, mode: plugin.rawValue, slot: slot)
                } else {
                    content = try await Task.detached {
                        try LocalAttachments.process(url, mode: plugin.rawValue)
                    }.value
                }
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

    func send(_ value: String, society: Society, fromFloatingComposer: Bool) {
        let prompt = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, chatInputAvailable, page == .workspace, editor == nil,
              current == society.id, !society.agents.isEmpty else { return }
        let newThread = draftingNewChat ? UUID() : threadID
        let message = Message(recipientID: recipient, threadID: newThread, text: prompt)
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
        threadID = newThread
        showConversation = true
        let scope = ChatScope(society: id, recipient: message.recipientID, thread: message.threadID)
        outgoingScope = scope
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
                if visibleChat == scope { preserveChatDraft() }
                let recovered = [message.text, drafts[scope.draftKey] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
                drafts[scope.draftKey] = recovered
                if visibleChat == scope {
                    stagedInput = recovered
                    notice = "Couldn’t save the message. " + error.localizedDescription
                    refocusComposer = true
                    composerSelection = nil
                }
                finishOutgoingWrite(message.id, scope: scope)
                return
            }
            preserveChatDraft()
            finishOutgoingWrite(message.id, scope: scope)
        }
    }

    func finishOutgoingWrite(_ messageID: UUID, scope: ChatScope) {
        unsavedOutgoing.removeAll { $0.id == messageID }
        if unsavedOutgoing.isEmpty { outgoingWriter = nil }
        startChatWorker(in: scope)
        if chatTask == nil, unsavedOutgoing.isEmpty {
            outgoingScope = nil
            busy = false
        }
        render()
    }

    func retryTurn(_ messageID: UUID, societyID: UUID) {
        guard !busy, active?.id == societyID,
              let restored = active?.messages.first(where: { $0.id == messageID }),
              restored.recipientID.map({ id in active?.agents.contains(where: { $0.id == id }) == true }) ?? true
        else { return }
        preserveChatDraft()
        busy = true
        recipient = restored.recipientID
        threadID = restored.threadID
        let scope = ChatScope(society: societyID, recipient: restored.recipientID, thread: restored.threadID)
        outgoingScope = scope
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
                startChatWorker(in: scope)
            } catch {
                if visibleChat == scope { notice = error.localizedDescription }
            }
            if chatTask == nil {
                outgoingScope = nil
                busy = false
            }
            preserveChatDraft()
            render()
        }
    }

    func preserveChatDraft() {
        rememberDraft()
        if let input = composerInput, window.firstResponder === input {
            refocusComposer = true
            composerSelection = input.selectedRange()
        }
    }

    func nextQueuedTurn(in scope: ChatScope) -> Message? {
        guard let society = societies.first(where: { $0.id == scope.society }) else { return nil }
        let queued = Set(society.civic.outbox.filter { $0.status == .queued }.map(\.id))
        return society.messages(recipientID: scope.recipient, threadID: scope.thread).first { queued.contains($0.id) }
    }

    func startChatWorker(in scope: ChatScope) {
        guard chatTask == nil, nextQueuedTurn(in: scope) != nil else { return }
        busy = true
        chatTask = Task {
            defer {
                preserveChatDraft()
                pendingMessage = nil
                liveTurn = nil
                chatTask = nil
                busy = !unsavedOutgoing.isEmpty
                if !busy { outgoingScope = nil }
                render()
            }
            do {
                while !Task.isCancelled, let message = nextQueuedTurn(in: scope) {
                    try await deliver(message, in: scope)
                }
                if Task.isCancelled {
                    await outgoingWriter?.value
                    try await updateSociety(scope.society) { value in
                        let ids = Set(value.messages(recipientID: scope.recipient, threadID: scope.thread).map(\.id))
                        for index in value.civic.outbox.indices where ids.contains(value.civic.outbox[index].id) &&
                            value.civic.outbox[index].status == .queued {
                            value.civic.outbox[index].status = .stopped
                            value.civic.outbox[index].error = "Paused by you."
                        }
                    }
                }
            } catch {
                if visibleChat == scope { notice = "Couldn’t update the conversation. " + error.localizedDescription }
            }
        }
    }

    func deliver(_ message: Message, in scope: ChatScope) async throws {
        let societyID = scope.society
        pendingMessage = message
        liveTurn = nil
        if visibleChat == scope {
            preserveChatDraft()
            notice = ""
            render()
        }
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
            let peers = societies.filter { $0.id != societyID && $0.containingWorkspaceID == stored.containingWorkspaceID }
                .map { SocietyNeighbor(id: $0.id, name: $0.name) }
            let revised = try await core.runTurn(in: context, for: message, meter: meter, isAlarm: false, peers: peers) { [weak self] progress in
                await self?.presentTurn(progress)
            }
            outcome = (revised, nil)
        } catch {
            outcome = (liveTurn, error.localizedDescription)
        }
        let stopped = Task.isCancelled
        let latestReply = outcome.reply?.messages.last { $0.inReplyTo == message.id }
        let hasHandoff = latestReply?.discussionHandoff != nil
        let canAutoContinue = continuous && visibleChat == scope && unsavedOutgoing.isEmpty
        let usage = await meter.usage
        let originalIDs = Set(context.messages.map(\.id))
        let replies = outcome.reply?.messages.filter { !originalIDs.contains($0.id) } ?? []
        let reply = outcome.reply
        let saved = try await updateSociety(societyID) { latest in
            if let reply {
                latest.agents = reply.agents
                latest.associations = reply.associations
                latest.simulation = reply.simulation
                latest.preset = reply.preset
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
        if visibleChat == scope {
            if let last = replies.last, last.id != liveTurn?.messages.last?.id { revealedMessage = last.id }
            if replies.isEmpty && latestReply == nil && message.recipientID == nil &&
                saved.civic.outbox.first(where: { $0.id == message.id })?.status == .completed {
                notice = "No agent volunteered for this task."
            }
        }
        pendingMessage = nil
        liveTurn = nil
    }

    func presentTurn(_ progress: Society) {
        guard pendingMessage != nil, outgoingScope?.society == progress.id else { return }
        liveTurn = progress
        guard visibleChatIsSending, !Task.isCancelled else { return }
        preserveChatDraft()
        revealedMessage = progress.messages.last?.id
        render()
    }

    final class AgentEditor {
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

    weak var touchShapePicker: ModelPicker?
    weak var touchTonePicker: ModelPicker?

    func updateTouchBar() {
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
                NSButton(title: "New chat", target: self, action: #selector(openTouchNewChat)),
                NSButton(title: "Next agent", target: self, action: #selector(nextTouchAgent))
            ]
        }
        for control in controls { control.isEnabled = !busy }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = row(controls)
        return item
    }

    func advanceTouchPicker(_ picker: ModelPicker?, randomly: Bool = false) {
        guard !busy, let picker, picker.numberOfItems > 1 else { return }
        let current = max(picker.indexOfSelectedItem, 0)
        let shift = randomly ? Int.random(in: 1..<picker.numberOfItems) : 1
        picker.selectItem(at: (current + shift) % picker.numberOfItems)
        picker.invalidateIntrinsicContentSize()
        picker.needsDisplay = true
        if let title = picker.titleOfSelectedItem { picker.onChange?(title) }
    }

    @objc func nextTouchShape() { advanceTouchPicker(touchShapePicker) }
    @objc func nextTouchColor() { advanceTouchPicker(touchTonePicker) }
    @objc func shuffleTouchMascot() {
        advanceTouchPicker(touchShapePicker, randomly: true)
        advanceTouchPicker(touchTonePicker, randomly: true)
    }

    @objc func addTouchDraftAgent() {
        guard !busy, page == .roster else { return }
        draftAgents += MascotFactory.create(count: 1, alongside: draftAgents)
        render()
    }

    @objc func openTouchNewChat() { startNewChat() }
    @objc func previousTouchAgent() { navigateTouchAgent(-1) }
    @objc func nextTouchAgent() { navigateTouchAgent(1) }

    func navigateTouchAgent(_ offset: Int) {
        guard !busy, let agents = active?.agents, !agents.isEmpty else { return }
        let index = agents.firstIndex { $0.id == recipient } ?? (offset > 0 ? -1 : 0)
        selectConversation(agents[(index + offset + agents.count) % agents.count].id)
    }

    func replaceSociety(_ society: Society) {
        if let index = societies.firstIndex(where: { $0.id == society.id }) {
            if society.civic.revision >= societies[index].civic.revision { societies[index] = society }
        } else {
            societies.insert(society, at: 0)
        }
    }

    @discardableResult
    func updateSociety(_ id: UUID, _ mutation: @Sendable (inout Society) throws -> Void) async throws -> Society {
        let society = try await library.update(id, mutation)
        replaceSociety(society)
        return society
    }

    func store(_ society: Society) async throws {
        try await library.save(society)
        replaceSociety(society)
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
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

    func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    var awaitingAlarm = false
    var alarmRetries: [UUID: Date] = [:]
    var scheduledCursor = 0


}

@MainActor
extension NSTextView {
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
