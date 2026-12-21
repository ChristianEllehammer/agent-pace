import AppKit
import CryptoKit
import Network
import SwiftUI

// MARK: - OpenRouter OAuth (PKCE + Loopback Callback)

enum ProviderConnectionError: LocalizedError {
    case cancelled
    case timedOut
    case denied
    case browserFailed
    case exchangeFailed(String)
    case invalidKey
    case keychainWriteFailed
    case credentialFreeMode

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Sign-in was cancelled."
        case .timedOut:
            return "Sign-in timed out. Try connecting again."
        case .denied:
            return "OpenRouter access was not granted."
        case .browserFailed:
            return "Couldn’t open your browser for OpenRouter sign-in."
        case .exchangeFailed(let message):
            return message
        case .invalidKey:
            return "That API key wasn’t accepted by OpenRouter."
        case .keychainWriteFailed:
            return "Couldn’t save the key in your Keychain."
        case .credentialFreeMode:
            return "Credential-free mode is on. Turn it off in Security to connect."
        }
    }
}

@MainActor
enum OpenRouterAuth {
    private static let authEndpoint = "https://openrouter.ai/auth"
    private static let exchangeEndpoint = "https://openrouter.ai/api/v1/auth/keys"
    private static let keyEndpoint = "https://openrouter.ai/api/v1/key"

    /// Runs OpenRouter's PKCE flow in the user's browser. The callback returns to a
    /// temporary loopback listener; the code is exchanged for an API key and validated.
    static func connect() async throws -> String {
        guard !AppVariant.isDev else { throw ProviderConnectionError.exchangeFailed("Demo builds can’t connect accounts.") }
        let verifier = randomURLSafe(32)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = randomURLSafe(16)

        let listener = OpenRouterCallbackListener(expectedState: state)
        let port = try await listener.start()
        defer { listener.stop() }

        var components = URLComponents(string: authEndpoint)
        components?.queryItems = [
            URLQueryItem(name: "callback_url", value: "http://localhost:\(port)/callback"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "key_label", value: "AgentPace"),
        ]
        guard let authURL = components?.url, NSWorkspace.shared.open(authURL) else {
            throw ProviderConnectionError.browserFailed
        }

        let code = try await listener.waitForCode(timeout: 600)
        guard code.utf8.count <= 4_096 else {
            throw ProviderConnectionError.exchangeFailed("OpenRouter returned an invalid authorization code.")
        }

        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: [
                "code": code,
                "code_verifier": verifier,
                "code_challenge_method": "S256",
            ])
        } catch {
            throw ProviderConnectionError.exchangeFailed("Couldn’t prepare the OpenRouter sign-in request.")
        }

        guard let exchangeURL = URL(string: exchangeEndpoint) else {
            throw ProviderConnectionError.exchangeFailed("OpenRouter sign-in is unavailable.")
        }
        let response: SecureHTTP.Response
        do {
            response = try await SecureHTTP.request(
                url: exchangeURL,
                method: "POST",
                headers: [
                    "Content-Type": "application/json",
                    "User-Agent": "AgentPace/1.0",
                ],
                body: body,
                timeout: 15,
                maxBytes: 16_384
            )
        } catch {
            throw ProviderConnectionError.exchangeFailed("Could not reach OpenRouter to finish sign-in.")
        }

        guard response.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ExchangeResponse.self, from: response.data),
              let key = decoded.key?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            throw ProviderConnectionError.exchangeFailed("OpenRouter didn’t return an API key. Try connecting again.")
        }
        // Confirm the minted key can actually read usage before storing it.
        _ = try await validateKey(key)
        return key
    }

    /// Validates an OpenRouter API key and returns its label for confirmation.
    @discardableResult
    static func validateKey(_ rawKey: String) async throws -> String {
        guard !AppVariant.isDev else { throw ProviderConnectionError.exchangeFailed("Demo builds can’t connect accounts.") }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 512 else { throw ProviderConnectionError.invalidKey }
        guard let url = URL(string: keyEndpoint) else { throw ProviderConnectionError.invalidKey }
        let response: SecureHTTP.Response
        do {
            response = try await SecureHTTP.get(
                url: url,
                headers: ["User-Agent": "AgentPace/1.0"],
                bearerToken: key,
                timeout: 10,
                maxBytes: 131_072
            )
        } catch {
            throw ProviderConnectionError.exchangeFailed("Could not reach OpenRouter. Check your connection and try again.")
        }
        switch response.statusCode {
        case 200:
            let label = (try? JSONDecoder().decode(KeyLabelResponse.self, from: response.data))?.data?.label
            return label?.isEmpty == false ? label! : "OpenRouter key"
        case 401, 403:
            throw ProviderConnectionError.invalidKey
        default:
            throw ProviderConnectionError.exchangeFailed("OpenRouter returned HTTP \(response.statusCode). Try again shortly.")
        }
    }

    private struct ExchangeResponse: Decodable {
        let key: String?
    }

    private struct KeyLabelResponse: Decodable {
        let data: KeyData?
        struct KeyData: Decodable {
            let label: String?
        }
    }

    private static func randomURLSafe(_ count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Minimal loopback HTTP listener for the OAuth redirect. Binds only to 127.0.0.1,
/// validates `state`, and shuts down after a single successful callback.
private final class OpenRouterCallbackListener: @unchecked Sendable {
    private let expectedState: String
    private let queue = DispatchQueue(label: "com.christian.agentpace.openrouter-oauth", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var readyContinuation: CheckedContinuation<UInt16, Error>?
    private var codeContinuation: CheckedContinuation<String, Error>?
    private var pendingResult: Result<String, Error>?
    private var finished = false

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            throw ProviderConnectionError.browserFailed
        }

        setListener(newListener)

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            readyContinuation = continuation
            lock.unlock()

            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = newListener?.port?.rawValue {
                        self.resumeReady(.success(port))
                    } else {
                        let error = ProviderConnectionError.browserFailed
                        self.resumeReady(.failure(error))
                        self.complete(.failure(error))
                    }
                case .failed(let error):
                    self.resumeReady(.failure(error))
                    self.complete(.failure(error))
                case .waiting(let error):
                    self.resumeReady(.failure(error))
                    self.complete(.failure(error))
                case .cancelled:
                    self.resumeReady(.failure(ProviderConnectionError.cancelled))
                    self.complete(.failure(ProviderConnectionError.cancelled))
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            newListener.start(queue: queue)
        }
    }

    func waitForCode(timeout: TimeInterval) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let pending = pendingResult {
                    pendingResult = nil
                    lock.unlock()
                    continuation.resume(with: pending)
                    return
                }
                if finished {
                    lock.unlock()
                    continuation.resume(throwing: ProviderConnectionError.cancelled)
                    return
                }
                codeContinuation = continuation
                lock.unlock()

                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.complete(.failure(ProviderConnectionError.timedOut))
                }
            }
        } onCancel: {
            self.complete(.failure(ProviderConnectionError.cancelled))
        }
    }

    func stop() {
        resumeReady(.failure(ProviderConnectionError.cancelled))
        complete(.failure(ProviderConnectionError.cancelled))
    }

    private func setListener(_ newListener: NWListener) {
        lock.lock()
        listener = newListener
        lock.unlock()
    }

    private func resumeReady(_ result: Result<UInt16, Error>) {
        lock.lock()
        let continuation = readyContinuation
        readyContinuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    /// Finishes the OAuth wait exactly once, resuming a waiter if one exists.
    private func complete(_ result: Result<String, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = codeContinuation
        codeContinuation = nil
        let activeListener = listener
        listener = nil
        if continuation == nil && pendingResult == nil {
            pendingResult = result
        }
        lock.unlock()

        activeListener?.cancel()
        continuation?.resume(with: result)
    }

    private func accept(_ connection: NWConnection) {
        queue.asyncAfter(deadline: .now() + 5) {
            connection.cancel()
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var combined = buffer
            if let data { combined.append(data) }
            guard combined.count <= 16_384 else {
                self.respond(connection, status: "431 Request Header Fields Too Large", body: "Request too large.")
                return
            }
            let terminator = Data("\r\n\r\n".utf8)
            if let range = combined.range(of: terminator) {
                self.process(connection, head: combined.subdata(in: 0..<range.lowerBound))
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: combined)
            }
        }
    }

    private func process(_ connection: NWConnection, head: Data) {
        guard let text = String(data: head, encoding: .utf8),
              let requestLine = text.components(separatedBy: "\r\n").first else {
            respond(connection, status: "400 Bad Request", body: "Bad request.")
            return
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "GET" else {
            respond(connection, status: "405 Method Not Allowed", body: "Method not allowed.")
            return
        }
        guard let components = URLComponents(string: "http://localhost\(parts[1])"),
              components.path == "/callback" else {
            respond(connection, status: "404 Not Found", body: "Not found.")
            return
        }

        let items = components.queryItems ?? []
        let state = items.first(where: { $0.name == "state" })?.value
        if let error = items.first(where: { $0.name == "error" })?.value {
            if let state, state != expectedState {
                respond(connection, status: "400 Bad Request", body: "Invalid sign-in state.")
                return
            }
            let label = error == "access_denied" ? "Access was not granted." : "Sign-in did not complete."
            respond(connection, status: "200 OK", body: htmlPage(title: "Sign-in cancelled", message: label))
            complete(.failure(ProviderConnectionError.denied))
            return
        }
        guard state == expectedState else {
            respond(connection, status: "400 Bad Request", body: "Invalid sign-in state.")
            return
        }
        guard let code = items.first(where: { $0.name == "code" })?.value,
              !code.isEmpty, code.utf8.count <= 4_096 else {
            respond(connection, status: "400 Bad Request", body: "Missing authorization code.")
            return
        }

        respond(connection, status: "200 OK", body: htmlPage(
            title: "You’re connected",
            message: "AgentPace is finishing sign-in. You can close this tab and return to the app."
        ))
        complete(.success(code))
    }

    private func respond(_ connection: NWConnection, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var response = Data(head.utf8)
        response.append(bodyData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func htmlPage(title: String, message: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(title) · AgentPace</title>
          <style>
            body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #f4f4f5; color: #1d1d1f; font: 15px/1.5 -apple-system, BlinkMacSystemFont, sans-serif; }
            main { max-width: 380px; padding: 28px; border: 1px solid #dcdcde; border-radius: 12px; background: #fff; text-align: center; }
            h1 { margin: 0 0 8px; font-size: 19px; }
            p { margin: 0; color: #515154; }
          </style>
        </head>
        <body><main><h1>\(title)</h1><p>\(message)</p></main></body>
        </html>
        """
    }
}

// MARK: - Provider Connection Sheet

struct ProviderConnectionSheet: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    let account: ProviderAccount
    @Environment(\.dismiss) private var dismiss

    @State private var showAPIKeyField = false
    @State private var apiKey = ""
    @State private var manualSessionLeft: Double
    @State private var manualWeeklyLeft: Double
    @State private var manualSessionReset: Date
    @State private var manualWeeklyReset: Date
    @State private var hasSavedUsage: Bool
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var authTask: Task<Void, Never>?

    init(model: StudioViewModel, provider: TrackedProvider, account: ProviderAccount) {
        self.model = model
        self.provider = provider
        self.account = account
        let now = Date()
        let existing = InAppUsageStore.entry(for: account.id)
        let current = model.studioSnapshot.quota(forAccountID: account.id)
        let earliest = now.addingTimeInterval(60)
        let defaultSessionReset = now.addingTimeInterval(4 * 3600 + 30 * 60)
        let defaultWeeklyReset = now.addingTimeInterval(4 * 86400 + 6 * 3600)
        let sessionReset = existing?.sessionResetsAt ?? current?.session.resetsAt
        let weeklyReset = existing?.weeklyResetsAt ?? current?.weekly.resetsAt
        _hasSavedUsage = State(initialValue: existing != nil)
        _manualSessionLeft = State(initialValue: existing?.sessionLeft ?? current?.session.leftPercent ?? 100)
        _manualWeeklyLeft = State(initialValue: existing?.weeklyLeft ?? current?.weekly.leftPercent ?? 100)
        _manualSessionReset = State(initialValue: (sessionReset ?? defaultSessionReset) > earliest ? (sessionReset ?? defaultSessionReset) : defaultSessionReset)
        _manualWeeklyReset = State(initialValue: (weeklyReset ?? defaultWeeklyReset) > earliest ? (weeklyReset ?? defaultWeeklyReset) : defaultWeeklyReset)
    }

    private var isConnected: Bool {
        ProviderCredentialStore.hasToken(for: account)
    }

    private var keychainAllowed: Bool {
        model.fetchPreferences.credentialUseAllowed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            StudioRule()
            switch provider.connectionStyle {
            case .openRouterSignIn:
                openRouterContent
            case .inAppUsage:
                inAppUsageContent
            case .firstPartyCLI:
                EmptyView()
            }
            if let errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioTheme.hot)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(StudioTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(StudioTheme.hot.opacity(0.10)))
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { authTask?.cancel() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            StudioIconTile(
                systemImage: provider == .openrouter ? "link" : "slider.horizontal.3",
                gradient: [StudioTheme.accentBlue, StudioTheme.accentIndigo],
                size: 36,
                radius: 10
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(provider == .openrouter ? "Connect \(provider.displayName)" : "Set usage for \(provider.displayName)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(account.isDefault ? account.displayName : account.accountDisplayTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.muted)
            }
            Spacer(minLength: 8)
            Button {
                authTask?.cancel()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityLabel("Close")
        }
    }

    // MARK: OpenRouter

    @ViewBuilder
    private var openRouterContent: some View {
        if AppVariant.isDev {
            VStack(alignment: .leading, spacing: 6) {
                Text("Off in demo builds")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text("This build shows demo data only. Connect OpenRouter in the installed AgentPace.")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if !keychainAllowed {
            VStack(alignment: .leading, spacing: 10) {
                Text("Credential-free mode is on")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text("Turn it off in Security to sign in to OpenRouter. AgentPace stores the connection key in your Keychain.")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Security") {
                    model.openSettings(.security)
                    dismiss()
                }
                .buttonStyle(StudioButton())
            }
        } else {
            Text("Sign in to OpenRouter in your browser. AgentPace stores the API key in your Keychain and refreshes usage automatically.")
                .font(.system(size: 12.5))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if isConnected {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(StudioTheme.good)
                    Text("Connected · key stored in Keychain")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudioTheme.ink)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(StudioTheme.good.opacity(0.10)))
            }

            HStack(spacing: 10) {
                Button {
                    startBrowserSignIn()
                } label: {
                    HStack(spacing: 7) {
                        if isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "safari")
                        }
                        Text(isWorking ? "Waiting for browser…" : (isConnected ? "Reconnect with OpenRouter" : "Continue with OpenRouter"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isWorking)

                if isWorking {
                    Button("Cancel") {
                        authTask?.cancel()
                        authTask = nil
                        isWorking = false
                    }
                    .buttonStyle(StudioButton())
                }
            }

            if isWorking {
                Text("Finish signing in in the browser tab that just opened. This window updates automatically.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            StudioRule()

            DisclosureGroup(isExpanded: $showAPIKeyField) {
                VStack(alignment: .leading, spacing: 9) {
                    SecureField("OpenRouter API key", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .disabled(isWorking)
                        .onSubmit {
                            Task { await connectWithKey() }
                        }
                    HStack {
                        Button {
                            Task { await connectWithKey() }
                        } label: {
                            Text("Save key")
                        }
                        .buttonStyle(StudioButton())
                        .disabled(isWorking || apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                        if isConnected {
                            Button("Disconnect", role: .destructive) {
                                Task { await disconnect() }
                            }
                            .buttonStyle(.link)
                            .disabled(isWorking)
                        }
                    }
                }
                .padding(.top, 9)
            } label: {
                Text("Use an API key instead")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.sub)
            }

            if isConnected && !showAPIKeyField {
                Button("Disconnect OpenRouter", role: .destructive) {
                    Task { await disconnect() }
                }
                .buttonStyle(.link)
                .disabled(isWorking)
            }

            Text("The key is kept only in your Mac’s Keychain. It is never written to snapshots or preference files.")
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func startBrowserSignIn() {
        errorMessage = nil
        apiKey = ""
        isWorking = true
        authTask = Task { @MainActor in
            do {
                guard model.fetchPreferences.credentialUseAllowed else {
                    throw ProviderConnectionError.credentialFreeMode
                }
                let token = try await OpenRouterAuth.connect()
                try Task.checkCancellation()
                guard ProviderCredentialStore.saveToken(token, for: account) else {
                    throw ProviderConnectionError.keychainWriteFailed
                }
                enableProviderIfNeeded()
                await model.refreshNow(forceReload: true)
                model.showToast("Connected \(provider.displayName)")
                isWorking = false
                dismiss()
            } catch is CancellationError {
                isWorking = false
            } catch ProviderConnectionError.cancelled {
                isWorking = false
            } catch {
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    isWorking = false
                    return
                }
                errorMessage = error.localizedDescription
                isWorking = false
            }
        }
    }

    private func connectWithKey() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            errorMessage = "Paste an OpenRouter API key first."
            return
        }
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            guard model.fetchPreferences.credentialUseAllowed else {
                throw ProviderConnectionError.credentialFreeMode
            }
            _ = try await OpenRouterAuth.validateKey(key)
            guard ProviderCredentialStore.saveToken(key, for: account) else {
                throw ProviderConnectionError.keychainWriteFailed
            }
            enableProviderIfNeeded()
            apiKey = ""
            await model.refreshNow(forceReload: true)
            model.showToast("Connected \(provider.displayName)")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func disconnect() async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        ProviderCredentialStore.deleteToken(for: account)
        apiKey = ""
        model.forgetQuota(accountID: account.id)
        await model.refreshNow(forceReload: true)
        model.showToast("Disconnected \(provider.displayName)")
        dismiss()
    }

    // MARK: In-App Usage (Gemini, Cursor, Windsurf)

    @ViewBuilder
    private var inAppUsageContent: some View {
        Text("\(provider.displayName) has no personal usage API yet. Enter your remaining quota and reset times below to update widgets, alerts, and the menu bar.")
            .font(.system(size: 12.5))
            .foregroundStyle(StudioTheme.muted)
            .fixedSize(horizontal: false, vertical: true)

        usageEditor(
            title: "Session · 5h",
            value: $manualSessionLeft,
            reset: $manualSessionReset
        )
        usageEditor(
            title: "Weekly · 7d",
            value: $manualWeeklyLeft,
            reset: $manualWeeklyReset
        )

        HStack(spacing: 10) {
            Button {
                saveManualUsage()
            } label: {
                Label("Save usage", systemImage: "checkmark")
                    .frame(minWidth: 100)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isWorking)

            if hasSavedUsage {
                Button("Clear", role: .destructive) {
                    Task { await clearManualUsage() }
                }
                .buttonStyle(StudioButton())
                .disabled(isWorking)
            }

            Spacer()

            if let url = provider.usageDashboardURL {
                Link("Open \(provider.displayName) usage ↗", destination: url)
                    .font(.system(size: 12))
            }
        }

        Text("Percentages represent remaining quota. Reset times set the pace tick and countdowns.")
            .font(.system(size: 11))
            .foregroundStyle(StudioTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func usageEditor(title: String, value: Binding<Double>, reset: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded()))% left")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(StudioTheme.ink)
            }
            Slider(value: value, in: 0...100, step: 1)
                .tint(provider.accentColor)
                .accessibilityLabel("\(title) remaining percent")
            HStack(spacing: 8) {
                Text("Resets")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                Spacer()
                DatePicker("Reset time", selection: reset, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .controlSize(.small)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioPanel(radius: 10, fill: StudioTheme.softFill)
    }

    private func saveManualUsage() {
        let now = Date()
        let entry = InAppUsageEntry(
            sessionLeft: manualSessionLeft,
            sessionResetsAt: manualSessionReset,
            weeklyLeft: manualWeeklyLeft,
            weeklyResetsAt: manualWeeklyReset,
            updatedAt: now
        )
        InAppUsageStore.save(entry, for: account.id)
        hasSavedUsage = true
        enableProviderIfNeeded()
        Task { @MainActor in
            isWorking = true
            await model.refreshNow(forceReload: true)
            isWorking = false
            model.showToast("Saved \(provider.displayName) usage")
            dismiss()
        }
    }

    private func enableProviderIfNeeded() {
        guard !model.displaySettings.isProviderEnabled(provider) else { return }
        model.displaySettings.setProvider(provider, enabled: true)
        model.applyDisplaySettings()
    }

    private func clearManualUsage() async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        InAppUsageStore.clear(for: account.id)
        hasSavedUsage = false
        model.forgetQuota(accountID: account.id)
        await model.refreshNow(forceReload: true)
        model.showToast("Cleared \(provider.displayName) usage")
        dismiss()
    }
}
