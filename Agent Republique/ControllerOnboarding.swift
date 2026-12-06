import AppKit
import RepublicCore

extension RepublicController {
    func welcome(in root: NSView) {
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
        let create = ActionButton("Create a workspace", prominent: true, symbol: "arrow.right", height: 49) { [weak self, weak board] in
            guard let self, !navigatingFromWelcome else { return }
            navigatingFromWelcome = true
            board?.nod()
            Task {
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    try? await Task.sleep(for: .milliseconds(450))
                }
                self.navigatingFromWelcome = false
                if self.page == .welcome { self.newSociety(in: nil) }
            }
        }
        create.font = .systemFont(ofSize: 16, weight: .semibold)
        home.addArrangedSubview(create)
        create.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let existing = ActionButton("Open a workspace", height: 46) { [weak self] in self?.go(.projects) }
        existing.isBordered = false
        home.addArrangedSubview(existing)
        home.setCustomSpacing(4, after: create)
        existing.widthAnchor.constraint(equalTo: create.widthAnchor).isActive = true
        place(home, in: root, width: 580, verticallyCentered: true)
        board.heightAnchor.constraint(lessThanOrEqualTo: root.heightAnchor, multiplier: 0.30).isActive = true
    }

    func newSociety(in workspace: RepublicWorkspace?) {
        guard !busy else { return }
        rememberDraft()
        onboardingOrigin = [.workspace, .settings, .plugins, .projects].contains(page) ? page : .welcome
        draftWorkspace = workspace
        draftWorkspaceName = ""
        draftSetup = SetupPreferences(mode: workspace?.mode == .play ? .play : .work)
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
        go(workspace == nil ? .mode : setupAfterMode)
    }

    var setupAfterMode: Page { draftSetup.mode == .play ? .connections : .template }

    func modeSetup(in stack: NSStackView) {
        let name = NSTextField(string: draftWorkspaceName)
        name.placeholderString = "Workspace name"
        name.setAccessibilityLabel("Workspace name")
        name.delegate = self
        workspaceNameField = name
        let surface = fieldSurface(name, height: 41)
        stack.addArrangedSubview(surface)
        stretch(surface, in: stack)
        let choices = WorkspaceMode.allCases
        setupChoices(title: "Choose a workspace mode", choices: choices.map(\.choice), selected: draftSetup.mode.choice.title,
                     illustrated: true, next: { $0.setupAfterMode }, in: stack) { [weak self] index in
            self?.draftSetup.mode = choices[index]
        }
    }

    func templateSetup(in stack: NSStackView) {
        let templates = SocietyTemplate.allCases
        let blank = SetupChoice(title: "No template · Recommended", detail: "Start from a blank slate", symbol: "square.dashed")
        setupChoices(title: "Choose a society template", choices: [blank] + templates.map(\.choice),
                     selected: draftSetup.template?.choice.title ?? blank.title, illustrated: false,
                     recommendedIndex: 0, next: { _ in .connections }, in: stack) { [weak self] index in
            self?.draftSetup.template = index == 0 ? nil : templates[index - 1]
        }
    }

    func setupChoices(title: String, choices: [SetupChoice], selected: String?, illustrated: Bool, recommendedIndex: Int? = nil,
                              next: @escaping (RepublicController) -> Page, in stack: NSStackView, select: @escaping (Int) -> Void) {
        let heading = text(title, size: 26, weight: .semibold, centered: true)
        let panel = column([heading], spacing: 16)
        panel.edgeInsets = NSEdgeInsets(top: 20, left: 18, bottom: 18, right: 18)
        Palette.surface(panel, color: Palette.ink.withAlphaComponent(0.032), radius: 22)
        let options = illustrated ? row(spacing: 10) : column(spacing: 8)
        if illustrated { options.distribution = .fillEqually }

        let primary = ActionButton("Continue", prominent: true, symbol: "arrow.right", height: 43) { [weak self] in
            guard let self else { return }
            go(next(self))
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
            button.recommended = index == recommendedIndex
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

    func title(_ title: String, _ detail: String, in stack: NSStackView) {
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

    func connections(in stack: NSStackView, onboarding: Bool) {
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

    func updateCredentialControls() {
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

    func validateConnection(_ field: NSSecureTextField, onboarding: Bool) {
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

    func showConnectionStatus(_ message: String, failure: Bool) {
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

    func pluginSettings(in root: NSView) {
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
        let status = text("", size: 12, color: Palette.danger)
        status.isHidden = true
        for plugin in SocietyPlugin.allCases {
            let toggle = PluginSwitch(enabled: plugin.isEnabled(in: saved), label: plugin.title)
            toggle.onChange = { [weak self, weak toggle, weak status] enabled in
                guard let self, let toggle else { return }
                toggle.isEnabled = false
                status?.isHidden = true
                Task {
                    defer { toggle.isEnabled = true }
                    do {
                        try await self.updateSociety(society.id) { project in
                            var plugins = project.civic.plugins ?? SocietyPlugins()
                            plugin.setEnabled(enabled, in: &plugins)
                            project.civic.plugins = plugins
                        }
                    } catch {
                        toggle.state = enabled ? .off : .on
                        status?.stringValue = error.localizedDescription
                        status?.isHidden = false
                    }
                }
            }
            toggle.isEnabled = !busy
            let title = text(plugin.title, size: 15, weight: .semibold)
            let detail = text(plugin.detail, size: 12, color: Palette.muted)
            let labels = column([title, detail], spacing: 4)
            for view in labels.arrangedSubviews { stretch(view, in: labels) }
            let item = NSView()
            for view in [labels, toggle] {
                view.translatesAutoresizingMaskIntoConstraints = false
                item.addSubview(view)
            }
            toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                labels.leadingAnchor.constraint(equalTo: item.leadingAnchor, constant: 16),
                labels.topAnchor.constraint(equalTo: item.topAnchor, constant: 14),
                labels.bottomAnchor.constraint(equalTo: item.bottomAnchor, constant: -14),
                labels.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -14),
                toggle.trailingAnchor.constraint(equalTo: item.trailingAnchor, constant: -16),
                toggle.centerYAnchor.constraint(equalTo: item.centerYAnchor)
            ])
            Palette.surface(item, color: Palette.ink.withAlphaComponent(0.035), radius: 14)
            content.addArrangedSubview(item)
            stretch(item, in: content)
        }
        content.addArrangedSubview(status)
        stretch(status, in: content)
    }

    func settings(in root: NSView) {
        let header = workspaceHeader("Settings", subtitle: nil)
        if overview, let workspace = activeWorkspace {
            let back = ActionButton("", symbol: "chevron.left", height: 36) { [weak self] in self?.openProject(workspace.id, showOverview: true) }
            back.isBordered = false
            back.setAccessibilityLabel("Back to overview")
            back.toolTip = "Back to overview"
            back.isEnabled = !busy
            header.insertArrangedSubview(back, at: 0)
        }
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
            let deleteRow = column([item])
            deleteRow.alignment = .centerX
            content.addArrangedSubview(deleteRow)
            stretch(deleteRow, in: content)
        }

        let body = NSView()
        place(scroll(content, inset: 20), in: body, width: 620)
        let shell = column([header, separator(horizontal: true), body], spacing: 0)
        place(shell, in: root)
        for view in shell.arrangedSubviews { stretch(view, in: shell) }
    }

    @objc func changeMascotColors(_ control: NSSwitch) {
        coloredMascots = control.state == .on
        UserDefaults.standard.set(coloredMascots, forKey: "colorfulMascots")
    }

    func roster(in stack: NSStackView) {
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
            let workspaceName = draftWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let workspace = draftWorkspace ?? RepublicWorkspace(name: workspaceName.isEmpty ? society.name : workspaceName,
                mode: draftSetup.mode == .play ? .play : .work)
            configured.workspaceID = workspace.id
            let new = configured
            let preferences = draftSetup
            go(.preparing)
            perform {
                let saved = try await self.library.create(new, in: workspace)
                if !self.workspaces.contains(where: { $0.id == workspace.id }) { self.workspaces.append(workspace) }
                self.replaceSociety(saved)
                preferences.save(for: new.id)
                try await Task.sleep(for: .milliseconds(520))
                self.workspaceMessages = []
                if self.societies.filter({ $0.containingWorkspaceID == workspace.id }).count == 1 {
                    self.open(saved, afterCreation: true)
                } else {
                    self.currentWorkspace = workspace.id
                    self.overview = true
                    self.current = nil
                    self.stagedInput = ""
                    self.recipient = nil
                    self.threadID = nil
                    self.showConversation = false
                    self.go(.workspace)
                }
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

    func organization(in stack: NSStackView) {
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
        } else if field === workspaceNameField {
            draftWorkspaceName = field.stringValue
        } else if field is NSSearchField {
            filter = field.stringValue
            drawPresets(animated: false)
        }
    }

    func drawPresets(animated: Bool) {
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

    func preparing(in stack: NSStackView) {
        title("Preparing your workspace", "Your society is coming together.", in: stack)
        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.startAnimation(nil)
        let spinner = column([indicator])
        spinner.alignment = .centerX
        stack.addArrangedSubview(spinner)
        stretch(spinner, in: stack)
    }

    func projects(in stack: NSStackView) {
        title("Open a workspace", availableWorkspaces.isEmpty ? "Your local workspaces will appear here." : "Choose a saved workspace.", in: stack)
        for workspace in availableWorkspaces {
            let card = ActionButton(workspace.name, symbol: "folder", leading: true, height: 53) { [weak self] in
                self?.openProject(workspace.id)
            }
            stack.addArrangedSubview(card)
            stretch(card, in: stack)
        }
    }
}
