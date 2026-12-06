import Foundation

public enum CredentialAvailability: Equatable, Sendable {
    case available, locked, missing
}

public protocol CredentialStore: Sendable {
    func get(_ connection: Connection) throws -> String?
    func put(_ secret: String, for connection: Connection) throws
    func availability(_ connection: Connection) -> CredentialAvailability
    func unlock(_ connection: Connection) throws -> Bool
}

public extension CredentialStore {
    func availability(_ connection: Connection) -> CredentialAvailability {
        do { return try get(connection) == nil ? .missing : .available }
        catch RepublicError.credentialLocked { return .locked }
        catch { return .locked }
    }

    func unlock(_ connection: Connection) throws -> Bool { try get(connection) != nil }
}

public actor SQLiteLibrary {
    private let runtime: CoreRuntime
    private let path: String

    public init(url: URL, runtime: CoreRuntime) {
        self.runtime = runtime
        path = url.path
    }

    public func wakeDue(in society: UUID) async throws -> Society? {
        try await runtime.wakeDue(path: path, society: society)
    }

    public func load() async throws -> [Society] {
        var societies: [Society] = []
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path), operation: "libraryLoad") { data in
            societies.append(try JSONDecoder().decode(Society.self, from: data))
        }
        return societies
    }

    public func loadWorkspaces() async throws -> [RepublicWorkspace] {
        var workspaces: [RepublicWorkspace] = []
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path), operation: "workspaceLoad") { data in
            workspaces.append(try JSONDecoder().decode(RepublicWorkspace.self, from: data))
        }
        return workspaces
    }

    public func create(_ society: Society, in workspace: RepublicWorkspace) async throws -> Society {
        var member = society
        member.workspaceID = workspace.id
        let request = CoreDatabaseCommand(path: path, id: member.id, snapshot: try JSONEncoder().encode(member),
                                          workspace: workspace)
        let result = try await runtime.readDatabase(request, operation: "workspaceAddSociety")
        guard let snapshot = result.snapshot else { throw RepublicError.invalidResponse }
        return try JSONDecoder().decode(Society.self, from: snapshot)
    }

    public func removeWorkspace(_ id: UUID) async throws {
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path, id: id), operation: "workspaceRemove")
    }

    public func workspaceChat(_ id: UUID) async throws -> [WorkspaceChatEntry] {
        var entries: [WorkspaceChatEntry] = []
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path, id: id), operation: "workspaceChatLoad") { data in
            entries.append(try JSONDecoder().decode(WorkspaceChatEntry.self, from: data))
        }
        return entries
    }

    public func clearWorkspaceChat(_ id: UUID) async throws {
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path, id: id), operation: "workspaceChatClear")
    }

    public func removeConversation(in society: UUID, recipientID: UUID?, threadID: UUID?) async throws -> Society {
        try await update(society) { value in
            let removed = Set(value.messages(recipientID: recipientID, threadID: threadID).map(\.id))
            value.messages.removeAll { removed.contains($0.id) }
            value.civic.outbox.removeAll { removed.contains($0.id) }
            value.civic.insights.removeAll { removed.contains($0.source) }
        }
    }

    public func advance(_ workspace: RepublicWorkspace) async throws -> [Society] {
        var societies: [Society] = []
        let request = CoreDatabaseCommand(path: path, id: workspace.id, workspace: workspace)
        _ = try await runtime.readDatabase(request, operation: "workspaceAdvance") { data in
            societies.append(try JSONDecoder().decode(Society.self, from: data))
        }
        return societies
    }

    public func simulate(_ action: SimulationAction, society: UUID, workspace: RepublicWorkspace) async throws -> Society {
        let request = CoreDatabaseCommand(path: path, id: society, workspace: workspace, simulation: action)
        let result = try await runtime.readDatabase(request, operation: "simulationAction")
        guard let snapshot = result.snapshot else { throw RepublicError.invalidResponse }
        return try JSONDecoder().decode(Society.self, from: snapshot)
    }

    public func save(_ society: Society) async throws {
        let change = CoreDatabaseCommand(path: path, id: society.id, snapshot: try JSONEncoder().encode(society))
        _ = try await runtime.readDatabase(change, operation: "librarySave")
    }

    public func update(_ id: UUID, _ mutation: @Sendable (inout Society) throws -> Void) async throws -> Society {
        let read = CoreDatabaseCommand(path: path, id: id)
        for _ in 0..<12 {
            let result = try await runtime.readDatabase(read, operation: "libraryRead")
            guard let snapshot = result.snapshot else { throw RepublicError.storage("This society was removed.") }
            var society = try JSONDecoder().decode(Society.self, from: snapshot)
            try mutation(&society)
            society.civic.revision += 1
            let change = CoreDatabaseCommand(path: path, id: id, snapshot: try JSONEncoder().encode(society), expected: snapshot)
            if try await runtime.readDatabase(change, operation: "libraryReplace").changed { return society }
        }
        throw RepublicError.storage("This society changed while saving. Try again.")
    }

    public func remove(_ id: UUID) async throws {
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path, id: id), operation: "libraryRemove")
    }
}
