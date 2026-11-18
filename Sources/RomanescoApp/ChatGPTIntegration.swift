import CryptoKit
import Combine
import Darwin
import Foundation
import RomanescoKit
import Security

struct ChatGPTMessage: Codable, Hashable, Sendable, Identifiable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
        case developer
    }

    let id: UUID
    var role: Role
    var text: String

    init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

struct ChatGPTModel: Codable, Hashable, Sendable, Identifiable {
    var id: String { slug }
    let slug: String
    let displayName: String
}

struct ChatGPTCommunicationTrace: Identifiable, Hashable, Sendable {
    enum Outcome: Hashable, Sendable {
        case running
        case succeeded
        case failed
    }

    let id: UUID
    let startedAt: Date
    var finishedAt: Date?
    let endpoint: String
    let method: String
    let model: String
    let requestHeaders: String
    let requestBody: String
    var responseStatus: String?
    var responseHeaders: String?
    var rawResponseBody = ""
    var extractedOutput = ""
    var parsedOutput: String?
    var errorDescription: String?
    var humanRequest: String?
    var humanContextSummary: String?
    var humanResponse: String?
    var humanAssignments: [String] = []
    var interpretation: String?
    var outcome: Outcome = .running
}

struct ChatGPTTracePresentation: Sendable {
    let userRequest: String
    let contextSummary: String
}

struct ChatGPTSendResult: Sendable {
    let text: String
    let traceID: UUID?
}

enum ChatGPTConnectionStatus: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(account: String)
    case failed(String)
}

enum ChatGPTIntegrationError: LocalizedError, Equatable {
    case authorizationCancelled
    case authorizationFailed(String)
    case callbackInvalid
    case stateMismatch
    case missingIssuedClientID
    case invalidToken(String)
    case planUsageNotGranted
    case notConnected
    case noModelAvailable
    case requestFailed(String)
    case incompleteResponse

    var errorDescription: String? {
        switch self {
        case .authorizationCancelled:
            String(localized: "Die ChatGPT-Anmeldung wurde abgebrochen.")
        case .authorizationFailed(let detail):
            String.localizedStringWithFormat(String(localized: "Die ChatGPT-Anmeldung ist fehlgeschlagen: %@"), detail)
        case .callbackInvalid:
            String(localized: "Die Antwort der ChatGPT-Anmeldung war ungültig.")
        case .stateMismatch:
            String(localized: "Die ChatGPT-Anmeldung konnte nicht sicher zugeordnet werden.")
        case .missingIssuedClientID:
            String(localized: "ChatGPT hat keine gültige App-Registrierung zurückgegeben.")
        case .invalidToken(let detail):
            String.localizedStringWithFormat(String(localized: "Die ChatGPT-Identität konnte nicht geprüft werden: %@"), detail)
        case .planUsageNotGranted:
            String(localized: "Die Nutzung deines ChatGPT-Plans wurde nicht freigegeben.")
        case .notConnected:
            String(localized: "ChatGPT ist nicht verbunden.")
        case .noModelAvailable:
            String(localized: "Für dieses ChatGPT-Konto ist kein Modell verfügbar.")
        case .requestFailed(let detail):
            String.localizedStringWithFormat(String(localized: "Die ChatGPT-Anfrage ist fehlgeschlagen: %@"), detail)
        case .incompleteResponse:
            String(localized: "Die ChatGPT-Antwort wurde nicht vollständig übertragen.")
        }
    }
}

/// Device-local ChatGPT connection and inference service. Credentials never
/// leave this type and are stored only in the device Keychain.
@MainActor
final class ChatGPTConnectionController: ObservableObject {
    @Published private(set) var status: ChatGPTConnectionStatus = .disconnected
    @Published private(set) var models: [ChatGPTModel] = []
    @Published var selectedModel: String?
    @Published private(set) var authorizationURL: URL?
    @Published private(set) var streamedResponse = ""
    @Published private(set) var connectionWarning: String?
    @Published private(set) var communicationTraces: [ChatGPTCommunicationTrace] = []

    static let manageUsageURL = URL(string: "https://chatgpt.com/settings/usage")!

    private let mockMode: Bool
    private let mockModelLoadingFailure: Bool
    private let session: URLSession
    private let credentialsStore: any ChatGPTCredentialStoring
    private var connectionID = UUID()
    private var refreshTask: Task<ChatGPTCredentials, Error>?
    private let defaults: UserDefaults
    private var credentials: ChatGPTCredentials?
    private var authorizationTask: Task<Void, Never>?
    private var loopbackListener: ChatGPTLoopbackListener?
    private var authorizationAttemptID: UUID?

    private static let authorizationEndpoint = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    private static let tokenEndpoint = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    private static let jwksEndpoint = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    private static let revocationEndpoint = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    private static let modelsEndpoint = URL(string: "https://api.openai.com/v1/models")!
    private static let responsesEndpoint = URL(string: "https://api.openai.com/v1/responses")!
    private static let resource = "https://api.openai.com/v1"
    private static let requiredScope = "chatgpt.tokens.use.direct"
    private static let hostIDKey = "Romanesco.ChatGPT.HostID"
    private static let pendingClientIDKey = "Romanesco.ChatGPT.PendingClientID"
    private static let selectedModelKey = "Romanesco.ChatGPT.SelectedModel"

    init(
        mockMode: Bool = false,
        mockModelLoadingFailure: Bool = false,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard,
        credentialsStore: any ChatGPTCredentialStoring = ChatGPTCredentialStore()
    ) {
        self.mockMode = mockMode
        self.mockModelLoadingFailure = mockModelLoadingFailure
        self.session = session
        self.credentialsStore = credentialsStore
        self.defaults = defaults
        selectedModel = defaults.string(forKey: Self.selectedModelKey)

        if mockMode {
            if mockModelLoadingFailure {
                connectionWarning = Self.modelLoadingWarning(for: ChatGPTIntegrationError.noModelAvailable)
            } else {
                models = [ChatGPTModel(slug: "romanesco-mock", displayName: "ChatGPT (Vorschau)")]
                selectedModel = "romanesco-mock"
            }
            status = .connected(account: "Simulator-Vorschau")
        } else if let saved = try? credentialsStore.load() {
            credentials = saved
            status = .connected(account: saved.displayName)
        }
    }

    deinit {
        authorizationTask?.cancel()
        loopbackListener?.cancel()
    }

    /// Starts the loopback listener and publishes an authorization URL suitable
    /// for presentation in SFSafariViewController. Completion is reflected in
    /// `status`; the UI can dismiss its browser when `authorizationURL` becomes nil.
    func startAuthorization() async {
        guard !mockMode else { return }
        cancelAuthorization()
        invalidateRefresh()
        let attemptID = UUID()
        authorizationAttemptID = attemptID
        connectionWarning = nil
        status = .connecting

        do {
            let listener = ChatGPTLoopbackListener()
            loopbackListener = listener
            let redirectURI = try await listener.start()
            guard authorizationAttemptID == attemptID else {
                listener.cancel()
                return
            }
            let attempt = try makeAuthorizationAttempt(redirectURI: redirectURI)
            authorizationURL = attempt.url
            authorizationTask = Task { [weak self, listener] in
                do {
                    let callback = try await listener.callback()
                    try Task.checkCancellation()
                    try await self?.finishAuthorization(callback, attempt: attempt, attemptID: attemptID)
                } catch is CancellationError {
                    self?.finishCancelledAuthorization(attemptID: attemptID)
                } catch {
                    self?.finishFailedAuthorization(error, attemptID: attemptID)
                }
            }
        } catch {
            finishFailedAuthorization(error, attemptID: attemptID)
        }
    }

    func cancelAuthorization() {
        authorizationAttemptID = nil
        authorizationTask?.cancel()
        authorizationTask = nil
        loopbackListener?.cancel()
        loopbackListener = nil
        authorizationURL = nil
        if status == .connecting { status = .disconnected }
    }

    func authorizationBrowserDismissed() {
        let wasConnecting = status == .connecting
        cancelAuthorization()
        if wasConnecting {
            status = .failed(ChatGPTIntegrationError.authorizationCancelled.localizedDescription)
        }
    }

    func refreshModels() async throws {
        if mockMode {
            if mockModelLoadingFailure {
                throw ChatGPTIntegrationError.noModelAvailable
            }
            if models.isEmpty {
                models = [ChatGPTModel(slug: "romanesco-mock", displayName: "ChatGPT (Vorschau)")]
                selectedModel = "romanesco-mock"
            }
            return
        }
        let id = connectionID
        let token = try await validAccessToken()
        var request = URLRequest(url: Self.modelsEndpoint)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard id == connectionID else { throw CancellationError() }
        try Self.requireSuccess(response, data: data)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let rawModels = (object?["models"] as? [[String: Any]]) ?? (object?["data"] as? [[String: Any]]) ?? []
        models = rawModels.compactMap { raw in
            guard (raw["visibility"] as? String).map({ $0 == "list" }) ?? true else { return nil }
            guard let slug = raw["slug"] as? String ?? raw["id"] as? String, !slug.isEmpty else { return nil }
            return ChatGPTModel(slug: slug, displayName: raw["display_name"] as? String ?? slug)
        }
        guard !models.isEmpty else { throw ChatGPTIntegrationError.noModelAvailable }
        if !models.contains(where: { $0.slug == selectedModel }) {
            selectedModel = models[0].slug
            defaults.set(selectedModel, forKey: Self.selectedModelKey)
        }
    }

    func retryModelLoading() async {
        let id = connectionID
        do {
            try await refreshModels()
            connectionWarning = nil
        } catch {
            if id == connectionID { connectionWarning = Self.modelLoadingWarning(for: error) }
        }
    }

    func chooseModel(_ slug: String) {
        guard models.contains(where: { $0.slug == slug }) else { return }
        selectedModel = slug
        defaults.set(slug, forKey: Self.selectedModelKey)
    }

    /// Sends the complete Romanesco-owned conversation. The OAuth preview does
    /// not persist server-side conversation state, so every required turn is
    /// included in `messages` on every request.
    func send(
        messages: [ChatGPTMessage],
        instructions: String,
        jsonSchema: [String: Any]? = nil
    ) async throws -> String {
        try await sendWithTrace(
            messages: messages,
            instructions: instructions,
            jsonSchema: jsonSchema
        ).text
    }

    func sendWithTrace(
        messages: [ChatGPTMessage],
        instructions: String,
        jsonSchema: [String: Any]? = nil,
        tracePresentation: ChatGPTTracePresentation? = nil
    ) async throws -> ChatGPTSendResult {
        streamedResponse = ""
        if mockMode {
            let latest = messages.last(where: { $0.role == .user })?.text ?? ""
            let response = latest.isEmpty
                ? String(localized: "Ich kann einen Wochenplan aus deinen Romanesco-Rezepten entwerfen.")
                : String.localizedStringWithFormat(
                    String(localized: "Vorschau: Ich berücksichtige „%@“ und würde vorhandene Mahlzeiten unverändert lassen."),
                    latest
                )
            for word in response.split(separator: " ", omittingEmptySubsequences: false) {
                try Task.checkCancellation()
                if !streamedResponse.isEmpty { streamedResponse.append(" ") }
                streamedResponse.append(contentsOf: word)
                try await Task.sleep(for: .milliseconds(18))
            }
            return ChatGPTSendResult(text: streamedResponse, traceID: nil)
        }

        let token = try await validAccessToken()
        if selectedModel == nil || models.isEmpty { try await refreshModels() }
        guard let selectedModel else { throw ChatGPTIntegrationError.noModelAvailable }

        var request = URLRequest(url: Self.responsesEndpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": selectedModel,
            "instructions": instructions,
            "input": messages.map { ["role": $0.role.rawValue, "content": $0.text] },
            "store": false,
            "stream": true
        ]
        if let jsonSchema {
            body["text"] = [
                "format": [
                    "type": "json_schema",
                    "name": "romanesco_meal_plan",
                    "strict": true,
                    "schema": jsonSchema
                ]
            ]
        }
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = bodyData
        let traceID = beginCommunicationTrace(
            model: selectedModel,
            requestBody: String(decoding: bodyData, as: UTF8.self),
            presentation: tracePresentation
        )
        var responseText = ""

        do {
            let (bytes, response) = try await session.bytes(for: request)
            let http = response as? HTTPURLResponse
            updateCommunicationTrace(traceID) { trace in
                trace.responseStatus = http.map { "HTTP \($0.statusCode)" } ?? "Not an HTTP response"
                trace.responseHeaders = Self.safeResponseHeaders(http)
            }
            guard let http else {
                throw ChatGPTIntegrationError.requestFailed("The response was not HTTP.")
            }
            guard (200..<300).contains(http.statusCode) else {
                var errorBody = Data()
                for try await byte in bytes { errorBody.append(byte) }
                updateCommunicationTrace(traceID) { trace in
                    trace.rawResponseBody = String(decoding: errorBody, as: UTF8.self)
                }
                throw ChatGPTIntegrationError.requestFailed("HTTP \(http.statusCode)")
            }

            var decoder = ChatGPTSSEDecoder()
            var chunk = Data()
            var rawResponse = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                chunk.append(byte)
                rawResponse.append(byte)
                if chunk.count >= 4_096 {
                    updateCommunicationTrace(traceID) { trace in
                        trace.rawResponseBody = String(decoding: rawResponse, as: UTF8.self)
                        trace.extractedOutput = responseText
                    }
                    try consume(decoder.append(chunk), into: &responseText)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty {
                updateCommunicationTrace(traceID) { trace in
                    trace.rawResponseBody = String(decoding: rawResponse, as: UTF8.self)
                    trace.extractedOutput = responseText
                }
                try consume(decoder.append(chunk), into: &responseText)
            }
            try decoder.finish()
            streamedResponse = responseText
            updateCommunicationTrace(traceID) { trace in
                trace.rawResponseBody = String(decoding: rawResponse, as: UTF8.self)
                trace.extractedOutput = responseText
                trace.finishedAt = Date()
                trace.outcome = .succeeded
            }
            return ChatGPTSendResult(text: responseText, traceID: traceID)
        } catch {
            streamedResponse = responseText
            updateCommunicationTrace(traceID) { trace in
                trace.extractedOutput = responseText
                trace.finishedAt = Date()
                trace.errorDescription = "Transport/SSE: \(String(reflecting: error))"
                trace.outcome = .failed
            }
            throw Self.mappedStreamingError(error)
        }
    }

    func recordMealPlanParsing(
        traceID: UUID?,
        parsedOutput: String?,
        humanResponse: String? = nil,
        assignments: [String] = [],
        interpretation: String? = nil,
        error: Error?
    ) {
        guard let traceID else { return }
        updateCommunicationTrace(traceID) { trace in
            trace.parsedOutput = parsedOutput
            trace.humanResponse = humanResponse
            trace.humanAssignments = assignments
            trace.interpretation = interpretation
            if let error {
                trace.errorDescription = "Meal-plan parsing: \(String(reflecting: error))"
                trace.finishedAt = trace.finishedAt ?? Date()
                trace.outcome = .failed
            }
        }
    }

    func clearCommunicationTraces() {
        communicationTraces.removeAll()
    }

    func recordMockMealPlanCommunication(
        prompt: String,
        response: MealPlanIndexedResponse,
        candidateCount: Int,
        presentation: ChatGPTTracePresentation
    ) throws {
        let responseData = try JSONEncoder().encode(response)
        let responseText = String(decoding: responseData, as: UTF8.self)
        let body: [String: Any] = [
            "model": selectedModel ?? "mock-chatgpt-plan",
            "instructions": MealPlanGenerationContract.chatGPTOutputInstructions,
            "input": [["role": "user", "content": prompt]],
            "store": false,
            "stream": true,
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "romanesco_meal_plan",
                    "strict": true,
                    "schema": MealPlanGenerationContract.chatGPTJSONSchema(
                        maximumCandidateCount: candidateCount
                    )
                ]
            ]
        ]
        let requestData = try JSONSerialization.data(withJSONObject: body)
        let traceID = beginCommunicationTrace(
            model: selectedModel ?? "mock-chatgpt-plan",
            requestBody: String(decoding: requestData, as: UTF8.self),
            presentation: presentation
        )
        let deltaData = try JSONSerialization.data(withJSONObject: [
            "type": "response.output_text.delta",
            "delta": responseText
        ])
        let completedData = try JSONSerialization.data(withJSONObject: [
            "type": "response.completed",
            "response": [:]
        ])
        let raw = "data: \(String(decoding: deltaData, as: UTF8.self))\n\n"
            + "data: \(String(decoding: completedData, as: UTF8.self))\n\n"
        updateCommunicationTrace(traceID) { trace in
            trace.responseStatus = "HTTP 200"
            trace.responseHeaders = "Content-Type: text/event-stream"
            trace.rawResponseBody = raw
            trace.extractedOutput = responseText
            trace.parsedOutput = responseText
            trace.humanResponse = response.message
            trace.interpretation = "Accepted \(response.suggestions.count) meal suggestions."
            trace.finishedAt = Date()
            trace.outcome = .succeeded
        }
    }

    func disconnect() async throws {
        cancelAuthorization()
        invalidateRefresh()
        let current = credentials
        if !mockMode { try credentialsStore.delete() }
        credentials = nil
        models = []
        selectedModel = nil
        streamedResponse = ""
        connectionWarning = nil
        defaults.removeObject(forKey: Self.selectedModelKey)
        defaults.removeObject(forKey: Self.pendingClientIDKey)
        status = .disconnected

        if let current, let refreshToken = current.refreshToken {
            var request = URLRequest(url: Self.revocationEndpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.formData([
                "token": refreshToken,
                "token_type_hint": "refresh_token",
                "client_id": current.clientID
            ])
            _ = try? await session.data(for: request)
        }
    }

    private func invalidateRefresh() {
        connectionID = UUID()
        refreshTask?.cancel()
        refreshTask = nil
    }

    var isConnectedForPlanUsage: Bool {
        if case .connected = status { return true }
        return false
    }

    var usesMockPlanResponses: Bool { mockMode }

    // MARK: Authorization

    private struct AuthorizationAttempt: Sendable {
        let url: URL
        let state: String
        let nonce: String
        let verifier: String
        let redirectURI: URL
        let requestedClientID: String
        let isRegistration: Bool
    }

    private func makeAuthorizationAttempt(redirectURI: URL) throws -> AuthorizationAttempt {
        let state = Self.randomBase64URL(byteCount: 32)
        let nonce = Self.randomBase64URL(byteCount: 32)
        let verifier = Self.randomBase64URL(byteCount: 48)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let savedClientID = credentials?.clientID ?? defaults.string(forKey: Self.pendingClientIDKey)
        let clientID = savedClientID ?? "dynamic_agent_client"
        let isRegistration = savedClientID == nil

        var components = URLComponents(url: Self.authorizationEndpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: "openid profile email offline_access resource.invoke \(Self.requiredScope)"),
            URLQueryItem(name: "resource", value: Self.resource),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "ext_agent_host_id", value: hostID())
        ]
        if isRegistration {
            items.append(URLQueryItem(name: "agent_name_hint", value: "Romanesco"))
        } else if let idToken = credentials?.idToken {
            items.append(URLQueryItem(name: "id_token_hint", value: idToken))
        }
        components.queryItems = items
        guard let url = components.url else { throw ChatGPTIntegrationError.callbackInvalid }
        return AuthorizationAttempt(
            url: url,
            state: state,
            nonce: nonce,
            verifier: verifier,
            redirectURI: redirectURI,
            requestedClientID: clientID,
            isRegistration: isRegistration
        )
    }

    private func finishAuthorization(
        _ callback: URL,
        attempt: AuthorizationAttempt,
        attemptID: UUID
    ) async throws {
        guard authorizationAttemptID == attemptID else { throw CancellationError() }
        guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
            throw ChatGPTIntegrationError.callbackInvalid
        }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard query[item.name] == nil else {
                throw ChatGPTIntegrationError.callbackInvalid
            }
            query[item.name] = item.value ?? ""
        }
        guard Self.constantTimeEqual(query["state"] ?? "", attempt.state) else {
            throw ChatGPTIntegrationError.stateMismatch
        }
        if let error = query["error"] {
            if error == "access_denied" { throw ChatGPTIntegrationError.authorizationCancelled }
            throw ChatGPTIntegrationError.authorizationFailed(query["error_description"] ?? error)
        }
        guard let code = query["code"], !code.isEmpty else { throw ChatGPTIntegrationError.callbackInvalid }

        let returnedClientID = query["client_id"]
        let issuedClientID: String
        if attempt.isRegistration {
            guard let returnedClientID, returnedClientID.hasPrefix("oaiapp_") else {
                throw ChatGPTIntegrationError.missingIssuedClientID
            }
            issuedClientID = returnedClientID
            defaults.set(issuedClientID, forKey: Self.pendingClientIDKey)
        } else {
            if let returnedClientID, returnedClientID != attempt.requestedClientID {
                throw ChatGPTIntegrationError.missingIssuedClientID
            }
            issuedClientID = attempt.requestedClientID
        }

        let tokenResponse = try await exchangeCode(
            code,
            clientID: issuedClientID,
            verifier: attempt.verifier,
            redirectURI: attempt.redirectURI
        )
        try Task.checkCancellation()
        guard authorizationAttemptID == attemptID else { throw CancellationError() }
        let identity = try await verifyIDToken(
            tokenResponse.idToken,
            expectedClientID: issuedClientID,
            expectedNonce: attempt.nonce
        )
        try Task.checkCancellation()
        guard authorizationAttemptID == attemptID else { throw CancellationError() }
        guard tokenResponse.scopes.contains(Self.requiredScope) else {
            throw ChatGPTIntegrationError.planUsageNotGranted
        }
        if let existing = credentials, existing.subject != identity.subject {
            throw ChatGPTIntegrationError.invalidToken("account mismatch")
        }

        let value = ChatGPTCredentials(
            email: identity.email,
            name: identity.name,
            subject: identity.subject,
            clientID: issuedClientID,
            hostID: hostID(),
            idToken: tokenResponse.idToken,
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken,
            scopes: tokenResponse.scopes,
            expiresIn: tokenResponse.expiresIn,
            savedAt: Date()
        )
        invalidateRefresh()
        try credentialsStore.save(value)
        credentials = value
        defaults.removeObject(forKey: Self.pendingClientIDKey)
        authorizationAttemptID = nil
        authorizationURL = nil
        loopbackListener?.cancel()
        loopbackListener = nil
        authorizationTask = nil
        status = .connected(account: value.displayName)
        connectionWarning = nil
        await retryModelLoading()
    }

    private func exchangeCode(
        _ code: String,
        clientID: String,
        verifier: String,
        redirectURI: URL
    ) async throws -> ChatGPTTokenResponse {
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formData([
            "grant_type": "authorization_code",
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirectURI.absoluteString,
            "resource": Self.resource
        ])
        let (data, response) = try await session.data(for: request)
        try Self.requireSuccess(response, data: data)
        return try ChatGPTTokenResponse(data: data)
    }

    private func validAccessToken() async throws -> String {
        guard let current = credentials else { throw ChatGPTIntegrationError.notConnected }
        guard current.savedAt.addingTimeInterval(current.expiresIn - 60) <= Date() else {
            return current.accessToken
        }
        let id = connectionID
        if refreshTask == nil {
            refreshTask = Task {
                defer { if connectionID == id { refreshTask = nil } }
                return try await refresh(current, connectionID: id)
            }
        }
        guard let task = refreshTask else { throw CancellationError() }
        let refreshed = try await task.value
        guard id == connectionID else { throw CancellationError() }
        return refreshed.accessToken
    }

    private func refresh(_ current: ChatGPTCredentials, connectionID id: UUID) async throws -> ChatGPTCredentials {
        guard let refreshToken = current.refreshToken else { throw ChatGPTIntegrationError.notConnected }
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formData([
            "grant_type": "refresh_token",
            "client_id": current.clientID,
            "refresh_token": refreshToken,
            "resource": Self.resource
        ])
        let (data, response) = try await session.data(for: request)
        guard connectionID == id else { throw CancellationError() }
        try Self.requireSuccess(response, data: data)
        let token = try ChatGPTTokenResponse(data: data)
        let refreshedScopes = token.scopes.isEmpty ? current.scopes : token.scopes
        guard refreshedScopes.contains(Self.requiredScope) else { throw ChatGPTIntegrationError.planUsageNotGranted }
        let value = ChatGPTCredentials(
            email: current.email,
            name: current.name,
            subject: current.subject,
            clientID: current.clientID,
            hostID: current.hostID,
            idToken: token.idToken.isEmpty ? current.idToken : token.idToken,
            accessToken: token.accessToken,
            refreshToken: token.refreshToken ?? current.refreshToken,
            scopes: refreshedScopes,
            expiresIn: token.expiresIn,
            savedAt: Date()
        )
        try credentialsStore.save(value)
        credentials = value
        status = .connected(account: value.displayName)
        return value
    }

    private func finishCancelledAuthorization(attemptID: UUID) {
        guard authorizationAttemptID == attemptID else { return }
        authorizationAttemptID = nil
        authorizationURL = nil
        loopbackListener?.cancel()
        loopbackListener = nil
        authorizationTask = nil
        if status == .connecting { status = .disconnected }
    }

    private func finishFailedAuthorization(_ error: Error, attemptID: UUID) {
        guard authorizationAttemptID == attemptID else { return }
        authorizationAttemptID = nil
        authorizationURL = nil
        loopbackListener?.cancel()
        loopbackListener = nil
        authorizationTask = nil
        status = .failed(error.localizedDescription)
    }

    private static func modelLoadingWarning(for error: Error) -> String {
        String.localizedStringWithFormat(
            String(localized: "Das ChatGPT-Konto ist verbunden, aber die verfügbaren Modelle konnten nicht geladen werden: %@"),
            error.localizedDescription
        )
    }

    // MARK: ID-token verification

    private struct VerifiedIdentity {
        let subject: String
        let email: String?
        let name: String?
    }

    private func verifyIDToken(
        _ token: String,
        expectedClientID: String,
        expectedNonce: String
    ) async throws -> VerifiedIdentity {
        let pieces = token.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              let headerData = Data(base64URLEncoded: String(pieces[0])),
              let payloadData = Data(base64URLEncoded: String(pieces[1])),
              let signature = Data(base64URLEncoded: String(pieces[2])),
              let header = try JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let payload = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              header["alg"] as? String == "RS256",
              let keyID = header["kid"] as? String else {
            throw ChatGPTIntegrationError.invalidToken("malformed JWT")
        }

        let (jwksData, jwksResponse) = try await session.data(from: Self.jwksEndpoint)
        try Self.requireSuccess(jwksResponse, data: jwksData)
        guard let jwks = try JSONSerialization.jsonObject(with: jwksData) as? [String: Any],
              let keys = jwks["keys"] as? [[String: Any]],
              let jwk = keys.first(where: { $0["kid"] as? String == keyID }),
              jwk["kty"] as? String == "RSA",
              let modulusText = jwk["n"] as? String,
              let exponentText = jwk["e"] as? String,
              let modulus = Data(base64URLEncoded: modulusText),
              let exponent = Data(base64URLEncoded: exponentText) else {
            throw ChatGPTIntegrationError.invalidToken("unknown signing key")
        }
        let publicKey = try Self.rsaPublicKey(modulus: modulus, exponent: exponent)
        let signedData = Data("\(pieces[0]).\(pieces[1])".utf8)
        var verificationError: Unmanaged<CFError>?
        guard SecKeyVerifySignature(
            publicKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            signedData as CFData,
            signature as CFData,
            &verificationError
        ) else {
            throw ChatGPTIntegrationError.invalidToken("signature")
        }

        guard payload["iss"] as? String == "https://auth.openai.com" else {
            throw ChatGPTIntegrationError.invalidToken("issuer")
        }
        let audiences: [String]
        if let value = payload["aud"] as? String { audiences = [value] }
        else { audiences = payload["aud"] as? [String] ?? [] }
        guard audiences.contains(expectedClientID) else {
            throw ChatGPTIntegrationError.invalidToken("audience")
        }
        guard payload["nonce"] as? String == expectedNonce else {
            throw ChatGPTIntegrationError.invalidToken("nonce")
        }
        guard let expiration = (payload["exp"] as? NSNumber)?.doubleValue,
              expiration + 5 >= Date().timeIntervalSince1970 else {
            throw ChatGPTIntegrationError.invalidToken("expiration")
        }
        guard let subject = payload["sub"] as? String, !subject.isEmpty else {
            throw ChatGPTIntegrationError.invalidToken("subject")
        }
        return VerifiedIdentity(subject: subject, email: payload["email"] as? String, name: payload["name"] as? String)
    }

    private static func rsaPublicKey(modulus: Data, exponent: Data) throws -> SecKey {
        let keyData = DER.sequence(DER.integer(modulus) + DER.integer(exponent))
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: modulus.count * 8
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else {
            throw ChatGPTIntegrationError.invalidToken("public key")
        }
        return key
    }

    // MARK: Streaming

    private func consume(_ updates: [ChatGPTStreamUpdate], into output: inout String) throws {
        for update in updates {
            switch update {
            case .textDelta(let delta):
                output.append(delta)
                streamedResponse = output
            case .completed:
                break
            case .failed(let message):
                throw ChatGPTIntegrationError.requestFailed(message)
            }
        }
    }

    private func beginCommunicationTrace(
        model: String,
        requestBody: String,
        presentation: ChatGPTTracePresentation? = nil
    ) -> UUID {
        var trace = ChatGPTCommunicationTrace(
            id: UUID(),
            startedAt: Date(),
            endpoint: Self.responsesEndpoint.absoluteString,
            method: "POST",
            model: model,
            requestHeaders: "Authorization: Bearer ••• REDACTED •••\nContent-Type: application/json",
            requestBody: requestBody
        )
        trace.humanRequest = presentation?.userRequest
        trace.humanContextSummary = presentation?.contextSummary
        communicationTraces.insert(trace, at: 0)
        if communicationTraces.count > 20 {
            communicationTraces.removeLast(communicationTraces.count - 20)
        }
        return trace.id
    }

    private func updateCommunicationTrace(
        _ id: UUID,
        update: (inout ChatGPTCommunicationTrace) -> Void
    ) {
        guard let index = communicationTraces.firstIndex(where: { $0.id == id }) else { return }
        update(&communicationTraces[index])
    }

    private static func safeResponseHeaders(_ response: HTTPURLResponse?) -> String? {
        guard let response else { return nil }
        let allowed = ["Content-Type", "OpenAI-Request-ID", "X-Request-ID", "OpenAI-Processing-Ms"]
        let values = allowed.compactMap { name -> String? in
            response.value(forHTTPHeaderField: name).map { "\(name): \($0)" }
        }
        return values.isEmpty ? nil : values.joined(separator: "\n")
    }

    private static func mappedStreamingError(_ error: Error) -> Error {
        guard let error = error as? MealPlanningAIError else { return error }
        switch error {
        case .streamFailed(let message):
            return ChatGPTIntegrationError.requestFailed(message)
        case .streamEndedBeforeCompletion:
            return ChatGPTIntegrationError.incompleteResponse
        case .invalidResponse(let message):
            return ChatGPTIntegrationError.requestFailed(message)
        default:
            return ChatGPTIntegrationError.requestFailed(String(describing: error))
        }
    }

    // MARK: Utilities

    private func hostID() -> String {
        if let value = credentials?.hostID ?? defaults.string(forKey: Self.hostIDKey) { return value }
        let value = "urn:uuid:\(UUID().uuidString.lowercased())"
        defaults.set(value, forKey: Self.hostIDKey)
        return value
    }

    private static func randomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Secure random generation failed")
        return Data(bytes).base64URLEncodedString()
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8), right = Array(rhs.utf8)
        guard left.count == right.count else { return false }
        return zip(left, right).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func formData(_ values: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = values.sorted(by: { $0.key < $1.key }).map(URLQueryItem.init)
        return Data((components.percentEncodedQuery ?? "").utf8)
    }

    private static func requireSuccess(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let requestID = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "openai-request-id")
            throw ChatGPTIntegrationError.requestFailed("HTTP \(status)\(requestID.map { " (\($0))" } ?? "")")
        }
    }
}

actor ChatGPTMealPlanGenerator: MealPlanGenerating {
    private let connection: ChatGPTConnectionController

    init(connection: ChatGPTConnectionController) {
        self.connection = connection
    }

    func availability() async -> AppleIntelligenceAvailabilityStatus {
        guard await connection.isConnectedForPlanUsage else {
            return .unavailable(String(localized: "ChatGPT ist nicht verbunden."))
        }
        do {
            if await connection.models.isEmpty {
                try await connection.refreshModels()
            }
            return .available
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    func generate(_ request: MealPlanGenerationRequest) async throws -> MealPlanGenerationResult {
        let status = await availability()
        guard status == .available else {
            throw MealPlanGenerationError.unavailable(status)
        }
        let prompt = MealPlanGenerationContract.prompt(for: request, includeConversation: true)
        let presentation = tracePresentation(for: request)

        if await connection.usesMockPlanResponses {
            let suggestions = request.openDinnerDates.indices.compactMap { index -> MealPlanIndexedSuggestion? in
                guard request.candidateRecipes.indices.contains(index) else { return nil }
                return MealPlanIndexedSuggestion(
                    openDateIndex: index,
                    candidateIndex: index,
                    rationale: String(localized: "Für diese Woche ausgewählt")
                )
            }
            let indexedResponse = MealPlanIndexedResponse(
                updatesDraft: true,
                message: String(localized: "Hier ist ein Entwurf aus deinen Romanesco-Rezepten."),
                suggestions: suggestions
            )
            try await connection.recordMockMealPlanCommunication(
                prompt: prompt,
                response: indexedResponse,
                candidateCount: request.candidateRecipes.count,
                presentation: presentation
            )
            return try MealPlanGenerationContract.result(
                updatesDraft: indexedResponse.updatesDraft,
                message: indexedResponse.message,
                suggestions: indexedResponse.suggestions,
                request: request
            )
        }

        let response = try await connection.sendWithTrace(
            messages: [ChatGPTMessage(role: .user, text: prompt)],
            instructions: MealPlanGenerationContract.chatGPTOutputInstructions,
            jsonSchema: MealPlanGenerationContract.chatGPTJSONSchema(
                maximumCandidateCount: request.candidateRecipes.count
            ),
            tracePresentation: presentation
        )
        do {
            let decoded = try MealPlanIndexedResponseParser.parse(
                Data(response.text.utf8),
                maximumCandidateCount: request.candidateRecipes.count
            )
            let result = try MealPlanGenerationContract.result(
                updatesDraft: decoded.updatesDraft,
                message: decoded.message,
                suggestions: decoded.suggestions,
                request: request
            )
            let encoded = try JSONEncoder().encode(decoded)
            let assignments = decoded.suggestions.compactMap { suggestion -> String? in
                guard request.openDinnerDates.indices.contains(suggestion.openDateIndex),
                      request.candidateRecipes.indices.contains(suggestion.candidateIndex) else { return nil }
                let date = request.openDinnerDates[suggestion.openDateIndex]
                let recipe = request.candidateRecipes[suggestion.candidateIndex]
                return "\(date.description): \(recipe.name) — \(suggestion.rationale)"
            }
            await connection.recordMealPlanParsing(
                traceID: response.traceID,
                parsedOutput: String(decoding: encoded, as: UTF8.self),
                humanResponse: decoded.message,
                assignments: assignments,
                interpretation: String.localizedStringWithFormat(
                    String(localized: "%lld Mahlzeitenvorschläge geprüft und übernommen."),
                    assignments.count
                ),
                error: nil
            )
            return result
        } catch {
            await connection.recordMealPlanParsing(
                traceID: response.traceID,
                parsedOutput: nil,
                error: error
            )
            throw MealPlanGenerationError.generationFailed("ChatGPT returned invalid meal-plan JSON.")
        }
    }

    func reset() async {}

    private func tracePresentation(for request: MealPlanGenerationRequest) -> ChatGPTTracePresentation {
        let protectedCount = request.protectedMeals.filter { !$0.isDeleted }.count
        let lines = [
            String.localizedStringWithFormat(
                String(localized: "Woche: %@ bis %@"),
                request.weekStart.description,
                MealPlanGenerationContract.adding(days: 6, to: request.weekStart).description
            ),
            String.localizedStringWithFormat(String(localized: "Offene Tage: %lld"), request.openDinnerDates.count),
            String.localizedStringWithFormat(String(localized: "Geschützte Mahlzeiten: %lld"), protectedCount),
            String.localizedStringWithFormat(String(localized: "Übergebene geeignete Rezepte: %lld"), request.candidateRecipes.count),
            String.localizedStringWithFormat(
                String(localized: "Berücksichtigte vorherige Nachrichten: %lld"),
                request.conversationHistory.count
            ),
            request.standingInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(localized: "Planungsregeln: keine")
                : String(localized: "Planungsregeln: berücksichtigt")
        ]
        return ChatGPTTracePresentation(
            userRequest: request.userRequest,
            contextSummary: lines.joined(separator: "\n")
        )
    }
}

// MARK: - OAuth data and Keychain

struct ChatGPTCredentials: Codable, Sendable {
    let email: String?
    let name: String?
    let subject: String
    let clientID: String
    let hostID: String
    let idToken: String
    let accessToken: String
    let refreshToken: String?
    let scopes: Set<String>
    let expiresIn: TimeInterval
    let savedAt: Date

    var displayName: String { name?.isEmpty == false ? name! : email ?? String(localized: "Verbundenes ChatGPT-Konto") }
}

private struct ChatGPTTokenResponse {
    let accessToken: String
    let refreshToken: String?
    let idToken: String
    let scopes: Set<String>
    let expiresIn: TimeInterval

    init(data: Data) throws {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = object["access_token"] as? String,
              !accessToken.isEmpty else {
            throw ChatGPTIntegrationError.invalidToken("token response")
        }
        self.accessToken = accessToken
        refreshToken = object["refresh_token"] as? String
        idToken = object["id_token"] as? String ?? ""
        scopes = Set((object["scope"] as? String ?? "").split(separator: " ").map(String.init))
        expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3_600
    }
}

@MainActor
protocol ChatGPTCredentialStoring {
    func load() throws -> ChatGPTCredentials?
    func save(_ credentials: ChatGPTCredentials) throws
    func delete() throws
}

struct ChatGPTCredentialStore: ChatGPTCredentialStoring {
    private let service = "de.akoller.romanesco.chatgpt"
    private let account = "credentials.v1"

    func load() throws -> ChatGPTCredentials? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw ChatGPTIntegrationError.requestFailed("Keychain \(status)")
        }
        return try JSONDecoder().decode(ChatGPTCredentials.self, from: data)
    }

    func save(_ credentials: ChatGPTCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecItemNotFound {
            var add = query
            add[kSecValueData] = data
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else { throw ChatGPTIntegrationError.requestFailed("Keychain \(status)") }
        } else if update != errSecSuccess {
            throw ChatGPTIntegrationError.requestFailed("Keychain \(update)")
        }
    }

    func delete() throws {
        let status = SecItemDelete([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ChatGPTIntegrationError.requestFailed("Keychain \(status)")
        }
    }
}

// MARK: - Loopback callback listener

private final class ChatGPTLoopbackListener: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Romanesco.ChatGPTLoopback")
    private let lock = NSLock()
    private var listener: DispatchSourceRead?
    private var callbackContinuation: CheckedContinuation<URL, Error>?
    private var pendingCallback: Result<URL, Error>?
    private var cancelled = false

    func start() async throws -> URL {
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Self.socketError() }
        var sourceOwnsDescriptor = false
        do {
            var reuse: Int32 = 1
            guard setsockopt(
                descriptor,
                SOL_SOCKET,
                SO_REUSEADDR,
                &reuse,
                socklen_t(MemoryLayout<Int32>.size)
            ) == 0 else { throw Self.socketError() }

            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bindResult = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindResult == 0, Darwin.listen(descriptor, 1) == 0 else {
                throw Self.socketError()
            }

            var boundAddress = sockaddr_in()
            var boundLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameResult = withUnsafeMutablePointer(to: &boundAddress) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(descriptor, $0, &boundLength)
                }
            }
            guard nameResult == 0 else { throw Self.socketError() }
            let port = UInt16(bigEndian: boundAddress.sin_port)
            guard port != 0,
                  let redirect = URL(string: "http://127.0.0.1:\(port)/auth/callback") else {
                throw ChatGPTIntegrationError.callbackInvalid
            }

            let listener = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            listener.setEventHandler { [weak self] in self?.receive(on: descriptor) }
            listener.setCancelHandler { Darwin.close(descriptor) }
            lock.withLock { self.listener = listener }
            sourceOwnsDescriptor = true
            listener.resume()
            return redirect
        } catch {
            if !sourceOwnsDescriptor { Darwin.close(descriptor) }
            throw error
        }
    }

    func callback() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if let pendingCallback {
                    self.pendingCallback = nil
                    continuation.resume(with: pendingCallback)
                } else if cancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    callbackContinuation = continuation
                }
            }
        }
    }

    func cancel() {
        let values: (DispatchSourceRead?, CheckedContinuation<URL, Error>?) = lock.withLock {
            cancelled = true
            let source = listener
            listener = nil
            let value = callbackContinuation
            callbackContinuation = nil
            return (source, value)
        }
        values.0?.cancel()
        values.1?.resume(throwing: CancellationError())
    }

    private func receive(on descriptor: Int32) {
        var peer = sockaddr_in()
        var peerLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let client = withUnsafeMutablePointer(to: &peer) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.accept(descriptor, $0, &peerLength)
            }
        }
        guard client >= 0 else { return }
        defer { Darwin.close(client) }
        guard peer.sin_family == sa_family_t(AF_INET),
              peer.sin_addr.s_addr == inet_addr("127.0.0.1") else { return }

        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = setsockopt(
            client,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )
        var requestData = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while requestData.count <= 16_384 {
            let count = Darwin.recv(client, &buffer, buffer.count, 0)
            if count > 0 {
                requestData.append(contentsOf: buffer.prefix(count))
                if requestData.range(of: Data("\r\n\r\n".utf8)) != nil { break }
            } else {
                break
            }
        }
        let result = Self.parse(requestData)
        Self.respond(to: client, success: result.isSuccess)
        resolve(result)
    }

    private func resolve(_ result: Result<URL, Error>) {
        let values: (DispatchSourceRead?, CheckedContinuation<URL, Error>?) = lock.withLock {
            guard !cancelled else { return (nil, nil) }
            let source = listener
            listener = nil
            if let value = callbackContinuation {
                callbackContinuation = nil
                return (source, value)
            }
            pendingCallback = result
            return (source, nil)
        }
        values.0?.cancel()
        values.1?.resume(with: result)
    }

    private static func parse(_ data: Data) -> Result<URL, Error> {
        guard let request = String(data: data, encoding: .utf8),
              let firstLine = request.split(separator: "\r\n", maxSplits: 1).first,
              firstLine.hasPrefix("GET "),
              let target = firstLine.split(separator: " ").dropFirst().first,
              let url = URL(string: "http://127.0.0.1\(target)"),
              url.path == "/auth/callback" else {
            return .failure(ChatGPTIntegrationError.callbackInvalid)
        }
        return .success(url)
    }

    private static func respond(to descriptor: Int32, success: Bool) {
        let body = success
            ? "<!doctype html><meta name=viewport content='width=device-width'><p>Du kannst zu Romanesco zurückkehren.</p>"
            : "<!doctype html><meta name=viewport content='width=device-width'><p>Die Anmeldung konnte nicht abgeschlossen werden.</p>"
        let response = "HTTP/1.1 \(success ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        response.withCString { pointer in
            _ = Darwin.send(descriptor, pointer, strlen(pointer), 0)
        }
    }

    private static func socketError() -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}

private extension Result where Success == URL, Failure == Error {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

// MARK: - Small encoding helpers

private enum DER {
    static func integer(_ bytes: Data) -> Data {
        var value = Data(bytes.drop(while: { $0 == 0 }))
        if value.isEmpty { value = Data([0]) }
        if let first = value.first, first & 0x80 != 0 { value.insert(0, at: 0) }
        return Data([0x02]) + length(value.count) + value
    }

    static func sequence(_ contents: Data) -> Data {
        Data([0x30]) + length(contents.count) + contents
    }

    private static func length(_ count: Int) -> Data {
        if count < 128 { return Data([UInt8(count)]) }
        var value = count
        var bytes: [UInt8] = []
        while value > 0 {
            bytes.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}

private extension Data {
    init?(base64URLEncoded string: String) {
        var value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value.append(String(repeating: "=", count: (4 - value.count % 4) % 4))
        self.init(base64Encoded: value)
    }

    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
