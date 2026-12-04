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
    private let runtime: EinoRuntime
    private let path: String

    public init(url: URL, runtime: EinoRuntime) {
        self.runtime = runtime
        path = url.path
    }

    public func load() async throws -> [Society] {
        var societies: [Society] = []
        _ = try await runtime.readDatabase(CoreDatabaseCommand(path: path), operation: "libraryLoad") { data in
            societies.append(try JSONDecoder().decode(Society.self, from: data))
        }
        return societies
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
