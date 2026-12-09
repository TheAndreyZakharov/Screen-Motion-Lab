import AppKit
import Combine
import CryptoKit
import Foundation
import Security

struct OBSScene: Identifiable, Equatable {
    var name: String
    var index: Int
    var id: String { name }
}

struct OBSSceneItem: Identifiable, Equatable {
    var id: Int
    var sourceName: String
    var isEnabled: Bool
}

private struct OBSConnectionEndpoint {
    var host: String
    var port: Int
    var usesTLS: Bool
}

enum OBSMicrophoneChannelMode: String, CaseIterable, Identifiable {
    case stereo
    case mono

    var id: String { rawValue }
    var title: String {
        switch self {
        case .stereo: "Stereo"
        case .mono: "Mono"
        }
    }
}

@MainActor
final class OBSWebSocketClient: ObservableObject {
    @Published private(set) var isConnected = false
    @Published private(set) var microphoneIsMuted: Bool?
    @Published private(set) var isChangingMicrophoneMute = false
    private static let managedMicrophoneName = "Screen Motion Lab Microphone"
    @Published private(set) var status = "Disconnected"
    @Published private(set) var obsVersion: String?
    @Published private(set) var scenes: [OBSScene] = []
    @Published private(set) var sceneItems: [OBSSceneItem] = []
    @Published private(set) var currentProgramScene: String?
    @Published private(set) var selectedScene: String?
    @Published private(set) var lastError: String?
    @Published private(set) var systemAudioLevelDB: Double = -60
    @Published private(set) var microphoneLevelDB: Double = -60
    @Published private(set) var isPreparingLocalOBS = false
    @Published private(set) var localOBSSetupMessage: String?
    @Published var automaticallyReconnects: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyReconnects, forKey: Self.autoReconnectKey)
            if automaticallyReconnects {
                if connectionWasLost { scheduleAutoReconnect() }
            } else {
                reconnectTask?.cancel()
                reconnectTask = nil
            }
        }
    }

    @Published var host: String { didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) } }
    @Published var port: Int { didSet { UserDefaults.standard.set(port, forKey: Self.portKey) } }
    @Published var usesTLS: Bool { didSet { UserDefaults.standard.set(usesTLS, forKey: Self.tlsKey) } }

    private static let hostKey = "obs.websocket.host"
    private static let portKey = "obs.websocket.port"
    private static let tlsKey = "obs.websocket.tls"
    private static let autoReconnectKey = "obs.websocket.autoReconnect"
    private static let keychainService = "com.screenmotionlab.obs-websocket"

    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var timedOutHandshakeGeneration: UInt64?
    private var pendingRequests: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var pendingRequestTimeouts: [String: Task<Void, Never>] = [:]
    private var requestedEndpoint: OBSConnectionEndpoint?
    private var requestedPassword = ""
    private var shouldMaintainConnection = false
    private var connectionWasLost = false
    private var lastMeterUpdate = Date.distantPast
    private var broadcastMicrophoneStopped = false
    private var microphoneMuteBeforeStop: [String: Bool] = [:]
    private var microphoneOutputSyncTask: Task<Void, Never>?
    private var microphoneOutputSyncPending = false
    var onDiagnostic: ((String, String?) -> Void)?

    init() {
        host = UserDefaults.standard.string(forKey: Self.hostKey) ?? "127.0.0.1"
        let savedPort = UserDefaults.standard.integer(forKey: Self.portKey)
        port = savedPort == 0 ? 4455 : savedPort
        usesTLS = UserDefaults.standard.bool(forKey: Self.tlsKey)
        automaticallyReconnects = UserDefaults.standard.object(forKey: Self.autoReconnectKey) as? Bool ?? true
    }

    var savedPassword: String { Self.readPassword(account: keychainAccount) ?? "" }

    var localOBSWebSocketServerIsEnabled: Bool {
        guard Self.isLocalHost(host) else { return false }
        return Self.localOBSWebSocketSettings()?["server_enabled"] as? Bool == true
    }

    func enableLocalOBSIntegration() async {
        guard !isPreparingLocalOBS else { return }
        isPreparingLocalOBS = true
        defer { isPreparingLocalOBS = false }
        localOBSSetupMessage = "Closing OBS to apply its local WebSocket settings…"
        do {
            guard let obsURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.obsproject.obs-studio") else {
                throw OBSWebSocketError.localSetup("OBS Studio is not installed in a discoverable location.")
            }
            let runningOBS = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == "com.obsproject.obs-studio"
            }
            for application in runningOBS where !application.isTerminated {
                guard application.terminate() || application.isTerminated else {
                    throw OBSWebSocketError.localSetup("OBS could not be asked to quit. Close it from its menu, then retry.")
                }
            }
            for _ in 0..<150 where runningOBS.contains(where: { !$0.isTerminated }) {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard runningOBS.allSatisfy(\.isTerminated) else {
                throw OBSWebSocketError.localSetup("OBS is still open. Finish any recording, quit OBS, then retry.")
            }

            let configURL = Self.localOBSWebSocketConfigURL()
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let configExists = FileManager.default.fileExists(atPath: configURL.path)
            guard !configExists || Self.localOBSWebSocketSettings() != nil else {
                throw OBSWebSocketError.localSetup("OBS WebSocket settings could not be read. The existing configuration was left unchanged.")
            }
            var settings = Self.localOBSWebSocketSettings() ?? [:]
            let backupURL = configURL.deletingLastPathComponent().appendingPathComponent("config.screenmotionlab-backup.json")
            if configExists,
               !FileManager.default.fileExists(atPath: backupURL.path) {
                try FileManager.default.copyItem(at: configURL, to: backupURL)
            }
            let selectedPort = (settings["server_port"] as? Int).flatMap { (1...65_535).contains($0) ? $0 : nil } ?? 4455
            let existingPassword = settings["server_password"] as? String ?? ""
            let password: String
            if existingPassword.isEmpty {
                var bytes = [UInt8](repeating: 0, count: 24)
                guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                    throw OBSWebSocketError.localSetup("macOS could not generate an OBS authentication password.")
                }
                password = bytes.map { String(format: "%02x", $0) }.joined()
                settings["server_password"] = password
            } else {
                password = existingPassword
            }
            settings["server_enabled"] = true
            settings["auth_required"] = true
            settings["server_port"] = selectedPort
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: configURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)

            host = "127.0.0.1"
            port = selectedPort
            usesTLS = false
            localOBSSetupMessage = "OBS server enabled with authentication. Opening OBS…"
            guard NSWorkspace.shared.open(obsURL) else {
                throw OBSWebSocketError.localSetup("OBS server settings were saved, but OBS could not be opened.")
            }
            await connect(password: password)
            localOBSSetupMessage = isConnected
                ? "OBS audio integration is connected."
                : "OBS is starting. The connection will retry automatically."
        } catch {
            localOBSSetupMessage = error.localizedDescription
            setError(error.localizedDescription)
        }
    }

    func connect(password: String) async {
        disconnect()
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, (1 ... 65_535).contains(port) else {
            setError("Enter a valid host and port.")
            return
        }
        guard Self.savePassword(password, account: "\(trimmedHost.lowercased()):\(port)") else {
            setError("The OBS password could not be saved in macOS Keychain.")
            return
        }
        requestedEndpoint = OBSConnectionEndpoint(host: trimmedHost, port: port, usesTLS: usesTLS)
        requestedPassword = password
        shouldMaintainConnection = true
        await connectAttempt(isAutomaticRetry: false)
    }

    private func connectAttempt(isAutomaticRetry: Bool) async {
        guard let endpoint = requestedEndpoint, shouldMaintainConnection else { return }
        let password = requestedPassword
        lastError = nil
        status = isAutomaticRetry ? "Reconnecting…" : "Connecting…"
        var components = URLComponents()
        components.scheme = endpoint.usesTLS ? "wss" : "ws"
        components.host = endpoint.host
        components.port = endpoint.port
        guard let url = components.url else {
            setError("The OBS WebSocket address is invalid.")
            return
        }

        generation &+= 1
        let connectionGeneration = generation
        timedOutHandshakeGeneration = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let newSession = URLSession(configuration: configuration)
        let newSocket = newSession.webSocketTask(with: url)
        session = newSession
        socket = newSocket
        newSocket.resume()
        let handshakeTimeoutTask = Task { [weak self, weak newSocket] in
            do {
                try await Task.sleep(nanoseconds: 15_000_000_000)
            } catch {
                return
            }
            guard let self, connectionGeneration == self.generation else { return }
            self.timedOutHandshakeGeneration = connectionGeneration
            newSocket?.cancel(with: .goingAway, reason: nil)
        }

        do {
            let helloMessage = try await newSocket.receive()
            guard connectionGeneration == generation else {
                handshakeTimeoutTask.cancel()
                return
            }
            guard case .string(let helloText) = helloMessage,
                  let hello = try JSONSerialization.jsonObject(with: Data(helloText.utf8)) as? [String: Any],
                  let op = hello["op"] as? Int, op == 0,
                  let data = hello["d"] as? [String: Any],
                  let serverRPCVersion = data["rpcVersion"] as? Int else {
                throw OBSWebSocketError.invalidHandshake
            }
            guard serverRPCVersion >= 1 else { throw OBSWebSocketError.unsupportedProtocol }

            var identifyData: [String: Any] = ["rpcVersion": 1, "eventSubscriptions": (1 << 2) | (1 << 3) | (1 << 7) | (1 << 16)]
            if let authentication = data["authentication"] as? [String: String] {
                guard let salt = authentication["salt"],
                      let challenge = authentication["challenge"],
                      !password.isEmpty else { throw OBSWebSocketError.authenticationRequired }
                identifyData["authentication"] = Self.authentication(password: password, salt: salt, challenge: challenge)
            }
            try await Self.send(["op": 1, "d": identifyData], on: newSocket)

            let identifiedMessage = try await newSocket.receive()
            guard connectionGeneration == generation else {
                handshakeTimeoutTask.cancel()
                return
            }
            guard case .string(let identifiedText) = identifiedMessage,
                  let identified = try JSONSerialization.jsonObject(with: Data(identifiedText.utf8)) as? [String: Any],
                  let identifiedOp = identified["op"] as? Int, identifiedOp == 2 else {
                throw OBSWebSocketError.identificationFailed
            }
            handshakeTimeoutTask.cancel()

            isConnected = true
            connectionWasLost = false
            status = "Connected"
            receiveTask = Task { [weak self] in
                await self?.receiveMessages(from: newSocket, generation: connectionGeneration)
            }
            let versionResponse = try await request("GetVersion")
            obsVersion = versionResponse["obsVersion"] as? String
            try await refreshScenes()
            scheduleMicrophoneOutputSync()
            onDiagnostic?(isAutomaticRetry ? "OBS WebSocket reconnected" : "OBS WebSocket connected", nil)
        } catch {
            handshakeTimeoutTask.cancel()
            guard connectionGeneration == generation else { return }
            let handshakeTimedOut = timedOutHandshakeGeneration == connectionGeneration
            let connectionError = handshakeTimedOut
                ? OBSWebSocketError.handshakeTimedOut
                : error
            setError(Self.connectionFailureMessage(for: connectionError, endpoint: endpoint))
            if !isAutomaticRetry,
               (Self.isTransientNetworkError(error) || handshakeTimedOut || Self.isOBSRequestTimeout(error)) {
                connectionWasLost = true
                scheduleAutoReconnect()
            }
        }
    }

    func disconnect() {
        shouldMaintainConnection = false
        requestedEndpoint = nil
        requestedPassword = ""
        connectionWasLost = false
        reconnectTask?.cancel()
        reconnectTask = nil
        generation &+= 1
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        isConnected = false
        microphoneIsMuted = nil
        obsVersion = nil
        scenes = []
        sceneItems = []
        currentProgramScene = nil
        selectedScene = nil
        systemAudioLevelDB = -60
        microphoneLevelDB = -60
        status = "Disconnected"
        failPendingRequests(with: OBSWebSocketError.disconnected)
    }

    func refreshScenes() async throws {
        let response = try await request("GetSceneList")
        let items = response["scenes"] as? [[String: Any]] ?? []
        scenes = items.compactMap { item in
            guard let name = item["sceneName"] as? String else { return nil }
            return OBSScene(name: name, index: item["sceneIndex"] as? Int ?? 0)
        }.sorted { $0.index < $1.index }
        currentProgramScene = response["currentProgramSceneName"] as? String
        if selectedScene == nil || !scenes.contains(where: { $0.name == selectedScene }) {
            selectedScene = currentProgramScene ?? scenes.first?.name
        }
        if let selectedScene { try await refreshSceneItems(sceneName: selectedScene) }
    }

    func selectScene(_ sceneName: String) async {
        selectedScene = sceneName
        do {
            try await refreshSceneItems(sceneName: sceneName)
        } catch {
            setError(error.localizedDescription)
        }
    }

    func switchProgramScene(_ sceneName: String) async {
        do {
            _ = try await request("SetCurrentProgramScene", data: ["sceneName": sceneName])
            currentProgramScene = sceneName
            lastError = nil
        } catch {
            setError(error.localizedDescription)
        }
    }

    func startVirtualCamera() async throws -> Bool {
        let currentStatus = try await request("GetVirtualCamStatus")
        if currentStatus["outputActive"] as? Bool == true { return false }

        do {
            _ = try await request("StartVirtualCam")
        } catch {
            if let refreshedStatus = try? await request("GetVirtualCamStatus"),
               refreshedStatus["outputActive"] as? Bool == true {
                return false
            }
            throw error
        }
        let startedStatus = try await request("GetVirtualCamStatus")
        guard startedStatus["outputActive"] as? Bool == true else {
            throw OBSWebSocketError.requestFailed("OBS accepted the virtual-camera request but did not activate the camera output.")
        }
        onDiagnostic?("OBS virtual camera started", nil)
        return true
    }

    func stopVirtualCamera() async throws {
        let currentStatus = try await request("GetVirtualCamStatus")
        guard currentStatus["outputActive"] as? Bool == true else { return }
        do {
            _ = try await request("StopVirtualCam")
        } catch {
            if let refreshedStatus = try? await request("GetVirtualCamStatus"),
               refreshedStatus["outputActive"] as? Bool != true {
                return
            }
            throw error
        }
        onDiagnostic?("OBS virtual camera stopped", nil)
    }

    func setSceneItem(_ item: OBSSceneItem, enabled: Bool) async {
        guard let sceneName = selectedScene else { return }
        do {
            _ = try await request("SetSceneItemEnabled", data: [
                "sceneName": sceneName,
                "sceneItemId": item.id,
                "sceneItemEnabled": enabled
            ])
            if let index = sceneItems.firstIndex(where: { $0.id == item.id }) {
                sceneItems[index].isEnabled = enabled
            }
        } catch {
            setError(error.localizedDescription)
        }
    }

    func configureSystemAudioInput(deviceUID: String, microphoneDeviceUID: String?, microphoneChannelMode: OBSMicrophoneChannelMode,
                                   refreshExistingSystemDevice: Bool = true) async throws {
        guard isConnected else { throw OBSWebSocketError.disconnected }
        guard let sceneName = selectedScene ?? currentProgramScene else {
            throw OBSWebSocketError.requestFailed("Select an OBS scene before adding the audio source.")
        }
        let kindResponse = try await request("GetInputKindList", data: ["unversioned": true])
        let inputKinds = kindResponse["inputKinds"] as? [String] ?? []
        guard inputKinds.contains("coreaudio_input_capture") else {
            throw OBSWebSocketError.requestFailed("This OBS installation does not provide the macOS Core Audio input source.")
        }
        let currentInputsResponse = try await request("GetInputList")
        let currentInputs = currentInputsResponse["inputs"] as? [[String: Any]] ?? []
        let managedNames = ["Screen Motion Lab System Audio", "Screen Motion Lab Microphone"]
        for name in managedNames {
            if let input = currentInputs.first(where: { $0["inputName"] as? String == name }),
               input["inputKind"] as? String != "coreaudio_input_capture" {
                throw OBSWebSocketError.requestFailed("An OBS source named \(name) already exists with a different source type. Rename it before enabling the Screen Motion Lab audio route.")
            }
        }
        try await removeDuplicateManagedAudioInputs(from: currentInputs, canonicalNames: managedNames)

        try await configureCoreAudioInput(
            named: "Screen Motion Lab System Audio",
            deviceUID: deviceUID,
            in: sceneName,
            channelMode: .stereo,
            refreshExistingDevice: refreshExistingSystemDevice
        )
        if let microphoneDeviceUID {
            try await configureCoreAudioInput(
                named: Self.managedMicrophoneName,
                deviceUID: microphoneDeviceUID,
                in: sceneName,
                channelMode: microphoneChannelMode
            )
            let state = try await request("GetInputMute", data: ["inputName": Self.managedMicrophoneName])
            microphoneIsMuted = state["inputMuted"] as? Bool
            scheduleMicrophoneOutputSync()
        } else {
            try await removeCoreAudioInput(named: Self.managedMicrophoneName)
            microphoneIsMuted = nil
        }
        try await refreshSceneItems(sceneName: sceneName)
        lastError = nil
        onDiagnostic?("OBS audio sources configured", microphoneDeviceUID == nil ? "System audio" : "System audio and microphone")
    }

    func toggleManagedMicrophoneMute() async throws {
        guard isConnected else { throw OBSWebSocketError.disconnected }
        guard !broadcastMicrophoneStopped, microphoneIsMuted != nil, !isChangingMicrophoneMute else { return }
        isChangingMicrophoneMute = true
        defer { isChangingMicrophoneMute = false }
        let response = try await request("ToggleInputMute", data: ["inputName": Self.managedMicrophoneName])
        if let muted = response["inputMuted"] as? Bool { microphoneIsMuted = muted }
    }

    func setBroadcastMicrophoneStopped(_ stopped: Bool) {
        guard broadcastMicrophoneStopped != stopped else { return }
        broadcastMicrophoneStopped = stopped
        scheduleMicrophoneOutputSync()
    }

    private func scheduleMicrophoneOutputSync() {
        guard isConnected, broadcastMicrophoneStopped || !microphoneMuteBeforeStop.isEmpty else { return }
        microphoneOutputSyncPending = true
        guard microphoneOutputSyncTask == nil else { return }
        microphoneOutputSyncTask = Task { [weak self] in
            guard let self else { return }
            defer { self.microphoneOutputSyncTask = nil }
            while self.isConnected && self.microphoneOutputSyncPending {
                self.microphoneOutputSyncPending = false
                do {
                    try await self.syncMicrophoneOutput()
                } catch {
                    self.onDiagnostic?("OBS microphone output could not be updated", error.localizedDescription)
                }
            }
        }
    }

    private func syncMicrophoneOutput() async throws {
        guard let endpoint = requestedEndpoint else { return }
        let connectionGeneration = generation
        let response = try await request("GetInputList")
        let inputs = response["inputs"] as? [[String: Any]] ?? []
        guard connectionGeneration == generation,
              let input = inputs.first(where: {
                  $0["inputName"] as? String == Self.managedMicrophoneName
                    && $0["inputKind"] as? String == "coreaudio_input_capture"
              }) else { return }
        let uuid = input["inputUuid"] as? String
        let address = uuid.map { ["inputUuid": $0] } ?? ["inputName": Self.managedMicrophoneName]
        let key = "\(endpoint.usesTLS)|\(endpoint.host)|\(endpoint.port)|\(uuid ?? Self.managedMicrophoneName)"
        let state = try await request("GetInputMute", data: address)
        guard connectionGeneration == generation, let muted = state["inputMuted"] as? Bool else { return }
        if broadcastMicrophoneStopped {
            if microphoneMuteBeforeStop[key] == nil { microphoneMuteBeforeStop[key] = muted }
            if !muted { try await setMicrophoneMute(true, address: address) }
        } else if let previous = microphoneMuteBeforeStop[key] {
            if muted != previous { try await setMicrophoneMute(previous, address: address) }
            if !broadcastMicrophoneStopped { microphoneMuteBeforeStop.removeValue(forKey: key) }
        }
    }

    private func setMicrophoneMute(_ muted: Bool, address: [String: String]) async throws {
        var data: [String: Any] = address
        data["inputMuted"] = muted
        _ = try await request("SetInputMute", data: data)
        microphoneIsMuted = muted
    }

    func setSystemAudioInputVolume(_ multiplier: Double) async throws {
        guard isConnected else { throw OBSWebSocketError.disconnected }
        _ = try await request("SetInputVolume", data: [
            "inputName": "Screen Motion Lab System Audio",
            "inputVolumeMul": min(max(multiplier, 0), 2)
        ])
    }

    func setMicrophoneInputVolume(_ multiplier: Double) async throws {
        guard isConnected else { throw OBSWebSocketError.disconnected }
        _ = try await request("SetInputVolume", data: [
            "inputName": "Screen Motion Lab Microphone",
            "inputVolumeMul": min(max(multiplier, 0), 2)
        ])
    }

    func removeScreenMotionAudioInputs() async throws {
        guard isConnected else { throw OBSWebSocketError.disconnected }
        let inputList = try await request("GetInputList")
        let inputs = inputList["inputs"] as? [[String: Any]] ?? []
        let managedNames = ["Screen Motion Lab System Audio", "Screen Motion Lab Microphone"]
        for name in managedNames {
            if let input = inputs.first(where: { $0["inputName"] as? String == name }),
               input["inputKind"] as? String != "coreaudio_input_capture" {
                throw OBSWebSocketError.requestFailed("The OBS source named \(name) has a different source type, so it was left untouched.")
            }
        }
        for name in managedNames where inputs.contains(where: { $0["inputName"] as? String == name }) {
            _ = try await request("RemoveInput", data: ["inputName": name])
        }
        if let selectedScene { try await refreshSceneItems(sceneName: selectedScene) }
        onDiagnostic?("OBS audio sources removed", nil)
    }

    private func removeDuplicateManagedAudioInputs(from inputs: [[String: Any]], canonicalNames: [String]) async throws {
        for input in inputs {
            guard let name = input["inputName"] as? String,
                  input["inputKind"] as? String == "coreaudio_input_capture",
                  canonicalNames.contains(where: { name.range(of: "^\(NSRegularExpression.escapedPattern(for: $0)) [2-9][0-9]*$", options: .regularExpression) != nil }) else { continue }
            _ = try await request("RemoveInput", data: ["inputName": name])
        }
    }

    private func configureCoreAudioInput(named inputName: String, deviceUID: String, in sceneName: String,
                                         channelMode: OBSMicrophoneChannelMode, refreshExistingDevice: Bool = false) async throws {
        let inputList = try await request("GetInputList")
        let inputs = inputList["inputs"] as? [[String: Any]] ?? []
        let existingInput = inputs.first { $0["inputName"] as? String == inputName }
        var settings: [String: Any] = ["device_id": deviceUID, "enable_downmix": channelMode == .stereo]
        if channelMode == .mono {
            let safeUID = Self.sanitizedCoreAudioDeviceUID(deviceUID)
            // Route one mono signal to both OBS output channels.
            settings["output-\(safeUID)-1"] = 1
            settings["output-\(safeUID)-2"] = 1
        }

        if let existingInput {
            guard existingInput["inputKind"] as? String == "coreaudio_input_capture" else {
                throw OBSWebSocketError.requestFailed("An OBS source named \(inputName) already exists with a different source type. Rename it before enabling the Screen Motion Lab audio route.")
            }
            let needsUpdate: Bool
            if refreshExistingDevice {
                needsUpdate = true
            } else {
                let response = try await request("GetInputSettings", data: ["inputName": inputName])
                let current = response["inputSettings"] as? [String: Any] ?? [:]
                needsUpdate = settings.contains { key, value in
                    guard let currentValue = current[key] as? NSObject else {
                        // OBS defaults to stereo downmix when this setting is absent.
                        return key != "enable_downmix" || (value as? Bool) != true
                    }
                    return !currentValue.isEqual(value)
                }
            }
            if needsUpdate {
                _ = try await request("SetInputSettings", data: [
                    "inputName": inputName,
                    "inputSettings": settings,
                    "overlay": true
                ])
            }
            let sceneResponse = try await request("GetSceneItemList", data: ["sceneName": sceneName])
            let items = sceneResponse["sceneItems"] as? [[String: Any]] ?? []
            let isAlreadyInScene = items.contains { $0["sourceName"] as? String == inputName }
            if !isAlreadyInScene {
                _ = try await request("CreateSceneItem", data: [
                    "sceneName": sceneName,
                    "sourceName": inputName,
                    "sceneItemEnabled": true
                ])
            }
        } else {
            _ = try await request("CreateInput", data: [
                "sceneName": sceneName,
                "inputName": inputName,
                "inputKind": "coreaudio_input_capture",
                "inputSettings": settings,
                "sceneItemEnabled": true
            ])
        }
    }

    private func removeCoreAudioInput(named inputName: String) async throws {
        let inputList = try await request("GetInputList")
        let inputs = inputList["inputs"] as? [[String: Any]] ?? []
        guard let existingInput = inputs.first(where: { $0["inputName"] as? String == inputName }) else { return }
        guard existingInput["inputKind"] as? String == "coreaudio_input_capture" else {
            throw OBSWebSocketError.requestFailed("An OBS source named \(inputName) exists with a different source type, so it was left untouched.")
        }
        _ = try await request("RemoveInput", data: ["inputName": inputName])
    }

    private func refreshSceneItems(sceneName: String) async throws {
        let response = try await request("GetSceneItemList", data: ["sceneName": sceneName])
        let items = response["sceneItems"] as? [[String: Any]] ?? []
        sceneItems = items.compactMap { item in
            guard let id = item["sceneItemId"] as? Int,
                  let sourceName = item["sourceName"] as? String else { return nil }
            return OBSSceneItem(id: id, sourceName: sourceName, isEnabled: item["sceneItemEnabled"] as? Bool ?? false)
        }
    }

    private func request(_ type: String, data: [String: Any] = [:]) async throws -> [String: Any] {
        guard isConnected, let socket else { throw OBSWebSocketError.disconnected }
        let requestID = UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[requestID] = continuation
            pendingRequestTimeouts[requestID] = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                } catch {
                    return
                }
                guard let self,
                      let pending = self.pendingRequests.removeValue(forKey: requestID) else { return }
                self.pendingRequestTimeouts.removeValue(forKey: requestID)
                pending.resume(throwing: OBSWebSocketError.requestTimedOut(type))
            }
            var payload: [String: Any] = ["requestType": type, "requestId": requestID]
            if !data.isEmpty { payload["requestData"] = data }
            Task { [weak self] in
                guard let self else {
                    continuation.resume(throwing: OBSWebSocketError.disconnected)
                    return
                }
                do {
                    try await Self.send(["op": 6, "d": payload], on: socket)
                } catch {
                    self.pendingRequestTimeouts.removeValue(forKey: requestID)?.cancel()
                    self.pendingRequests.removeValue(forKey: requestID)?.resume(throwing: error)
                }
            }
        }
    }

    private func receiveMessages(from socket: URLSessionWebSocketTask, generation connectionGeneration: UInt64) async {
        do {
            while !Task.isCancelled, connectionGeneration == generation {
                let message = try await socket.receive()
                guard case .string(let text) = message,
                      let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                      let op = object["op"] as? Int,
                      let data = object["d"] as? [String: Any] else { continue }
                if op == 7, let requestID = data["requestId"] as? String {
                    pendingRequestTimeouts.removeValue(forKey: requestID)?.cancel()
                    let continuation = pendingRequests.removeValue(forKey: requestID)
                    let requestStatus = data["requestStatus"] as? [String: Any]
                    if requestStatus?["result"] as? Bool == true {
                        continuation?.resume(returning: data["responseData"] as? [String: Any] ?? [:])
                    } else {
                        continuation?.resume(throwing: OBSWebSocketError.requestFailed(
                            requestStatus?["comment"] as? String ?? "OBS rejected the request."
                        ))
                    }
                } else if op == 5 {
                    handleEvent(data)
                }
            }
        } catch {
            guard connectionGeneration == generation else { return }
            isConnected = false
            microphoneIsMuted = nil
            lastError = error.localizedDescription
            socket.cancel(with: .goingAway, reason: nil)
            self.socket = nil
            session?.invalidateAndCancel()
            session = nil
            receiveTask = nil
            failPendingRequests(with: OBSWebSocketError.disconnected)
            connectionWasLost = true
            onDiagnostic?("OBS WebSocket connection lost", error.localizedDescription)
            status = automaticallyReconnects ? "Connection lost; reconnecting" : "Connection lost"
            scheduleAutoReconnect()
        }
    }

    private func scheduleAutoReconnect() {
        guard automaticallyReconnects,
              shouldMaintainConnection,
              requestedEndpoint != nil,
              reconnectTask == nil else { return }
        onDiagnostic?("OBS WebSocket reconnect scheduled", nil)
        reconnectTask = Task { [weak self] in
            var delay: Double = 1
            while !Task.isCancelled {
                if let self {
                    self.status = "Reconnecting in \(Int(delay)) s"
                } else {
                    return
                }
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    break
                }
                guard !Task.isCancelled, let self else { return }
                guard self.automaticallyReconnects, self.shouldMaintainConnection else {
                    self.reconnectTask = nil
                    return
                }
                await self.connectAttempt(isAutomaticRetry: true)
                if self.isConnected {
                    self.reconnectTask = nil
                    return
                }
                delay = min(delay * 2, 30)
            }
            self?.reconnectTask = nil
        }
    }

    private func handleEvent(_ data: [String: Any]) {
        guard let eventType = data["eventType"] as? String,
              let eventData = data["eventData"] as? [String: Any] else { return }
        switch eventType {
        case "InputVolumeMeters":
            guard Date().timeIntervalSince(lastMeterUpdate) >= 0.1 else { return }
            lastMeterUpdate = Date()
            let inputs = eventData["inputs"] as? [[String: Any]] ?? []
            systemAudioLevelDB = Self.levelDB(for: "Screen Motion Lab System Audio", in: inputs)
            microphoneLevelDB = Self.levelDB(for: "Screen Motion Lab Microphone", in: inputs)
        case "InputMuteStateChanged":
            if eventData["inputName"] as? String == Self.managedMicrophoneName {
                microphoneIsMuted = eventData["inputMuted"] as? Bool
                if broadcastMicrophoneStopped && microphoneIsMuted == false { scheduleMicrophoneOutputSync() }
            }
        case "InputCreated":
            if broadcastMicrophoneStopped && eventData["inputName"] as? String == Self.managedMicrophoneName {
                scheduleMicrophoneOutputSync()
            }
        case "InputRemoved":
            if eventData["inputName"] as? String == Self.managedMicrophoneName { microphoneIsMuted = nil }
        case "InputNameChanged":
            if eventData["oldInputName"] as? String == Self.managedMicrophoneName { microphoneIsMuted = nil }
        case "CurrentProgramSceneChanged":
            currentProgramScene = eventData["sceneName"] as? String
        case "SceneListChanged":
            Task { try? await refreshScenes() }
        case "SceneItemEnableStateChanged":
            guard eventData["sceneName"] as? String == selectedScene,
                  let id = eventData["sceneItemId"] as? Int,
                  let enabled = eventData["sceneItemEnabled"] as? Bool,
                  let index = sceneItems.firstIndex(where: { $0.id == id }) else { return }
            sceneItems[index].isEnabled = enabled
        default:
            break
        }
    }

    private static func levelDB(for name: String, in inputs: [[String: Any]]) -> Double {
        guard let input = inputs.first(where: { $0["inputName"] as? String == name }),
              let channels = input["inputLevelsMul"] as? [[Double]] else { return -60 }
        let peak = channels.compactMap { $0.count > 1 ? $0[1] : $0.first }.max() ?? 0
        guard peak.isFinite, peak > 0 else { return -60 }
        return max(-60, min(0, 20 * log10(peak)))
    }

    private static func sanitizedCoreAudioDeviceUID(_ uid: String) -> String {
        // Match OBS mac-audio.c's sanitize_device_name() for its output channel keys.
        let bytes = uid.utf8.suffix(64)
        let characters = bytes.compactMap { byte -> Character? in
            if (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) {
                return Character(UnicodeScalar(byte))
            }
            if byte == 45 || byte == 32 || byte == 95 || byte == 58 { return "_" }
            return nil
        }
        return String(characters)
    }

    private static func isLocalHost(_ host: String) -> Bool {
        ["127.0.0.1", "localhost", "::1"].contains(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    private static func localOBSWebSocketConfigURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/obs-studio/plugin_config/obs-websocket/config.json")
    }

    private static func localOBSWebSocketSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: localOBSWebSocketConfigURL()) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func connectionFailureMessage(for error: Error, endpoint: OBSConnectionEndpoint) -> String {
        guard isLocalHost(endpoint.host),
              let urlError = error as? URLError,
              [URLError.cannotConnectToHost, .timedOut, .networkConnectionLost].contains(urlError.code) else {
            return error.localizedDescription
        }
        let obsIsRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.obsproject.obs-studio"
        }
        if !obsIsRunning { return "OBS Studio is closed. Open OBS, then reconnect audio." }
        if let settings = localOBSWebSocketSettings() {
            if settings["server_enabled"] as? Bool == false {
                return "OBS WebSocket server is off. In OBS, open Tools → WebSocket Server Settings and enable the server."
            }
            if let serverPort = settings["server_port"] as? Int, serverPort != endpoint.port {
                return "OBS WebSocket uses port \(serverPort), but Screen Motion Lab is trying \(endpoint.port). Match the ports and reconnect."
            }
        }
        return "Cannot reach OBS WebSocket at \(endpoint.host):\(endpoint.port). Check Tools → WebSocket Server Settings in OBS."
    }

    private func setError(_ message: String) {
        isConnected = false
        microphoneIsMuted = nil
        status = "Connection failed"
        lastError = message
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        failPendingRequests(with: OBSWebSocketError.disconnected)
    }

    private func failPendingRequests(with error: Error) {
        let pending = Array(pendingRequests.values)
        pendingRequests.removeAll()
        let timeouts = Array(pendingRequestTimeouts.values)
        pendingRequestTimeouts.removeAll()
        timeouts.forEach { $0.cancel() }
        pending.forEach { $0.resume(throwing: error) }
    }

    private var keychainAccount: String { "\(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()):\(port)" }

    private static func isTransientNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        return [
            .timedOut,
            .cannotFindHost,
            .cannotConnectToHost,
            .networkConnectionLost,
            .notConnectedToInternet,
            .dnsLookupFailed
        ].contains(urlError.code)
    }

    private static func isOBSRequestTimeout(_ error: Error) -> Bool {
        guard let obsError = error as? OBSWebSocketError else { return false }
        if case .requestTimedOut = obsError { return true }
        return false
    }

    private static func authentication(password: String, salt: String, challenge: String) -> String {
        let secretInput = Data((password + salt).utf8)
        let secret = Data(SHA256.hash(data: secretInput)).base64EncodedString()
        return Data(SHA256.hash(data: Data((secret + challenge).utf8))).base64EncodedString()
    }

    private static func send(_ object: [String: Any], on socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        guard let text = String(data: data, encoding: .utf8) else { throw OBSWebSocketError.encodingFailed }
        try await socket.send(.string(text))
    }

    private static func readPassword(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func savePassword(_ password: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        guard !password.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(password.utf8)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        var insertQuery = query
        insertQuery[kSecValueData as String] = data
        insertQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(insertQuery as CFDictionary, nil) == errSecSuccess
    }
}

private enum OBSWebSocketError: LocalizedError {
    case invalidHandshake
    case unsupportedProtocol
    case authenticationRequired
    case identificationFailed
    case handshakeTimedOut
    case disconnected
    case encodingFailed
    case requestTimedOut(String)
    case requestFailed(String)
    case localSetup(String)

    var errorDescription: String? {
        switch self {
        case .invalidHandshake: "OBS sent an invalid WebSocket greeting. Check the server address and port."
        case .unsupportedProtocol: "This OBS WebSocket protocol version is not supported. Update OBS Studio."
        case .authenticationRequired: "OBS requires a password. Enter it and connect again."
        case .identificationFailed: "OBS did not accept the WebSocket session. Check the password and OBS settings."
        case .handshakeTimedOut: "OBS did not complete the WebSocket handshake before it timed out."
        case .disconnected: "The OBS WebSocket connection is closed."
        case .encodingFailed: "The OBS request could not be encoded."
        case .requestTimedOut(let request): "OBS did not respond to \(request) before the request timed out."
        case .requestFailed(let message): "OBS request failed: \(message)"
        case .localSetup(let message): message
        }
    }
}
