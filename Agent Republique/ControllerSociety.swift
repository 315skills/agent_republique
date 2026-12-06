import AppKit
import RepublicCore

extension RepublicController {
    func refreshWorkspaceDrawer() {
        guard page == .workspace, editor == nil, let root = workspaceContainer,
              let shell = workspaceShell, let society = active, root.superview != nil else { return }
        workspaceTrailing?.isActive = false
        workspaceDrawer?.removeFromSuperview()
        workspaceDrawerGrip?.removeFromSuperview()
        workspaceDrawer = nil
        workspaceDrawerGrip = nil
        drawerWidthConstraint = nil
        var trailing = root.trailingAnchor

        societyToggle?.emphasized = showsSociety
        societyToggle?.setAccessibilityLabel(showsSociety ? "Close society panel" : "Open society panel")
        if showsSociety {
            let drawer = societyDrawer(society)
            let grip = SidebarGrip(label: "Right sidebar width") { [weak self] delta, finished in
                self?.resizeDrawer(by: delta, finished: finished)
            }
            for view in [drawer, grip] {
                view.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(view)
            }
            let width = drawer.widthAnchor.constraint(equalToConstant: boundedDrawerWidth(drawerWidth))
            drawerWidthConstraint = width
            NSLayoutConstraint.activate([
                width, drawer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                drawer.topAnchor.constraint(equalTo: root.topAnchor), drawer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                grip.trailingAnchor.constraint(equalTo: drawer.leadingAnchor),
                grip.topAnchor.constraint(equalTo: root.topAnchor), grip.bottomAnchor.constraint(equalTo: root.bottomAnchor)
            ])
            if !compactDrawer { trailing = grip.leadingAnchor }
            workspaceDrawer = drawer
            workspaceDrawerGrip = grip
            if animateChats {
                reveal(drawer, duration: 0.24, offset: CGPoint(x: 18, y: 0))
                animateChats = false
            }
        }
        workspaceTrailing = shell.trailingAnchor.constraint(equalTo: trailing)
        workspaceTrailing?.isActive = true
    }

    func renameSociety(_ id: UUID, to name: String) {
        guard !busy, var society = societies.first(where: { $0.id == id }), name != society.name else { return }
        rememberDraft()
        society.name = name
        let renamed = society
        perform { try await self.store(renamed) }
    }

    func addAgent(to society: Society) {
        guard !busy else { return }
        rememberDraft()
        guard let agent = MascotFactory.create(count: 1, alongside: society.agents).first else { return }
        edit(agent, in: society, isNew: true)
    }

    func portrait(_ agent: Agent, size: CGFloat, motion: MascotMotion? = nil) -> MascotView {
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

    func profile(_ id: UUID, in society: Society) -> Agent? {
        if let agent = society.agents.first(where: { $0.id == id }) { return agent }
        let last = society.messages.last { $0.agentID == id }
        let fallen = society.simulation?.fallen?.first { $0.id == id }
        guard let name = fallen?.name ?? last?.senderName,
              let mascot = fallen?.mascot ?? last?.senderMascot else { return nil }
        var agent = Agent(name: name, mascot: mascot)
        agent.id = id
        return agent
    }

    func visibleGroups(in society: Society) -> [Association] {
        guard Preset.get(society.preset).isDemocratic else { return society.associations }
        return (society.simulation?.states ?? []).filter(\.approved).map { state in
            var group = Association(name: state.name, kind: .working, members: state.members)
            group.id = state.id
            return group
        }
    }

    func openSocietyPanel(association: UUID? = nil) {
        if showsSociety, association == nil {
            showsSociety = false
        } else {
            showsSociety = true
            selectedAssociation = association
            societyTab = association == nil ? .members : active.map { Preset.get($0.preset).isDemocratic ? .state : .groups } ?? .groups
            animateChats = true
        }
        refreshWorkspaceDrawer()
    }

    func participantName(_ id: UUID, in society: Society) -> String {
        society.agents.first { $0.id == id }?.name ??
            society.messages.last { $0.agentID == id }?.senderName ?? "Former member"
    }

    func societyDrawer(_ society: Society) -> NSView {
        let drawer = column(spacing: 8)
        drawer.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        Palette.surface(drawer, color: Palette.sidebar, radius: 0)
        let close = ActionButton("", symbol: "xmark", height: 32) { [weak self] in self?.openSocietyPanel() }
        close.isBordered = false
        close.setAccessibilityLabel("Close society panel")
        let top = row([text("Society", size: 15, weight: .semibold), horizontalSpace(), close])
        drawer.addArrangedSubview(top)
        stretch(top, in: drawer)

        let availableTabs = SocietyTab.allCases.filter { tab in
            if tab == .groups { return !Preset.get(society.preset).isDemocratic }
            if tab == .state { return Preset.get(society.preset).isDemocratic }
            if tab == .game { return activeWorkspace?.mode == .play }
            return true
        }
        if !availableTabs.contains(societyTab) { societyTab = .members }
        let tabs = column(spacing: 3)
        for start in stride(from: 0, to: availableTabs.count, by: 3) {
            let strip = row(spacing: 4)
            strip.distribution = .fillEqually
            for tab in availableTabs[start..<min(start + 3, availableTabs.count)] {
                let switcher = ActionButton(tab.rawValue, height: 31) { [weak self] in
                    guard let self, societyTab != tab || selectedAssociation != nil else { return }
                    societyTab = tab
                    selectedAssociation = nil
                    refreshWorkspaceDrawer()
                }
                switcher.font = .systemFont(ofSize: 11, weight: .medium)
                switcher.isBordered = false
                switcher.isCurrent = tab == societyTab
                switcher.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                strip.addArrangedSubview(switcher)
            }
            tabs.addArrangedSubview(strip)
            stretch(strip, in: tabs)
        }
        drawer.addArrangedSubview(tabs)
        stretch(tabs, in: drawer)

        let layout = column(spacing: 10)
        func add(_ view: NSView) {
            layout.addArrangedSubview(view)
            stretch(view, in: layout)
        }
        switch societyTab {
        case .members:
            for agent in society.agents {
                let profile = ActionButton(agent.name, mascot: agent.mascot, coloredMascot: coloredMascots,
                                           leading: true, height: 41) { [weak self] in
                    self?.edit(agent, in: society)
                }
                profile.isBordered = false
                profile.isEnabled = !busy
                profile.toolTip = "Open profile for " + agent.name
                profile.setAccessibilityLabel(profile.toolTip)
                profile.setContentHuggingPriority(.defaultLow, for: .horizontal)
                profile.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let chat = ActionButton("", symbol: "bubble.left", height: 41) { [weak self] in
                    self?.selectConversation(agent.id)
                }
                chat.isBordered = false
                chat.isEnabled = canNavigateChats
                chat.isCurrent = recipient == agent.id && showConversation
                chat.toolTip = "Chat with " + agent.name
                chat.setAccessibilityLabel(chat.toolTip)
                let entry = row([profile, chat], spacing: 4)
                chat.widthAnchor.constraint(equalToConstant: 40).isActive = true
                profile.widthAnchor.constraint(equalTo: entry.widthAnchor, constant: -44).isActive = true
                add(entry)
            }
        case .state:
            add(governmentPanel(society))
        case .game:
            add(simulationPanel(society))
        case .groups:
            if let id = selectedAssociation, let group = society.associations.first(where: { $0.id == id }) {
                let back = ActionButton("All associations", symbol: "chevron.left", leading: true, height: 34) { [weak self] in
                    self?.selectedAssociation = nil
                    self?.refreshWorkspaceDrawer()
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
                            self?.selectedAssociation = group.id
                        self?.refreshWorkspaceDrawer()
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
            if society.simulation?.mode == "play", let offers = society.simulation?.service, !offers.isEmpty {
                add(text("Pending service agreements", size: 14, weight: .semibold))
                for offer in offers {
                    let provider = participantName(offer.worker, in: society)
                    let customer = participantName(offer.employer, in: society)
                    let company = society.simulation?.institutions.first { $0.id == offer.company }?.name
                    let title = offer.title ?? company ?? "Paid service"
                    add(panelCard(title, "Provider · " + provider + "\nCustomer · " + customer + "\nPrice · \(offer.pay) credits"))
                }
            }
        case .activity:
            if society.civic.events.isEmpty {
                add(text("Decisions, invitations and changes in membership appear here.", size: 12, color: Palette.muted))
            }
            for event in society.civic.events.suffix(60).reversed() { add(eventCard(event, in: society)) }
            let stateEvents = (society.simulation?.events ?? []).filter { event in
                society.simulation?.mode == "play" || !event.localizedCaseInsensitiveContains("credits")
            }
            if !stateEvents.isEmpty {
                add(text("Society changes", size: 14, weight: .semibold))
                for event in stateEvents.suffix(20).reversed() {
                    add(text(event, size: 12, color: Palette.muted))
                }
            }
        case .rules:
            let preset = Preset.get(society.preset)
            let policy: String
            if activeWorkspace?.mode == .play {
                policy = preset.agentPolicy
            } else {
                switch society.preset {
                case .socialDemocracy: policy = "The president and state heads coordinate work. Members can propose decisions and organize teams."
                case .socialism: policy = "Working groups make decisions together and allocate shared resources through votes."
                case .ultranationalism: policy = "A centralized administration coordinates the society."
                default: policy = preset.agentPolicy
                }
            }
            add(panelCard(preset.name, policy))
            let setup = SetupPreferences.load(for: society.id)
            if activeWorkspace?.mode != .play, let template = setup.template {
                add(panelCard(setup.mode.choice.title, template.choice.title))
            }
            let continuous = "Continuous"
            let limit = society.civic.requestLimit
            let selection = limit == 0 ? continuous : String(limit)
            let choices = Array(Set([6, 12, 18, limit].filter { $0 > 0 })).sorted().map(String.init) + [continuous]
            let cap = ModelPicker(items: choices, selected: selection) { [weak self] selected in
                guard let self, !busy, let limit = selected == continuous ? 0 : Int(selected) else { return }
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

    func panelCard(_ title: String, _ detail: String) -> NSStackView {
        let content = column([text(title, size: 12, weight: .semibold), text(detail, size: 11, color: Palette.muted)], spacing: 4)
        content.edgeInsets = NSEdgeInsets(top: 8, left: 9, bottom: 8, right: 9)
        for view in content.arrangedSubviews { stretch(view, in: content) }
        Palette.surface(content, color: Palette.ink.withAlphaComponent(0.042), radius: 9)
        return content
    }

    func eventCard(_ event: SocietyEvent, in society: Society) -> NSView {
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

    func decisionCard(_ decision: SocietyDecision, in society: Society) -> NSView {
        let author = participantName(decision.author, in: society)
        let target = decision.target.map { participantName($0, in: society) } ?? ""
        let vote = decision.kind == .allocation ? "  ·  \(decision.approvals.count)/\(decision.voters.count / 2 + 1) approvals" : ""
        let state = decision.status.rawValue.capitalized
        return panelCard(decision.title, "\(state)\(vote)\n\(author) → \(target)\n\(decision.terms)")
    }

    func taskCard(_ task: AgentTask, owner: String? = nil) -> NSView {
        let scope = task.privateChat ? "Private chat" : "Society chat"
        let subtitle = [task.status.rawValue.capitalized, owner ?? scope].joined(separator: "  ·  ")
        return panelCard(task.title, subtitle)
    }

    func insightSection(for agent: Agent, in society: Society) -> NSStackView? {
        let insights = society.civic.insights.filter { $0.agent == agent.id && $0.archivedGameText == nil }.suffix(20).reversed()
        let own = visibleGroups(in: society).filter { $0.members.contains(agent.id) }
        let tasks = society.tasks(for: agent.id, includePrivate: true).sorted { $0.updated > $1.updated }
        guard !insights.isEmpty || !own.isEmpty || !agent.memories.isEmpty || !agent.traits.isEmpty || !tasks.isEmpty || !agent.alarms.isEmpty else { return nil }
        let box = column(spacing: 8)
        if let wake = agent.alarms.min() {
            let time = wake.formatted(date: .abbreviated, time: .shortened)
            box.addArrangedSubview(panelCard("Scheduled follow-up", [time, agent.wakeReason].compactMap { $0 }.joined(separator: "\n")))
        }
        if !tasks.isEmpty {
            box.addArrangedSubview(text("Tasks", size: 14, weight: .semibold))
            for task in tasks.prefix(20) { box.addArrangedSubview(taskCard(task)) }
        }
        if !own.isEmpty {
            box.addArrangedSubview(panelCard(Preset.get(society.preset).isDemocratic ? "States" : "Associations", own.map(\.name).joined(separator: "  ·  ")))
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
}
