import AppKit
import RepublicCore

extension RepublicController {
    func runSimulation(_ action: SimulationAction, in society: Society) {
        guard let scope = activeWorkspace, !overview else { return }
        preserveChatDraft()
        perform {
            let updated = try await self.library.simulate(action, society: society.id, workspace: scope)
            self.replaceSociety(updated)
        }
    }

    func memberAction(_ title: String, label: String, agents: [Agent], selected: UUID? = nil,
                      action: @escaping (String) -> Void) -> NSView {
        let picker = ModelPicker(items: agents.map { $0.id.uuidString }, selected: selected?.uuidString)
        for (index, item) in picker.itemArray.enumerated() {
            item.title = agents[index].name
            item.representedObject = agents[index].id.uuidString
        }
        picker.compact = true
        picker.setAccessibilityLabel(label)
        picker.isEnabled = !busy && !agents.isEmpty
        let submit = ActionButton(title, height: 32) {
            if let id = picker.selectedItem?.representedObject as? String { action(id) }
        }
        submit.isEnabled = picker.isEnabled
        submit.setContentHuggingPriority(.required, for: .horizontal)
        return row([picker, submit], spacing: 6)
    }

    func governmentPanel(_ society: Society) -> NSView {
        let body = column(spacing: 10)
        func add(_ view: NSView) {
            body.addArrangedSubview(view)
            stretch(view, in: body)
        }
        func apply(_ command: SimulationAction) { runSimulation(command, in: society) }
        func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> ActionButton {
            let item = ActionButton(title, symbol: symbol, height: 32, handler: action)
            item.isEnabled = !busy
            return item
        }
        func delegate(_ id: UUID, _ label: String) {
            guard let agent = society.agents.first(where: { $0.id == id }) else { return }
            add(button(label, "arrow.turn.down.right") { [weak self] in self?.draftDelegation(to: agent) })
        }

        if !notice.isEmpty { add(text(notice, size: 12, color: Palette.danger)) }
        let state = society.simulation
        let president = state?.president
        let incumbent = president.map { participantName($0, in: society) } ?? "No president appointed"
        let election = state?.nextElection.map { "\nNext election on day \($0)" } ?? ""
        add(panelCard("President", incumbent + election))
        if let president { delegate(president, "Give the president a task") }
        add(memberAction("Appoint president", label: "President", agents: society.agents, selected: president) {
            apply(.init("appointPresident", target: $0))
        })

        add(text("States", size: 15, weight: .semibold))
        for region in state?.states ?? [] {
            if !region.approved {
                add(panelCard(region.name, "Proposed by " + participantName(region.founder, in: society)))
                add(row([
                    button("Approve", "checkmark") { apply(.init("approveState", id: region.id)) },
                    button("Decline", "xmark") { apply(.init("dissolveState", id: region.id)) }
                ], spacing: 6))
                continue
            }
            let members = society.agents.filter { region.members.contains($0.id) }
            let head = region.head.map { participantName($0, in: society) } ?? "Vacant"
            let roster = members.isEmpty ? "No members" : members.map(\.name).joined(separator: ", ")
            add(panelCard(region.name, "Head · " + head + "\nMembers · " + roster))
            if let head = region.head { delegate(head, "Give " + region.name + " a task") }
            add(memberAction("Appoint head", label: "Head of " + region.name, agents: members, selected: region.head) {
                apply(.init("appointStateHead", target: $0, id: region.id))
            })
            let other = society.agents.filter { !region.members.contains($0.id) }
            if !other.isEmpty {
                add(memberAction("Move member", label: "Member moving to " + region.name, agents: other) {
                    apply(.init("assignStateMember", target: $0, id: region.id))
                })
            }
            if let last = body.arrangedSubviews.last { body.setCustomSpacing(16, after: last) }
        }
        let name = NSTextField(string: "")
        name.placeholderString = "New state name"
        name.setAccessibilityLabel("New state name")
        add(fieldSurface(name, height: 32))
        add(memberAction("Create state", label: "Founding head of state", agents: society.agents) {
            apply(.init("createState", target: $0, title: name.stringValue))
        })
        return body
    }

    func draftDelegation(to agent: Agent) {
        guard canNavigateChats else { return }
        goHome()
        rememberDraft()
        let address = "@\(agent.name), "
        if !stagedInput.hasPrefix(address) { stagedInput = address + stagedInput }
        drafts[draftKey] = stagedInput
        refocusComposer = true
        composerSelection = NSRange(location: address.utf16.count, length: 0)
        render()
    }

    func simulationPanel(_ society: Society) -> NSView {
        let body = column(spacing: 8)
        func add(_ view: NSView) {
            body.addArrangedSubview(view)
            stretch(view, in: body)
        }
        func label(_ value: String) { add(text(value, size: 13, weight: .semibold)) }
        func button(_ title: String, _ symbol: String = "plus", _ action: @escaping () -> Void) -> ActionButton {
            let value = ActionButton(title, symbol: symbol, leading: true, height: 32, handler: action)
            value.isEnabled = !busy
            return value
        }
        if !notice.isEmpty { add(text(notice, size: 12, color: Palette.danger)) }
        guard let state = society.simulation else {
            add(button("Initialize society") { [weak self] in self?.runSimulation(.init("initialize"), in: society) })
            return body
        }
        func apply(_ action: SimulationAction) { self.runSimulation(action, in: society) }
        guard state.mode == "play" else { return body }

        label("Economy")
        add(panelCard("Day \(state.day) · Treasury \(state.treasury ?? 0)", "Inflation index +\(state.inflation)% · New credits \(state.issued ?? 0)"))
        let peopleSummary = society.agents.map {
            "\($0.name)  \(state.balances?[$0.id.uuidString] ?? 100)  ·  \(state.alignment[$0.id.uuidString] ?? "loyal")"
        }
        if !peopleSummary.isEmpty { add(panelCard("Balances and alignment", peopleSummary.joined(separator: "\n"))) }
        let amount = NSTextField(string: "100")
        amount.setAccessibilityLabel("Credits")
        amount.setAccessibilityHelp("For injections, enter a whole number from 1 to 10,000.")
        add(fieldSurface(amount, height: 32))
        let injectionHelp = text("1–10,000 credits per injection", size: 11, color: Palette.muted)
        add(injectionHelp)
        func inject(into target: String?) {
            let input = amount.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = input.filter { $0 != " " && $0 != "\u{00a0}" && $0 != "\u{202f}" }
            guard let credits = Int(digits), (1...10_000).contains(credits) else {
                injectionHelp.stringValue = "Enter a whole number from 1 to 10,000."
                injectionHelp.textColor = Palette.danger
                window.makeFirstResponder(amount)
                return
            }
            apply(.init("inject", target: target, amount: credits))
        }
        add(button("Inject credits into treasury") { inject(into: nil) })
        add(memberAction("Fund wallet", label: "Wallet recipient", agents: society.agents) { inject(into: $0) })

        label("Central bank")
        if let bank = state.bank {
            add(panelCard("Officers", "\(participantName(bank.governor, in: society)) governs · \(participantName(bank.manager, in: society)) manages"))
            for role in ["governor", "manager"] {
                add(memberAction("Appoint \(role)", label: "Bank \(role)", agents: society.agents) { apply(.init("appointBank", target: $0, kind: role)) })
                add(button("Elect \(role)", "checkmark.seal") { apply(.init("electBank", kind: role)) })
            }
            let printing = NSTextField(string: "100")
            printing.setAccessibilityLabel("Credits to print")
            add(row([fieldSurface(printing, height: 32),
                     button("Request printing") { apply(.init("requestPrint", amount: Int(printing.stringValue))) }], spacing: 6))
            for request in state.requests ?? [] {
                add(button("Approve \(request.amount) credits", "checkmark") { apply(.init("approvePrint", id: request.id)) })
                add(button("Decline request", "xmark") { apply(.init("declinePrint", id: request.id)) })
            }
        } else if society.preset == .republic {
            add(text("The president can establish the central bank from the society chat.", size: 12, color: Palette.muted))
        } else {
            add(button("Create central bank", "building.columns") { apply(.init("createBank")) })
        }

        let name = NSTextField(string: "")
        func showDefense(_ institution: SocietySimulation.Institution) {
            guard institution.kind == "pmc" else { return }
            let deployed = institution.deployed == true
            let active = institution.members.filter { id in society.agents.contains { $0.id == id } }.count
            add(text(deployed ? "On defense duty · \(active) active members" : "Off duty · \(active) active members",
                     size: 12, color: Palette.muted))
            let founder = institution.founder ?? institution.members.first
            if deployed || society.agents.contains(where: { $0.id == founder }) {
                add(button(deployed ? "Stand down" : "Assign to defense", "shield") {
                    apply(.init(deployed ? "recallDefense" : "deployDefense", id: institution.id))
                })
            }
        }

        if society.preset == .republic {
            label("Institutions and companies")
            if state.institutions.isEmpty {
                add(text("Agents can found companies. The president can establish the army.", size: 12, color: Palette.muted))
            }
            for institution in state.institutions where institution.kind != "union" {
                let kind = ["army": "Army", "pmc": "Private military company", "company": "Private company"][institution.kind] ?? institution.kind
                let region = (state.states ?? []).first { $0.id == institution.state }?.name
                let founder = (institution.founder ?? institution.members.first).map { participantName($0, in: society) }
                let detail = ([kind, "\(institution.members.count) members"] + [region, founder].compactMap { $0 }).joined(separator: " · ")
                add(panelCard(institution.name, detail))
                showDefense(institution)
            }
        } else {
            label("Institutions")
            name.placeholderString = "Institution name"
            name.setAccessibilityLabel("Institution name")
            add(fieldSurface(name, height: 32))
            let kinds = society.preset == .capitalism ? [("pmc", "private military company"), ("court", "private court")] : [("army", "army")]
            for (kind, title) in kinds {
                add(memberAction("Form " + title, label: "Founder", agents: society.agents) {
                    apply(.init("foundInstitution", target: $0, kind: kind, title: name.stringValue))
                })
            }
            for institution in state.institutions where institution.kind != "union" {
                add(panelCard(institution.name, "\(institution.kind.uppercased()) · \(institution.members.count) members"))
                showDefense(institution)
                add(memberAction("Join", label: "Member joining " + institution.name, agents: society.agents) {
                    apply(.init("joinInstitution", target: $0, id: institution.id))
                })
            }
        }

        let unions = state.institutions.filter { $0.kind == "union" }
        if !unions.isEmpty {
            label("Unions")
            for union in unions {
                add(panelCard(union.name, union.members.map { participantName($0, in: society) }.joined(separator: ", ")))
            }
        }

        let neighbors = workspaceSocieties.filter { $0.id != society.id }
        if !neighbors.isEmpty {
            label("Relations")
            let partner = ModelPicker(items: neighbors.map { $0.id.uuidString }, selected: nil)
            for (index, item) in partner.itemArray.enumerated() {
                item.title = neighbors[index].name
                item.representedObject = neighbors[index].id.uuidString
            }
            partner.compact = true
            partner.setAccessibilityLabel("Neighboring society")
            add(partner)
            for (verb, title) in [("cooperate", "Open cooperation"), ("conflict", "Declare conflict"), ("peace", "Declare peace")] {
                add(button(title) {
                    if let id = partner.selectedItem?.representedObject as? String { apply(.init(verb, target: id)) }
                })
            }
        }
        if let losses = state.fallen, !losses.isEmpty {
            label("Fallen members")
            for loss in losses.reversed() {
                add(panelCard(loss.name, "Day \(loss.day) · Conflict with \(loss.front)"))
            }
        }
        if !state.events.isEmpty {
            label("Recent events")
            for event in state.events.suffix(8).reversed() { add(text(event, size: 12, color: Palette.muted)) }
        }
        return body
    }
}
