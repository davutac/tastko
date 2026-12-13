import Foundation
import Observation

// MARK: - PanelEditorProfileStore
@Observable
@MainActor
final class PanelEditorProfileStore {
    static let shared = PanelEditorProfileStore()

    private(set) var profiles: [PanelEditorProfile] = [BuiltInKeyboards.profile] {
        didSet { rebuildPanelCache() }
    }
    private(set) var errorDescription: String?

    @ObservationIgnored
    private let profilesDirectoryURL: URL
    @ObservationIgnored
    private var cachedPanels: [PanelEditorPanel] = []
    @ObservationIgnored
    private var cachedPanelsByID: [String: PanelEditorPanel] = [:]
    @ObservationIgnored
    private var lastFingerprint: [ProfileFileFingerprint]?
    @ObservationIgnored
    private var reloadTask: Task<Void, Never>?

    var panels: [PanelEditorPanel] {
        _ = profiles
        return cachedPanels
    }

    // MARK: - Panel Lookup
    func panel(withID id: String) -> PanelEditorPanel? {
        _ = profiles
        return cachedPanelsByID[id]
    }

    // MARK: - Selection
    func selectedPanel(for id: String?) -> PanelEditorPanel {
        if let id, let panel = panel(withID: id) { return panel }
        return panels.first(where: \.isDefaultHomePanel) ?? panels.first
            ?? BuiltInKeyboards.standard
    }

    // MARK: - Panel Links
    /// Raw panel IDs are scoped to the configuration that contains the link.
    func destination(for rawID: String, from panel: PanelEditorPanel) -> PanelEditorPanel? {
        if rawID == "ACSH.systemPanel.dynamic.bestKB" { return BuiltInKeyboards.standard }
        let profile = profiles.first { $0.panels.contains { $0.id == panel.id } }
        if rawID == "ACSH.panel.home" {
            return profile?.panels.first(where: \.isDefaultHomePanel)
                ?? profile?.panels.first ?? BuiltInKeyboards.standard
        }
        return profile?.panels.first { $0.rawIdentifier == rawID }
    }

    // MARK: - Panel Cache
    private func rebuildPanelCache() {
        let allPanels = profiles.flatMap(\.panels)
        cachedPanels = allPanels
        var byID: [String: PanelEditorPanel] = [:]
        byID.reserveCapacity(allPanels.count)
        for panel in allPanels where byID[panel.id] == nil {
            byID[panel.id] = panel
        }
        cachedPanelsByID = byID
    }

    // MARK: - Initialization
    init(profilesDirectoryURL: URL = PanelEditorProfileStore.defaultProfilesDirectoryURL) {
        self.profilesDirectoryURL = profilesDirectoryURL
        rebuildPanelCache()
        reload()
    }

    // MARK: - Loading
    func reload() {
        reloadTask?.cancel()
        do {
            let directoryURL = profilesDirectoryURL
            let result = try PanelEditorProfileImporter.loadProfiles(in: directoryURL)
            lastFingerprint = Self.fingerprint(in: directoryURL)
            apply(result: result)
        }
        catch {
            handleLoadFailure(error)
        }
    }

    /// Checks file metadata off the main actor and only re-parses property lists when a
    /// `.ascconfig` package was added, removed, or modified.
    func reloadIfChangedInBackground(completion: (@MainActor () -> Void)? = nil) {
        reloadTask?.cancel()
        let directoryURL = profilesDirectoryURL
        let previousFingerprint = lastFingerprint
        reloadTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                () -> BackgroundReloadOutcome in
                let nextFingerprint = Self.fingerprint(in: directoryURL)
                if let previousFingerprint, let nextFingerprint,
                    previousFingerprint == nextFingerprint
                {
                    return .unchanged
                }
                do {
                    let result = try PanelEditorProfileImporter.loadProfiles(in: directoryURL)
                    return .loaded(result, nextFingerprint)
                }
                catch {
                    return .failed(error)
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            switch outcome {
            case .unchanged:
                break
            case .loaded(let result, let fingerprint):
                self.lastFingerprint = fingerprint
                self.apply(result: result)
                completion?()
            case .failed(let error):
                self.handleLoadFailure(error)
                completion?()
            }
        }
    }

    // MARK: - Profile Updates
    private func apply(result: PanelEditorProfileLoadResult) {
        // Keep the last working keyboard when every package fails to load.
        if !result.profiles.isEmpty || result.issues.isEmpty {
            // An empty panel must not displace a usable keyboard at launch.
            let imported = result.profiles.compactMap { profile -> PanelEditorProfile? in
                let panels = profile.panels.filter { !$0.visibleButtons.isEmpty }
                guard !panels.isEmpty else { return nil }
                return PanelEditorProfile(
                    id: profile.id,
                    displayName: profile.displayName,
                    panels: panels
                )
            }
            let next = imported + [BuiltInKeyboards.profile]
            if profiles != next { profiles = next }
        }
        setErrorDescription(result.issues.isEmpty ? nil : result.issues.joined(separator: "\n"))
    }

    // MARK: - Optional Panel Editor Directory
    private func handleLoadFailure(_ error: any Error) {
        lastFingerprint = nil
        // Panel Editor creates its directory only after a user saves a profile.
        let missing = (error as? CocoaError)?.code == .fileReadNoSuchFile
        let builtInsOnly = profiles.first?.id == BuiltInKeyboards.profile.id
        setErrorDescription(missing && builtInsOnly ? nil : error.localizedDescription)
    }

    private func setErrorDescription(_ next: String?) {
        if errorDescription != next { errorDescription = next }
    }

    private nonisolated static func fingerprint(in directoryURL: URL) -> [ProfileFileFingerprint]? {
        guard
            let packageURLs = try? FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else { return nil }
        let configs =
            packageURLs
            .filter { $0.pathExtension.caseInsensitiveCompare("ascconfig") == .orderedSame }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var entries: [ProfileFileFingerprint] = []
        entries.reserveCapacity(configs.count)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        for url in configs {
            let infoValues = try? url.appending(path: "Contents/Info.plist")
                .resourceValues(forKeys: keys)
            let defValues = try? url.appending(path: "Contents/Resources/PanelDefinitions.plist")
                .resourceValues(forKeys: keys)
            entries.append(
                ProfileFileFingerprint(
                    name: url.lastPathComponent,
                    infoModified: infoValues?.contentModificationDate,
                    infoSize: infoValues?.fileSize,
                    definitionsModified: defValues?.contentModificationDate,
                    definitionsSize: defValues?.fileSize
                )
            )
        }
        return entries
    }

    // MARK: - Automatic Selection
    nonisolated static func preferredPanel(
        in profiles: [PanelEditorProfile],
        forApplicationBundleIdentifier bundleIdentifier: String?,
        currentPanelIdentifier: String?
    ) -> PanelEditorPanel? {
        let orderedProfiles = profilesPrioritizingCurrentSelection(
            profiles,
            currentPanelIdentifier: currentPanelIdentifier
        )

        if let bundleIdentifier,
            let associatedPanel = orderedProfiles.lazy
                .flatMap(\.panels)
                .first(where: { panel in
                    panel.associatedApplicationBundleIdentifiers.contains { associatedIdentifier in
                        associatedIdentifier.caseInsensitiveCompare(bundleIdentifier)
                            == .orderedSame
                    }
                })
        {
            return associatedPanel
        }

        // Application-specific panels take precedence, but both built-ins are persistent
        // choices, even when an imported profile has a default home panel.
        if let currentPanelIdentifier, let currentProfile = orderedProfiles.first,
            currentProfile.id == BuiltInKeyboards.profile.id,
            let builtIn = currentProfile.panels.first(where: { $0.id == currentPanelIdentifier })
        {
            return builtIn
        }

        return orderedProfiles.lazy
            .flatMap(\.panels)
            .first(where: \.isDefaultHomePanel)
            ?? orderedProfiles.lazy.flatMap(\.panels).first
    }

    private nonisolated static func profilesPrioritizingCurrentSelection(
        _ profiles: [PanelEditorProfile],
        currentPanelIdentifier: String?
    ) -> [PanelEditorProfile] {
        guard
            let currentPanelIdentifier,
            let currentProfileIndex = profiles.firstIndex(where: { profile in
                profile.panels.contains { $0.id == currentPanelIdentifier }
            })
        else {
            return profiles
        }

        var orderedProfiles = profiles
        let currentProfile = orderedProfiles.remove(at: currentProfileIndex)
        orderedProfiles.insert(currentProfile, at: 0)
        return orderedProfiles
    }

    // MARK: - Location
    private nonisolated static var defaultProfilesDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/com.apple.AssistiveControl")
    }
}

// MARK: - ProfileFileFingerprint
private nonisolated struct ProfileFileFingerprint: Equatable, Sendable {
    let name: String
    let infoModified: Date?
    let infoSize: Int?
    let definitionsModified: Date?
    let definitionsSize: Int?
}

// MARK: - BackgroundReloadOutcome
private nonisolated enum BackgroundReloadOutcome: Sendable {
    case unchanged
    case loaded(PanelEditorProfileLoadResult, [ProfileFileFingerprint]?)
    case failed(any Error)
}
