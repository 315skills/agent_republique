import AppKit
import RepublicCore

extension RepublicController {
    func edit(_ agent: Agent, in society: Society?, isNew: Bool = false) {
        guard !busy else { return }
        rememberDraft()
        notice = ""
        editor = AgentEditor(agent: agent, society: society, isNew: isNew)
        render(animated: true)
    }

    func agentEditor(_ session: AgentEditor, in root: NSView) {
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
                        edited.alarms = updated.agents[index].alarms
                        edited.wakeReason = updated.agents[index].wakeReason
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

    func confirmRemoval(_ session: AgentEditor) {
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

    func editMemo(_ value: String, label: String) -> (NSScrollView, ComposerText) {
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
}
