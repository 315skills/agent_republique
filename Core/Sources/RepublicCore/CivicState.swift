import Foundation

public struct TokenUsage: Codable, Equatable, Sendable {
    public var requests = 0
    public var reportedRequests = 0
    public var input = 0
    public var output = 0

    public init() {}

    public mutating func add(_ other: Self) {
        requests += other.requests
        reportedRequests += other.reportedRequests
        input += other.input
        output += other.output
    }
}

public struct OutgoingTurn: Codable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case queued, running, completed, stopped, failed
        public var canRetry: Bool { self == .stopped || self == .failed }
    }

    public let id: UUID
    public var status = Status.queued
    public var attempts = 0
    public var usage = TokenUsage()
    public var error: String?

    public init(messageID: UUID) { id = messageID }
}

public struct SocietyEvent: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case formed, invited, joined, declined, left, offered, agreed, rejected, contributed, proposed, voted, allocated, observed, taskChanged, toolUsed
    }

    public var id = UUID()
    public var date = Date()
    public let kind: Kind
    public let actor: UUID
    public var target: UUID?
    public var association: UUID?
    public var message: UUID?
    public let detail: String
}

public struct AssociationInvitation: Codable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case pending, accepted, declined, closed }
    public var id = UUID()
    public let association: UUID
    public let from: UUID
    public let to: UUID
    public var status = Status.pending
}

public struct AgentInsight: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case memory, trait }
    public var id = UUID()
    public let agent: UUID
    public let kind: Kind
    public let text: String
    public let source: UUID
    public let privateChat: Bool
    public let date: Date
}

public struct SocietyDecision: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case agreement, allocation }
    public enum Status: String, Codable, Sendable { case pending, accepted, declined, unavailable }
    public var id = UUID()
    public let kind: Kind
    public let author: UUID
    public let target: UUID?
    public let association: UUID?
    public let title: String
    public let terms: String
    public let resource: String?
    public let units: Int?
    public let voters: [UUID]
    public var approvals: [UUID] = []
    public var rejections: [UUID] = []
    public var status = Status.pending
}

public struct AgentTask: Codable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case planned, active, done, blocked }

    public let id: UUID
    public let agentID: UUID
    public let title: String
    public var status: Status
    public let privateChat: Bool
    public var source: UUID
    public var updated: Date
}

public struct SocietyPlugins: Codable, Sendable {
    public var eino: Bool? = nil
    public var playwright = false
    public var agentID: UUID? = nil
    public var origin: String? = nil
    public var interact = false

    public var einoEnabled: Bool { eino ?? true }
    public init() {}
}

public struct CivicState: Codable, Sendable {
    public var revision = 0
    public var events: [SocietyEvent] = []
    public var invitations: [AssociationInvitation] = []
    public var insights: [AgentInsight] = []
    public var decisions: [SocietyDecision] = []
    public var pools: [UUID: [String: Int]] = [:]
    public var outbox: [OutgoingTurn] = []
    public var requestLimit = 12
    public var agentTasks: [AgentTask]?
    public var plugins: SocietyPlugins?

    public init() {}
}

struct AssociationAction: Codable {
    let action: String?
    let name: String?
    let kind: Association.Kind?
    let target: String?
    let purpose: String?
}

struct DecisionAction: Codable {
    let action: String
    let id: UUID?
    let title: String?
    let terms: String?
    let target: String?
    let association: String?
    let resource: String?
    let units: Int?
}

extension Society {
    public func usage(recipientID: UUID?, threadID: UUID?) -> TokenUsage {
        let ids = Set(messages(recipientID: recipientID, threadID: threadID).map(\.id))
        return civic.outbox.reduce(into: TokenUsage()) { total, turn in
            if ids.contains(turn.id) { total.add(turn.usage) }
        }
    }

    public mutating func recoverOutgoingTurns() {
        for index in civic.outbox.indices {
            switch civic.outbox[index].status {
            case .queued, .running:
                civic.outbox[index].status = .stopped
                civic.outbox[index].error = "Interrupted when the app closed."
            default: break
            }
        }
    }

    public func tasks(for agent: UUID? = nil, includePrivate: Bool = false) -> [AgentTask] {
        (civic.agentTasks ?? []).filter { task in
            (agent == nil || task.agentID == agent) && (includePrivate || !task.privateChat)
        }
    }

    mutating func recordTasks(_ changes: [EinoTask], agent: UUID, source: Message) {
        let privateChat = source.recipientID != nil
        var tasks = civic.agentTasks ?? []
        for change in changes.prefix(8) {
            guard let title = Self.clean(change.title, limit: 120) else { continue }
            if let index = tasks.firstIndex(where: { $0.id == change.id }) {
                guard tasks[index].agentID == agent, tasks[index].privateChat == privateChat,
                      tasks[index].status != change.status else { continue }
                tasks[index].status = change.status
                tasks[index].source = source.id
                tasks[index].updated = source.date
                if !privateChat {
                    log(.taskChanged, actor: agent, source: source,
                        detail: "\(tasks[index].title) → \(change.status.rawValue).")
                }
            } else {
                guard tasks.count(where: { $0.agentID == agent && $0.privateChat == privateChat }) < 48 else { continue }
                tasks.append(AgentTask(id: change.id, agentID: agent, title: title, status: change.status,
                                       privateChat: privateChat, source: source.id, updated: source.date))
                if !privateChat { log(.taskChanged, actor: agent, source: source, detail: "Added task: \(title).") }
            }
        }
        civic.agentTasks = tasks
    }

    func memories(for agent: Agent, kind: AgentInsight.Kind, topic: String, collective: Bool, limit: Int) -> [String] {
        let terms = Self.keywords(topic)
        let tracked = civic.insights.filter { $0.agent == agent.id && $0.kind == kind }
        let visible = tracked.filter { !collective || !$0.privateChat }
        let scored: [(insight: AgentInsight, match: Int)] = visible.map { insight in
            (insight, Self.keywords(insight.text).intersection(terms).count)
        }
        let ranked = scored.sorted { lhs, rhs in
            if lhs.match == rhs.match { return lhs.insight.date > rhs.insight.date }
            return lhs.match > rhs.match
        }.map { $0.insight.text }
        let previous = kind == .memory ? agent.memories : agent.traits
        let trackedText = Set(tracked.map(\.text))
        let legacy = collective ? [] : previous.reversed().filter { !trackedText.contains($0) }
        return Array((ranked + legacy).prefix(limit))
    }

    mutating func recordInsight(_ raw: String?, kind: AgentInsight.Kind, agent: UUID, source: Message) {
        guard let value = Self.clean(raw, limit: kind == .memory ? 600 : 120),
              !civic.insights.contains(where: {
                  $0.agent == agent && $0.kind == kind && $0.privateChat == (source.recipientID != nil) &&
                  $0.text.caseInsensitiveCompare(value) == .orderedSame
              }) else { return }
        civic.insights.append(AgentInsight(agent: agent, kind: kind, text: value, source: source.id,
                                         privateChat: source.recipientID != nil, date: source.date))
        if source.recipientID == nil {
            log(.observed, actor: agent, source: source,
                detail: kind == .memory ? "Recorded a memory." : "Developed a trait.")
        }
    }

    mutating func apply(_ action: AssociationAction, actor: UUID, source: Message) {
        guard let name = Self.clean(action.name, limit: 64) else { return }
        let existing = associations.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let verb = action.action?.lowercased() ?? "create"
        switch verb {
        case "create":
            guard existing == nil else { return }
            let kind = Preset.get(preset).allowsWorkingAssociations ? action.kind ?? .personal : .personal
            var association = Association(name: name, kind: kind, members: [actor])
            association.purpose = Self.clean(action.purpose, limit: 360)
            associations.append(association)
            log(.formed, actor: actor, association: association.id, source: source, detail: "Created \(name).")
            if let target = participant(named: action.target) {
                invite(target, from: actor, to: association, source: source)
            }
        case "invite":
            guard let existing, let target = participant(named: action.target) else { return }
            invite(target, from: actor, to: associations[existing], source: source)
        case "accept", "decline":
            guard let existing else { return }
            let association = associations[existing]
            guard let index = civic.invitations.firstIndex(where: {
                $0.association == association.id && $0.to == actor && $0.status == .pending
                    && association.members.contains($0.from)
            }) else { return }
            let inviter = civic.invitations[index].from
            if verb == "accept" {
                guard !association.members.contains(actor), preset != .primitivism || association.members.count < 5 else { return }
                associations[existing].members.append(actor)
                civic.invitations[index].status = .accepted
                log(.joined, actor: actor, target: inviter, association: association.id, source: source, detail: "Joined \(name).")
            } else {
                civic.invitations[index].status = .declined
                log(.declined, actor: actor, target: inviter, association: association.id, source: source, detail: "Declined the invitation to \(name).")
            }
        case "leave":
            guard let existing, associations[existing].members.contains(actor) else { return }
            let id = associations[existing].id
            associations[existing].members.removeAll { $0 == actor }
            for index in civic.invitations.indices where civic.invitations[index].association == id &&
                civic.invitations[index].from == actor && civic.invitations[index].status == .pending {
                civic.invitations[index].status = .closed
            }
            for index in civic.decisions.indices {
                let decision = civic.decisions[index]
                if decision.association == id && decision.status == .pending &&
                    (decision.target == actor || decision.voters.contains(actor)) {
                    civic.decisions[index].status = .unavailable
                }
            }
            log(.left, actor: actor, association: id, source: source, detail: "Left \(name).")
        default: break
        }
    }

    private mutating func invite(_ target: UUID, from actor: UUID, to association: Association, source: Message) {
        guard target != actor, association.members.contains(actor), !association.members.contains(target),
              preset != .primitivism || association.members.count < 5,
              !civic.invitations.contains(where: {
                  $0.association == association.id && $0.to == target && $0.status == .pending
              }) else { return }
        civic.invitations.append(AssociationInvitation(association: association.id, from: actor, to: target))
        log(.invited, actor: actor, target: target, association: association.id, source: source,
            detail: "Sent an invitation to \(association.name).")
    }

    mutating func apply(_ action: DecisionAction, actor: UUID, source: Message) {
        switch (preset, action.action) {
        case (.capitalism, "offer"):
            guard let target = participant(named: action.target), target != actor,
                  let title = Self.clean(action.title, limit: 96), let terms = Self.clean(action.terms, limit: 480),
                  !civic.decisions.contains(where: {
                      $0.kind == .agreement && $0.author == actor && $0.target == target &&
                      $0.title.caseInsensitiveCompare(title) == .orderedSame && $0.status == .pending
                  }) else { return }
            civic.decisions.append(SocietyDecision(kind: .agreement, author: actor, target: target, association: nil,
                title: title, terms: terms, resource: nil, units: nil, voters: [target]))
            log(.offered, actor: actor, target: target, source: source, detail: "Proposed an agreement on \(title).")
        case (.capitalism, "accept"), (.capitalism, "decline"):
            guard let index = civic.decisions.firstIndex(where: {
                $0.id == action.id && $0.kind == .agreement && $0.target == actor && $0.status == .pending
            }) else { return }
            let accepted = action.action == "accept"
            let agreement = civic.decisions[index]
            civic.decisions[index].status = accepted ? .accepted : .declined
            log(accepted ? .agreed : .rejected, actor: actor, target: agreement.author, source: source,
                detail: accepted ? "Accepted \(agreement.title)." : "Declined \(agreement.title).")
        case (.collectivism, "contribute"), (.collectivism, "allocate"):
            guard let name = action.association, let resource = Self.clean(action.resource, limit: 48)?.lowercased(),
                  let units = action.units, (1...1_000).contains(units),
                  let group = associations.first(where: {
                      $0.kind == .working && $0.members.contains(actor) && $0.name.caseInsensitiveCompare(name) == .orderedSame
                  }) else { return }
            let balance = civic.pools[group.id]?[resource] ?? 0
            if action.action == "contribute" {
                guard balance < 100_000, units <= 100_000 - balance else { return }
                civic.pools[group.id, default: [:]][resource] = balance + units
                log(.contributed, actor: actor, association: group.id, source: source, detail: "Contributed \(units) \(resource).")
            } else {
                guard units <= balance, group.members.count >= 2, let target = participant(named: action.target),
                      group.members.contains(target), let terms = Self.clean(action.terms, limit: 480),
                      !civic.decisions.contains(where: {
                          $0.association == group.id && $0.resource == resource && $0.target == target && $0.status == .pending
                      }) else { return }
                civic.decisions.append(SocietyDecision(kind: .allocation, author: actor, target: target,
                    association: group.id, title: "\(units) \(resource)", terms: terms,
                    resource: resource, units: units, voters: group.members))
                log(.proposed, actor: actor, target: target, association: group.id, source: source,
                    detail: "Proposed allocating \(units) \(resource).")
            }
        case (.collectivism, "approve"), (.collectivism, "reject"):
            vote(on: action.id, approve: action.action == "approve", actor: actor, source: source)
        default: break
        }
    }

    private mutating func vote(on id: UUID?, approve: Bool, actor: UUID, source: Message) {
        guard let index = civic.decisions.firstIndex(where: {
            $0.id == id && $0.kind == .allocation && $0.status == .pending &&
                $0.voters.contains(actor) && !$0.approvals.contains(actor) && !$0.rejections.contains(actor)
        }), let group = civic.decisions[index].association, let resource = civic.decisions[index].resource,
              let units = civic.decisions[index].units,
              associations.contains(where: { $0.id == group && $0.members.contains(actor) }) else { return }
        if approve { civic.decisions[index].approvals.append(actor) }
        else { civic.decisions[index].rejections.append(actor) }
        let decision = civic.decisions[index]
        log(.voted, actor: actor, association: group, source: source,
            detail: approve ? "Voted for allocating \(decision.title)." : "Voted against allocating \(decision.title).")
        let majority = decision.voters.count / 2 + 1
        if decision.approvals.count >= majority {
            let balance = civic.pools[group]?[resource] ?? 0
            guard units <= balance, associations.contains(where: {
                $0.id == group && decision.target.map($0.members.contains) == true
            }) else {
                civic.decisions[index].status = .unavailable
                log(.rejected, actor: actor, association: group, source: source,
                    detail: "Allocation closed because the resource or recipient was unavailable.")
                return
            }
            civic.pools[group, default: [:]][resource] = balance - units
            civic.decisions[index].status = .accepted
            log(.allocated, actor: actor, target: decision.target, association: group, source: source,
                detail: "Allocated \(decision.title) after a majority vote.")
        } else if decision.voters.count - decision.rejections.count < majority {
            civic.decisions[index].status = .declined
            log(.rejected, actor: actor, association: group, source: source, detail: "The allocation did not receive a majority.")
        }
    }

    func civicContext(for agent: Agent) -> String {
        func name(_ id: UUID?) -> String { agents.first { $0.id == id }?.name ?? "former member" }
        let groups = associations.suffix(20).map { group in
            let members = group.members.map { name($0) }.joined(separator: ", ")
            let resources = (civic.pools[group.id] ?? [:]).sorted { $0.key < $1.key }
                .map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            return "\(group.name) [\(group.kind.rawValue)] members: \(members); purpose: \(group.purpose ?? "unspecified"); pool: \(resources)"
        }
        let invitations = civic.invitations.filter { $0.to == agent.id && $0.status == .pending }
            .compactMap { invite in
                associations.first { $0.id == invite.association }.map { "\($0.name) from \(name(invite.from))" }
            }
        let decisions = civic.decisions.suffix(20).map {
            "\($0.id.uuidString): \($0.kind.rawValue), \($0.status.rawValue), \($0.title), \($0.terms), from \(name($0.author)) to \(name($0.target))"
        }
        return """
            Associations: \(groups.joined(separator: " | "))
            Invitations addressed to you: \(invitations.joined(separator: " | "))
            Recorded decisions: \(decisions.joined(separator: " | "))
            """
    }

    private mutating func log(_ kind: SocietyEvent.Kind, actor: UUID, target: UUID? = nil,
                              association: UUID? = nil, source: Message, detail: String) {
        civic.events.append(SocietyEvent(kind: kind, actor: actor, target: target,
                                         association: association, message: source.id, detail: detail))
    }

    private func participant(named raw: String?) -> UUID? {
        guard let name = Self.clean(raw, limit: 64) else { return nil }
        let matches = agents.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches.first?.id : nil
    }

    private static func clean(_ raw: String?, limit: Int) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return String(value.prefix(limit))
    }

    private static func keywords(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }.map(String.init))
    }
}
