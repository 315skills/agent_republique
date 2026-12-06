import Foundation

public struct SocietySimulation: Codable, Sendable {
    public struct Bank: Codable, Sendable {
        public let governor: UUID
        public let manager: UUID
    }
    public struct Printing: Codable, Identifiable, Sendable {
        public let id: UUID
        public let amount: Int
    }
    public struct Offer: Codable, Identifiable, Sendable {
        public let id: UUID
        public let seller: UUID
        public let title: String
        public let kind: String
        public let price: Int
    }
    public struct Institution: Codable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let kind: String
        public let members: [UUID]
        public let founder: UUID?
        public let state: UUID?
        public let deployed: Bool?
    }

    public struct FallenMember: Codable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let mascot: Mascot?
        public let day: Int
        public let front: String
    }

    public struct FederalState: Codable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let founder: UUID
        public let head: UUID?
        public let approved: Bool
        public let members: [UUID]
        public let score: Int
    }
    public struct ServiceOffer: Codable, Identifiable, Sendable {
        public let id: UUID
        public let company: UUID?
        public let title: String?
        public let employer: UUID
        public let worker: UUID
        public let pay: Int
    }

    public let mode: String
    public let day: Int
    public let nextElection: Int?
    public let legacyStatesMigrated: Bool?
    public let president: UUID?
    public let leadership: String?
    public let ballots: [String: Int]?
    public let ideology: String
    public let alignment: [String: String]
    public let balances: [String: Int]?
    public let treasury: Int?
    public let issued: Int?
    public let bank: Bank?
    public let requests: [Printing]?
    public let offers: [Offer]?
    public let institutions: [Institution]
    public let relations: [String: String]
    public let events: [String]
    public let states: [FederalState]?
    public let service: [ServiceOffer]?
    public let fallen: [FallenMember]?

    private var baseSupply: Int { max(100, (balances?.count ?? 0) * 100) }
    public var inflation: Int { (issued ?? 0) * 100 / baseSupply }

    public func marketPrice(_ base: Int) -> Int {
        base + (base * (issued ?? 0) + baseSupply - 1) / baseSupply
    }
}

public struct SimulationAction: Encodable, Sendable {
    public let action: String
    public let target: String?
    public let id: UUID?
    public let kind: String?
    public let title: String?
    public let amount: Int?

    public init(_ action: String, target: String? = nil, id: UUID? = nil,
                kind: String? = nil, title: String? = nil, amount: Int? = nil) {
        self.action = action
        self.target = target
        self.id = id
        self.kind = kind
        self.title = title
        self.amount = amount
    }
}

public struct SocietyNeighbor: Encodable, Sendable {
    public let id: UUID
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct WorkspaceChatEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public let author: String?
    public let text: String

    public init(author: String? = nil, text: String) {
        self.author = author
        self.text = text
    }
}
