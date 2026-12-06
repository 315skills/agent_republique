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
        case formed, invited, joined, declined, abstained, left, offered, agreed, rejected, contributed, proposed, voted, allocated, observed, taskChanged, toolUsed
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
    public enum Status: String, Codable, Sendable { case pending, accepted, declined, abstained, closed }
    public var id = UUID()
    public let association: UUID
    public let from: UUID
    public let to: UUID
    public var status = Status.pending
}

public struct AgentInsight: Codable, Identifiable, Sendable {
    public let archivedGameText: String?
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
    public var features: [String]? = nil
    public var playwright = false
    public var agentID: UUID? = nil
    public var origin: String? = nil
    public var interact = false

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
}
