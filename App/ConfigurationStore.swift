import Combine
import Foundation

@MainActor
final class ConfigurationStore: ObservableObject {
    @Published var scene: SceneConfiguration {
        didSet {
            guard !isNormalizingScene else { return }
            var normalizedScene = scene
            normalizedScene.normalize()
            if normalizedScene != scene {
                isNormalizingScene = true
                scene = normalizedScene
                isNormalizingScene = false
            }
            scheduleSave()
        }
    }
    @Published private(set) var profiles: [CaptureProfile]
    @Published private(set) var selectedProfileID: UUID
    @Published private(set) var recoveryNotice: String?
    @Published private(set) var persistenceError: String?

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()
    private let persistenceQueue = DispatchQueue(label: "com.screenmotionlab.profile-persistence", qos: .utility)
    private var persistenceEnabled = true
    private var isNormalizingScene = false

    init(fileURL: URL? = nil) {
        let supportRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Screen Motion Lab", isDirectory: true)
        let supportDirectory = supportRoot.appendingPathComponent("Screen Motion Lab", isDirectory: true)
        self.fileURL = fileURL ?? supportDirectory.appendingPathComponent("profiles.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        decoder.dateDecodingStrategy = .iso8601

        let starter = CaptureProfile(name: "Default")
        var loadedDocument: ProfileDocument?
        var loadFailure: Error?
        if FileManager.default.fileExists(atPath: self.fileURL.path) {
            do {
                let data = try Data(contentsOf: self.fileURL)
                loadedDocument = try Self.decodeCompatibleDocument(from: data, encoder: encoder, decoder: decoder)
            } catch {
                loadFailure = error
            }
        }

        if let loadedDocument {
            profiles = loadedDocument.profiles
            let initialProfileID = loadedDocument.profiles.contains(where: { $0.id == loadedDocument.selectedProfileID })
                ? loadedDocument.selectedProfileID
                : loadedDocument.profiles[0].id
            selectedProfileID = initialProfileID
            scene = loadedDocument.profiles.first(where: { $0.id == initialProfileID })?.configuration ?? .standard
            recoveryNotice = nil
        } else {
            profiles = [starter]
            selectedProfileID = starter.id
            scene = .standard
            if let loadFailure {
                do {
                    let backupURL = try Self.preserveUnreadableConfiguration(at: self.fileURL)
                    recoveryNotice = "The saved profile file could not be read (\(loadFailure.localizedDescription)). A copy was preserved at \(backupURL.path); default settings are active. The original was kept for recovery or manual repair."
                } catch {
                    persistenceEnabled = false
                    recoveryNotice = "The saved profile file could not be read, and a recovery copy could not be created (\(error.localizedDescription)). The original file will not be overwritten."
                }
            } else {
                recoveryNotice = nil
            }
        }
        scene.normalize()
    }

    func selectProfile(_ profileID: UUID) {
        guard let profile = profiles.first(where: { $0.id == profileID }) else { return }
        selectedProfileID = profileID
        scene = profile.configuration
        scheduleSave()
    }

    func includeOwnWindowsInSavedProfiles() {
        for index in profiles.indices {
            profiles[index].configuration.excludeOwnWindows = false
        }
        scene.excludeOwnWindows = false
        scheduleSave()
    }

    func selectAdjacentProfile(direction: Int) {
        guard !profiles.isEmpty,
              let currentIndex = profiles.firstIndex(where: { $0.id == selectedProfileID }) else { return }
        let offset = direction >= 0 ? 1 : -1
        let nextIndex = (currentIndex + offset + profiles.count) % profiles.count
        selectProfile(profiles[nextIndex].id)
    }

    @discardableResult
    func createProfile(named name: String) -> UUID {
        let profile = CaptureProfile(name: uniqueName(name), configuration: scene)
        profiles.append(profile)
        selectedProfileID = profile.id
        scheduleSave()
        return profile.id
    }

    @discardableResult
    func duplicateSelectedProfile() -> UUID? {
        guard let source = profiles.first(where: { $0.id == selectedProfileID }) else { return nil }
        let copy = CaptureProfile(name: uniqueName("\(source.name) Copy"), configuration: scene)
        profiles.append(copy)
        selectedProfileID = copy.id
        scheduleSave()
        return copy.id
    }

    func renameSelectedProfile(_ name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == selectedProfileID }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        profiles[index].name = uniqueName(trimmed, excluding: selectedProfileID)
        profiles[index].modifiedAt = .now
        scheduleSave()
    }

    func deleteSelectedProfile() {
        guard let index = profiles.firstIndex(where: { $0.id == selectedProfileID }) else { return }
        profiles.remove(at: index)
        if profiles.isEmpty {
            let replacement = CaptureProfile(name: "Default")
            profiles = [replacement]
            selectedProfileID = replacement.id
            scene = .standard
            scheduleSave()
            return
        }
        let replacement = profiles[max(0, index - 1)]
        selectedProfileID = replacement.id
        scene = replacement.configuration
        scheduleSave()
    }

    func resetSelectedProfile() {
        scene = .standard
    }

    func exportProfiles() throws -> Data {
        try encoder.encode(ProfileDocument(selectedProfileID: selectedProfileID, profiles: profiles))
    }

    func importProfiles(from data: Data, replacing: Bool = false) throws {
        let incoming = try Self.decodeCompatibleDocument(from: data, encoder: encoder, decoder: decoder)

        if replacing {
            profiles = incoming.profiles
            selectedProfileID = incoming.profiles.contains(where: { $0.id == incoming.selectedProfileID })
                ? incoming.selectedProfileID
                : incoming.profiles[0].id
        } else {
            var imported = incoming.profiles
            var idMap: [UUID: UUID] = [:]
            var usedNames = Set(profiles.map { $0.name.localizedLowercase })
            for index in imported.indices {
                let oldID = imported[index].id
                let newID = UUID()
                idMap[oldID] = newID
                imported[index].id = newID
                let base = imported[index].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Profile" : imported[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
                var candidate = base
                var suffix = 2
                while usedNames.contains(candidate.localizedLowercase) {
                    candidate = "\(base) \(suffix)"
                    suffix += 1
                }
                imported[index].name = candidate
                usedNames.insert(candidate.localizedLowercase)
            }
            profiles.append(contentsOf: imported)
            if let mappedSelection = idMap[incoming.selectedProfileID] {
                selectedProfileID = mappedSelection
            }
        }
        if let selected = profiles.first(where: { $0.id == selectedProfileID }) {
            scene = selected.configuration
        }
        persistenceEnabled = true
        recoveryNotice = nil
        scheduleSave()
    }

    private static func decodeCompatibleDocument(
        from data: Data,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) throws -> ProfileDocument {
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let schemaVersion = root["schemaVersion"] as? Int,
              schemaVersion == 1,
              let storedProfiles = root["profiles"] as? [[String: Any]],
              !storedProfiles.isEmpty else {
            throw ConfigurationStoreError.unsupportedProfileDocument
        }

        let templateDocument = ProfileDocument(
            selectedProfileID: UUID(),
            profiles: [CaptureProfile(name: "Profile")]
        )
        let templateRoot = try JSONSerialization.jsonObject(with: encoder.encode(templateDocument)) as? [String: Any]
        guard let templateProfile = (templateRoot?["profiles"] as? [[String: Any]])?.first,
              let templateScene = templateProfile["configuration"] as? [String: Any] else {
            throw ConfigurationStoreError.unsupportedProfileDocument
        }
        let cursorDefaults = try JSONSerialization.jsonObject(with: encoder.encode(CursorConfiguration())) as? [String: Any]
        let gradientDefaults = try JSONSerialization.jsonObject(
            with: encoder.encode(BackgroundGradientConfiguration(endColor: .graphite))
        ) as? [String: Any]
        let colorDefaults = try JSONSerialization.jsonObject(with: encoder.encode(RGBAColor.graphite)) as? [String: Any]
        let ruleDefaults: [String: Any] = [
            "id": UUID().uuidString,
            "isEnabled": true,
            "mode": ApplicationCameraRuleMode.inherit.rawValue
        ]

        var usedProfileNames = Set<String>()
        let normalizedProfiles = try storedProfiles.map { storedProfile -> [String: Any] in
            var profile = mergeDefaults(templateProfile, with: storedProfile)
            if storedProfile["id"] == nil { profile["id"] = UUID().uuidString }
            if storedProfile["name"] != nil, !(storedProfile["name"] is String) {
                throw ConfigurationStoreError.unsupportedProfileDocument
            }
            let proposedName = (storedProfile["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = proposedName.flatMap { $0.isEmpty ? nil : $0 } ?? "Profile"
            var uniqueName = baseName
            var suffix = 2
            while usedProfileNames.contains(uniqueName.localizedLowercase) {
                uniqueName = "\(baseName) \(suffix)"
                suffix += 1
            }
            profile["name"] = uniqueName
            usedProfileNames.insert(uniqueName.localizedLowercase)
            let storedScene: [String: Any]
            if let storedConfiguration = storedProfile["configuration"] {
                guard let configurationDictionary = storedConfiguration as? [String: Any] else {
                    throw ConfigurationStoreError.unsupportedProfileDocument
                }
                storedScene = configurationDictionary
            } else {
                storedScene = [:]
            }
            if let sceneSchemaVersion = storedScene["schemaVersion"] as? Int, sceneSchemaVersion != 1 {
                throw ConfigurationStoreError.unsupportedProfileDocument
            }
            var scene = mergeDefaults(templateScene, with: storedScene)

            if let storedCursor = storedScene["cursorConfiguration"] as? [String: Any],
               let cursorDefaults {
                scene["cursorConfiguration"] = mergeDefaults(cursorDefaults, with: storedCursor)
            }
            if let storedGradient = storedScene["backgroundGradient"] as? [String: Any],
               let gradientDefaults {
                var gradient = mergeDefaults(gradientDefaults, with: storedGradient)
                if let storedEndColor = storedGradient["endColor"] as? [String: Any], let colorDefaults {
                    gradient["endColor"] = mergeDefaults(colorDefaults, with: storedEndColor)
                }
                scene["backgroundGradient"] = gradient
            }
            if let storedRules = storedScene["applicationCameraRules"] as? [[String: Any]] {
                var usedRuleIDs = Set<String>()
                scene["applicationCameraRules"] = storedRules.map { storedRule in
                    var rule = mergeDefaults(ruleDefaults, with: storedRule)
                    let ruleID = (storedRule["id"] as? String).flatMap { value -> String? in
                        guard UUID(uuidString: value) != nil, usedRuleIDs.insert(value).inserted else { return nil }
                        return value
                    }
                    if let ruleID {
                        rule["id"] = ruleID
                    } else {
                        let generatedID = UUID().uuidString
                        rule["id"] = generatedID
                        usedRuleIDs.insert(generatedID)
                    }
                    return rule
                }
            }
            if let storedWindows = storedScene["trackedWindows"] as? [[String: Any]] {
                scene["trackedWindows"] = storedWindows.map { window in
                    var migrated = window
                    if migrated["isPrivate"] == nil { migrated["isPrivate"] = false }
                    return migrated
                }
            }

            profile["configuration"] = scene
            return profile
        }
        root["profiles"] = normalizedProfiles
        let normalizedData = try JSONSerialization.data(withJSONObject: root)
        var document = try decoder.decode(ProfileDocument.self, from: normalizedData)
        guard !document.profiles.isEmpty,
              Set(document.profiles.map(\.id)).count == document.profiles.count else {
            throw ConfigurationStoreError.unsupportedProfileDocument
        }
        if !document.profiles.contains(where: { $0.id == document.selectedProfileID }) {
            document.selectedProfileID = document.profiles[0].id
        }
        document.profiles.indices.forEach { document.profiles[$0].configuration.normalize() }
        return document
    }

    private static func mergeDefaults(_ defaults: [String: Any], with stored: [String: Any]) -> [String: Any] {
        var result = defaults
        for (key, storedValue) in stored {
            if let defaultValue = defaults[key] as? [String: Any],
               let storedDictionary = storedValue as? [String: Any] {
                result[key] = mergeDefaults(defaultValue, with: storedDictionary)
            } else {
                result[key] = storedValue
            }
        }
        return result
    }

    private static func preserveUnreadableConfiguration(at fileURL: URL) throws -> URL {
        let backupURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("profiles-recovery-\(UUID().uuidString).json")
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fileURL, to: backupURL)
        return backupURL
    }

    private func uniqueName(_ proposed: String, excluding profileID: UUID? = nil) -> String {
        let base = proposed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Profile" : proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = Set(profiles.filter { $0.id != profileID }.map { $0.name.localizedLowercase })
        guard existing.contains(base.localizedLowercase) else { return base }
        var suffix = 2
        while existing.contains("\(base) \(suffix)".localizedLowercase) { suffix += 1 }
        return "\(base) \(suffix)"
    }

    private func scheduleSave() {
        guard let selectedIndex = profiles.firstIndex(where: { $0.id == selectedProfileID }) else { return }
        profiles[selectedIndex].configuration = scene
        profiles[selectedIndex].modifiedAt = .now
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    private func persist() {
        guard persistenceEnabled else { return }
        let document = ProfileDocument(selectedProfileID: selectedProfileID, profiles: profiles)
        let destination = fileURL
        let encodedData: Data
        do {
            encodedData = try encoder.encode(document)
        } catch {
            persistenceError = "Could not encode saved profiles: \(error.localizedDescription)"
            return
        }
        persistenceQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encodedData.write(to: destination, options: .atomic)
                Task { @MainActor [weak self] in self?.persistenceError = nil }
            } catch {
                let message = "Could not save profiles: \(error.localizedDescription)"
                NSLog("Screen Motion Lab configuration save failed: %@", error.localizedDescription)
                Task { @MainActor [weak self] in self?.persistenceError = message }
            }
        }
    }

    func flushPendingSave() {
        saveTask?.cancel()
        saveTask = nil
        persist()
        persistenceQueue.sync {}
    }
}

enum ConfigurationStoreError: LocalizedError {
    case unsupportedProfileDocument

    var errorDescription: String? {
        switch self {
        case .unsupportedProfileDocument: "The profile file is empty or uses an unsupported format."
        }
    }
}
