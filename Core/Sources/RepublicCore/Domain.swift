import Foundation

public enum Provider: String, Codable, CaseIterable, Sendable {
    case deepSeek = "DeepSeek"
    case openAI = "OpenAI API"
    case chatGPT = "ChatGPT / Codex"
    case anthropic = "Claude API"
    case claudeAccount = "Claude account"
}

public enum CredentialKind: String, Codable, Sendable {
    case apiKey, accountSession
}

public struct Connection: Codable, Hashable, Sendable {
    public var provider: Provider
    public var kind: CredentialKind
    public var slot: String

    public init(provider: Provider = .deepSeek, kind: CredentialKind = .apiKey, slot: String = "deepseek.shared") {
        self.provider = provider
        self.kind = kind
        self.slot = slot
    }
}

public enum Shape: String, Codable, CaseIterable, Sendable {
    case circle, bloom, spark, triangle, square, burst, cloud, hexagon, heart, flame
}

public enum Tint: String, Codable, CaseIterable, Sendable {
    case blue, green, purple, gold, pink, lilac, sky, mint
}

public struct Mascot: Codable, Hashable, Sendable {
    public var shape: Shape
    public var tint: Tint

    public init(shape: Shape, tint: Tint) {
        self.shape = shape
        self.tint = tint
    }
}

public enum DiscussionFocus: String, Codable, CaseIterable, Sendable {
    case analysis, experimentation, design, coordination, review, resources

    public var label: String {
        switch self {
        case .analysis: "Analysis"
        case .experimentation: "Experimentation"
        case .design: "Design"
        case .coordination: "Coordination"
        case .review: "Critical review"
        case .resources: "Resources"
        }
    }

    var description: String {
        switch self {
        case .analysis: "Look for usable evidence, comparisons, and clear success criteria."
        case .experimentation: "Find an inexpensive experiment and learn from what happens."
        case .design: "Explore alternatives and how the outcome will be experienced."
        case .coordination: "Notice dependencies, tradeoffs, and what people need to agree on."
        case .review: "Notice weak assumptions, counterexamples, and missing evidence."
        case .resources: "Consider effort, cost, available tools, and how resources are shared."
        }
    }
}

public struct Agent: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var mascot: Mascot
    public var connection: Connection?
    public var model: String?
    public var focus: DiscussionFocus?
    public var instructions = ""
    public var userNote = ""
    public var memories: [String] = []
    public var traits: [String] = []
    public var alarms: [Date] = []
    public var wakeReason: String?
    public var archivedGameWakeReason: String?

    public var discussionFocus: DiscussionFocus {
        let value = id.uuidString.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        return focus ?? DiscussionFocus.allCases[Int(UInt(bitPattern: value) % UInt(DiscussionFocus.allCases.count))]
    }

    public init(name: String, mascot: Mascot) {
        self.name = name
        self.mascot = mascot
    }
}

public enum PresetID: String, Codable, CaseIterable, Sendable {
    case republic = "presidential-republic"
    case capitalism = "anarcho-capitalism"
    case collectivism = "collectivist-anarchism"
    case primitivism = "anarcho-primitivism"
    case socialDemocracy = "social-democracy"
    case socialism = "socialism"
    case ultranationalism = "ultranationalism"
}

public struct Preset: Identifiable, Sendable {
    public var id: PresetID
    public var name: String
    public var description: String
    public var agentPolicy: String
    // Approximate Political Compass placement for this simulation, on a −10…+10 scale.
    public var economicPosition: Double
    public var authorityPosition: Double
    public var accent: Tint
    public var features: [String]
    public var allowsWorkingAssociations = false

    public var isDemocratic: Bool { id == .republic || id == .socialDemocracy }

    public static let catalogue = [
        Preset(id: .republic, name: "Classical liberalism",
               description: "A classical liberal republic with limited government, federal states, and private enterprise.",
               agentPolicy: "Protect individual liberty and voluntary contracts. The president coordinates public institutions and approves new states.", economicPosition: 3.5, authorityPosition: -2.0, accent: .gold,
               features: ["Presidency", "Federal states", "Private enterprise"]),
        Preset(id: .capitalism, name: "Anarcho-capitalism",
               description: "Independent agents coordinate through voluntary agreements, private associations, and exchange.",
               agentPolicy: "Coordinate through voluntary agreements and exchange. Propose private associations around shared goals.", economicPosition: 6.8, authorityPosition: -7.0, accent: .gold,
               features: ["Private ownership", "Voluntary exchange", "Independent associations"]),
        Preset(id: .collectivism, name: "Collectivist anarchism",
               description: "Self-managed working groups share resources and coordinate through collective decisions.",
               agentPolicy: "Coordinate as equals through self-managed groups. Organize work associations and share resources by consent.", economicPosition: -8.0, authorityPosition: -8.5, accent: .green,
               features: ["Shared resources", "Collective decisions", "Self-managed groups"], allowsWorkingAssociations: true),
        Preset(id: .primitivism, name: "Anarcho-primitivism",
               description: "Small groups favor direct cooperation, simple tools, and a deliberately rough, playful voice.",
               agentPolicy: "Favor small groups and simple tools. Speak like a playful fictional cave-dweller or ape in short, understandable phrases.", economicPosition: -5.0, authorityPosition: -9.4, accent: .green,
               features: ["Small communities", "Simple tools", "Direct cooperation"]),
        Preset(id: .socialDemocracy, name: "Social democracy",
               description: "Members can trade services, and higher balances help fund a safety net.",
               agentPolicy: "Gamespace days tax high balances and fund low balances. Members can negotiate voluntary agreements.",
               economicPosition: -3.2, authorityPosition: 0.8, accent: .pink, features: ["Paid services", "Progressive contributions", "Safety net"]),
        Preset(id: .socialism, name: "Socialism",
               description: "Worker councils plan the allocation of shared resources.",
               agentPolicy: "Working associations vote on allocations. Gamespace residents receive equal treasury dividends when the treasury can afford them.",
               economicPosition: -8.5, authorityPosition: 7.0, accent: .pink, features: ["Worker councils", "Shared dividends", "Allocation votes"], allowsWorkingAssociations: true),
        Preset(id: .ultranationalism, name: "Ultranationalism",
               description: "A fictional authoritarian system centralizes resources and privileges supporters.",
               agentPolicy: "Gamespace days collect a compulsory levy and distribute treasury stipends to loyal members.",
               economicPosition: 3.0, authorityPosition: 8.5, accent: .blue, features: ["Compulsory levy", "Loyalty stipends", "Central treasury"])
    ]

    public static func get(_ id: PresetID) -> Preset {
        catalogue.first { $0.id == id } ?? catalogue[0]
    }
}

public struct DiscussionHandoff: Codable, Sendable {
    public let agentID: UUID?
    public let question: String?
}

public struct Message: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var agentID: UUID?
    public var recipientID: UUID?
    public var threadID: UUID?
    public var senderName: String?
    public var senderMascot: Mascot?
    public var addressedAgentID: UUID?
    public var inReplyTo: UUID?
    public var discussionHandoff: DiscussionHandoff?
    public var archivedGameText: String?
    public var text: String
    public var date = Date()

    public init(agentID: UUID? = nil, recipientID: UUID? = nil, threadID: UUID? = nil,
                senderName: String? = nil, senderMascot: Mascot? = nil, addressedAgentID: UUID? = nil,
                inReplyTo: UUID? = nil, text: String) {
        self.agentID = agentID
        self.recipientID = recipientID
        self.threadID = threadID
        self.senderName = senderName
        self.senderMascot = senderMascot
        self.addressedAgentID = addressedAgentID
        self.inReplyTo = inReplyTo
        self.text = text
    }
}

public struct Association: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var kind: Kind
    public var members: [UUID]
    public var purpose: String?

    public enum Kind: String, Codable, Sendable { case working, personal }

    public init(name: String, kind: Kind, members: [UUID], purpose: String? = nil) {
        self.name = name
        self.kind = kind
        self.members = members
        self.purpose = purpose
    }
}

public struct RepublicWorkspace: Codable, Identifiable, Sendable {
    public enum Mode: String, Codable, Sendable { case work, play }

    public let id: UUID
    public var name: String
    public var mode: Mode

    public init(id: UUID = UUID(), name: String, mode: Mode = .work) {
        self.id = id
        self.name = name
        self.mode = mode
    }
}

public struct Society: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var workspaceID: UUID?
    public var simulation: SocietySimulation?
    public var containingWorkspaceID: UUID { workspaceID ?? id }
    public var name: String
    public var agents: [Agent]
    public var preset: PresetID
    public var model: String
    public var connection = Connection()
    public var views: [String] = []
    public var messages: [Message] = []
    public var associations: [Association] = []
    private var civicState: CivicState?
    public var civic: CivicState {
        get { civicState ?? CivicState() }
        set { civicState = newValue }
    }

    public mutating func removeAgent(_ id: UUID) {
        guard let agent = agents.first(where: { $0.id == id }) else { return }
        for index in messages.indices where messages[index].agentID == id {
            if messages[index].senderName == nil { messages[index].senderName = agent.name }
            if messages[index].senderMascot == nil { messages[index].senderMascot = agent.mascot }
        }
        for index in associations.indices { associations[index].members.removeAll { $0 == id } }
        associations.removeAll { $0.members.isEmpty }
        let liveGroups = Set(associations.map(\.id))
        for index in civic.invitations.indices where civic.invitations[index].status == .pending {
            let invitation = civic.invitations[index]
            if invitation.from == id || invitation.to == id || !liveGroups.contains(invitation.association) {
                civic.invitations[index].status = .closed
            }
        }
        for index in civic.decisions.indices where civic.decisions[index].status == .pending {
            let decision = civic.decisions[index]
            if decision.target == id || decision.author == id || decision.voters.contains(id) ||
                decision.association.map({ !liveGroups.contains($0) }) == true {
                civic.decisions[index].status = .unavailable
            }
        }
        for index in civic.outbox.indices where civic.outbox[index].status == .queued || civic.outbox[index].status == .stopped {
            if messages.contains(where: { $0.id == civic.outbox[index].id && $0.recipientID == id }) {
                civic.outbox[index].status = .failed
                civic.outbox[index].error = "The recipient was removed."
            }
        }
        agents.removeAll { $0.id == id }
    }

    public func messages(recipientID: UUID?, threadID: UUID? = nil) -> [Message] {
        messages.filter { $0.recipientID == recipientID && $0.threadID == threadID }
    }

    public init(name: String, agents: [Agent], preset: PresetID, model: String) {
        self.name = name
        self.agents = agents
        self.preset = preset
        self.model = model
    }
}

public enum MascotFactory {
    public static let names = [
        "luna", "astra", "river", "sky", "adam", "nova", "milo", "iris", "echo", "eli",
        "theo", "atlas", "nyx", "orbi", "pixel", "halo", "lumi", "nexo", "eon", "miro",
        "oreo", "zeno", "viro", "novi", "ollo", "nebo", "veko", "oz", "iskra", "lingua"
    ]

    public static func create(count: Int, alongside existing: [Agent]) -> [Agent] {
        let count = min(max(count, 0), 30)
        var agents = existing
        for _ in 0..<count {
            let shape = Shape.allCases.shuffled().min { lhs, rhs in
                agents.count { $0.mascot.shape == lhs } < agents.count { $0.mascot.shape == rhs }
            } ?? .circle
            let used = agents.filter { $0.mascot.shape == shape }
            let tint = Tint.allCases.shuffled().min { lhs, rhs in
                used.count { $0.mascot.tint == lhs } < used.count { $0.mascot.tint == rhs }
            } ?? .blue
            let usedNames = Set(used.map { $0.name.lowercased() })
            let globalNames = Set(agents.map { $0.name.lowercased() })
            let firstNames = names.shuffled()
            let compound = firstNames.flatMap { first in names.shuffled().map { first + " " + $0 } }
            let name = firstNames.first { !globalNames.contains($0) }
                ?? firstNames.first { !usedNames.contains($0) }
                ?? compound.first { !usedNames.contains($0) }
                ?? firstNames[0] + " " + firstNames[1] + " " + String(agents.count + 1)
            let previous = agents.map(\.discussionFocus)
            var agent = Agent(name: name, mascot: Mascot(shape: shape, tint: tint))
            agent.focus = DiscussionFocus.allCases.shuffled().min { lhs, rhs in
                previous.count { $0 == lhs } < previous.count { $0 == rhs }
            }
            agents.append(agent)
        }
        return Array(agents.dropFirst(existing.count))
    }
}
