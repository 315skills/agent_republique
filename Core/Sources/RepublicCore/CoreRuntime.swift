import Darwin
import Foundation

struct CoreDatabaseCommand: Encodable {
    let path: String
    var id: UUID? = nil
    var snapshot: Data? = nil
    var expected: Data? = nil
    var workspace: RepublicWorkspace? = nil
    var simulation: SimulationAction? = nil
}

public struct CoreRuntime: Sendable {
    private let executable: URL

    private let credentials: CredentialSession

    public init(executable: URL) {
        self.executable = executable
        credentials = CredentialSession(executable: executable)
    }

    public static func bundled(in bundle: Bundle = .main) -> Self? {
        bundle.url(forAuxiliaryExecutable: "republic-core").map(Self.init(executable:))
    }

    private struct Usage: Decodable {
        let prompt_tokens: Int?
        let completion_tokens: Int?
    }

    private struct Event: Decodable {
        let type: String
        let version: Int
        let text: String?
        let models: [String]?
        let usage: Usage?
        let error: String?
        let errorCode: String?
        let httpStatus: Int?
        let snapshot: Data?
        let changed: Bool?
        let socket: String?
    }

    private struct ProviderInput: Encodable, Sendable {
        let version = 1
        let operation: String
        var credential: String? = nil
        var credentialSlot: String? = nil
        var broker: BrokerAddress? = nil
        var model: String? = nil
        var turns: [Turn]? = nil
        var structured: Bool? = nil
    }

    public func prepareAttachment(at url: URL, mode: String, slot: String) async throws -> String {
        struct Request: Encodable {
            let version = 1
            let operation = "attachment"
            let filePath: String
            let attachmentMode: String
            let credentialSlot: String
            let broker: BrokerAddress
        }
        let request = Request(filePath: url.path, attachmentMode: mode,
                              credentialSlot: slot, broker: try await credentials.address())
        let result = try await exchange(JSONEncoder().encode(request)) { _, _ in
            throw RepublicError.invalidResponse
        }
        guard let text = result.text, !text.isEmpty else { throw RepublicError.invalidResponse }
        return text
    }

    public func probePlaywright(origin: String) async throws -> String {
        struct Request: Encodable {
            let version = 1
            let operation = "playwrightProbe"
            let prompt: String
        }
        let result = try await exchange(JSONEncoder().encode(Request(prompt: origin))) { _, _ in
            throw RepublicError.invalidResponse
        }
        guard let origin = result.text else { throw RepublicError.invalidResponse }
        return origin
    }

    public func runTurn(in society: Society, for message: Message, meter: RequestMeter?, isAlarm: Bool,
                 peers: [SocietyNeighbor] = [], onProgress: (@Sendable (Society) async -> Void)?) async throws -> Society {
        struct Request: Encodable {
            struct Turn: Encodable {
                let snapshot: Data
                let source: Message
                let remaining: Int
                let alarm: Bool
                let peers: [SocietyNeighbor]
            }
            let version = 1
            let operation = "turn"
            let broker: BrokerAddress
            let turn: Turn
        }
        let request = Request(broker: try await credentials.address(),
                              turn: .init(snapshot: try JSONEncoder().encode(society), source: message,
                                          remaining: await meter?.remaining ?? 12, alarm: isAlarm, peers: peers))
        let result = try await exchange(JSONEncoder().encode(request)) { event, _ in
            switch event.type {
            case "request":
                try await meter?.reserve()
            case "usage":
                await meter?.report(ModelCompletion(text: "", inputTokens: event.usage?.prompt_tokens,
                                                     outputTokens: event.usage?.completion_tokens))
            case "progress":
                guard let snapshot = event.snapshot else { throw RepublicError.invalidResponse }
                try await onProgress?(JSONDecoder().decode(Society.self, from: snapshot))
            default: throw RepublicError.invalidResponse
            }
            return nil
        }
        guard let snapshot = result.snapshot else { throw RepublicError.invalidResponse }
        return try JSONDecoder().decode(Society.self, from: snapshot)
    }

    func readDatabase(_ command: CoreDatabaseCommand, operation: String,
                      onSnapshot: (Data) throws -> Void = { _ in }) async throws -> (snapshot: Data?, changed: Bool) {
        struct Request: Encodable {
            let version = 1
            let operation: String
            let database: CoreDatabaseCommand
        }
        let request = Request(operation: operation, database: command)
        let result = try await exchange(JSONEncoder().encode(request)) { event, _ in
            guard event.type == "snapshot", let data = event.snapshot else { throw RepublicError.invalidResponse }
            try onSnapshot(data)
            return nil
        }
        return (result.snapshot, result.changed == true)
    }

    func wakeDue(path: String, society: UUID) async throws -> Society? {
        struct Request: Encodable {
            let version = 1
            let operation = "wakeDue"
            let database: CoreDatabaseCommand
            let broker: BrokerAddress
        }
        let request = Request(database: .init(path: path, id: society),
                              broker: try await credentials.address())
        let result = try await exchange(JSONEncoder().encode(request)) { _, _ in
            throw RepublicError.invalidResponse
        }
        return try result.snapshot.map { try JSONDecoder().decode(Society.self, from: $0) }
    }

    private func providerRequest(_ request: ProviderInput) async throws -> Event {
        try await exchange(JSONEncoder().encode(request)) { _, _ in
            throw RepublicError.invalidResponse
        }
    }

    func models(credential: String? = nil, slot: String? = nil) async throws -> [String] {
        let broker = try await slot == nil ? nil : credentials.address()
        let request = ProviderInput(operation: "models", credential: credential, credentialSlot: slot, broker: broker)
        let result = try await providerRequest(request)
        guard let models = result.models, !models.isEmpty else { throw RepublicError.invalidResponse }
        return models
    }

    func credentialOperation(_ operation: String, slot: String, secret: String? = nil) async throws {
        let broker = try await credentials.address()
        _ = try await providerRequest(ProviderInput(operation: operation, credential: secret, credentialSlot: slot,
                                                    broker: broker))
    }

    func completion(model: String, credential: String? = nil, slot: String? = nil,
                    turns: [Turn], structured: Bool) async throws -> ModelCompletion {
        let broker = try await slot == nil ? nil : credentials.address()
        let request = ProviderInput(operation: "complete", credential: credential, credentialSlot: slot, broker: broker,
                                    model: model, turns: turns, structured: structured)
        let result = try await providerRequest(request)
        guard let text = result.text, !text.isEmpty else { throw RepublicError.invalidResponse }
        return ModelCompletion(text: text, inputTokens: result.usage?.prompt_tokens, outputTokens: result.usage?.completion_tokens)
    }

    private func workerError(_ event: Event) -> RepublicError {
        switch event.errorCode {
        case "http": .http(event.httpStatus ?? 500)
        case "credential": .missingCredential
        case "noAgents": .noAgents
        case "budget": .requestBudget
        case "unsupportedProvider": .unsupportedProvider
        case "locked": .credentialLocked
        case "keychain": .keychain(Int32(clamping: event.httpStatus ?? -1))
        case "storage": .storage(event.error ?? "Could not open the project database.")
        case "credentialSession": .agentRuntime("Could not reach the credential session.")
        case "certificate": .certificateRejected
        case "tls": .secureConnection
        case "timeout": .requestTimedOut
        case "network": .networkUnavailable
        case "invalidResponse": .invalidResponse
        default: .agentRuntime(String((event.error ?? "The turn failed.").prefix(240)))
        }
    }

    private func exchange(_ request: Data, handle: (Event, Data) async throws -> Data?) async throws -> Event {
        try Task.checkCancellation()
        let worker = try WorkerProcess(executable: executable)
        return try await withTaskCancellationHandler {
            defer { worker.stop() }
            try Task.checkCancellation()
            try worker.send(request)
            for try await line in worker.output.bytes.lines {
                try Task.checkCancellation()
                let data = Data(line.utf8)
                guard data.count <= 160 * 1024 * 1024,
                      let event = try? JSONDecoder().decode(Event.self, from: data), event.version == 1
                else { throw RepublicError.agentRuntime("The worker sent an invalid event.") }
                if event.type == "result" { return event }
                if event.type == "error" { throw workerError(event) }
                if let reply = try await handle(event, data) { try worker.send(reply) }
            }
            try Task.checkCancellation()
            throw RepublicError.agentRuntime("The worker exited before finishing.")
        } onCancel: {
            worker.stop()
        }
    }

    private struct BrokerAddress: Encodable, Sendable {
        let path: String
        let token: String
    }

    private actor CredentialSession {
        private let executable: URL
        private var session: Task<(WorkerProcess, BrokerAddress), Error>?

        init(executable: URL) { self.executable = executable }

        func address() async throws -> BrokerAddress {
            if let session {
                let (worker, address) = try await session.value
                if worker.isRunning { return address }
                self.session = nil
            }
            let executable = self.executable
            let task = Task {
                struct Request: Encodable {
                    let version = 1
                    let operation = "credentialBroker"
                    let brokerToken: String
                }
                let token = UUID().uuidString + UUID().uuidString
                let worker = try WorkerProcess(executable: executable)
                do {
                    try worker.send(JSONEncoder().encode(Request(brokerToken: token)))
                    var iterator = worker.output.bytes.lines.makeAsyncIterator()
                    guard let reply = try await iterator.next(),
                          let event = try? JSONDecoder().decode(Event.self, from: Data(reply.utf8)),
                          event.type == "result", let path = event.socket else {
                        throw RepublicError.agentRuntime("The credential session could not start.")
                    }
                    return (worker, BrokerAddress(path: path, token: token))
                } catch {
                    worker.stop()
                    throw error
                }
            }
            session = task
            do { return try await task.value.1 }
            catch {
                session = nil
                throw error
            }
        }
    }

    private final class WorkerProcess: @unchecked Sendable {
        private let process = Process()
        private let lock = NSLock()
        private let input: FileHandle
        let output: FileHandle
        private var stopped = false

        init(executable: URL) throws {
            let inputPipe = Pipe()
            let outputPipe = Pipe()
            input = inputPipe.fileHandleForWriting
            output = outputPipe.fileHandleForReading
            _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
            process.executableURL = executable
            process.arguments = ["ipc"]
            var environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "LANG": "en_US.UTF-8"]
            for key in ["HOME", "TMPDIR", "AGENT_REPUBLIQUE_PLAYWRIGHT_DIR",
                        "AGENT_REPUBLIQUE_MCP_URL", "AGENT_REPUBLIQUE_MCP_TOOLS",
                        "AGENT_REPUBLIQUE_WEB_PROVIDER", "AGENT_REPUBLIQUE_JINA_API_KEY", "AGENT_REPUBLIQUE_DEEPSEEK_TOOL_KEY",
                        "AGENT_REPUBLIC_MCP_URL", "AGENT_REPUBLIC_MCP_TOOLS", "AGENT_REPUBLIC_PLAYWRIGHT_DIR"] {
                environment[key] = ProcessInfo.processInfo.environment[key]
            }
            process.environment = environment
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() }
            catch { throw RepublicError.agentRuntime("The bundled worker couldn’t start.") }
        }

        var isRunning: Bool { lock.withLock { !stopped && process.isRunning } }

        deinit { try? input.close() }

        func send(_ line: Data) throws {
            var packet = line
            packet.append(0x0A)
            do { try input.write(contentsOf: packet) }
            catch {
                try Task.checkCancellation()
                throw RepublicError.agentRuntime("The worker closed its input.")
            }
        }

        func stop() {
            lock.withLock {
                guard !stopped else { return }
                stopped = true
                if process.isRunning { process.terminate() }
            }
        }
    }
}
