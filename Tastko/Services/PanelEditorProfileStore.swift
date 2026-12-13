import Foundation
import Observation

// MARK: - PanelEditorProfileStore
@Observable
@MainActor
final class PanelEditorProfileStore {
    static let shared = PanelEditorProfileStore()

    private(set) var profiles: [PanelEditorProfile] = [] {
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
    private var cachedPanelIDs: [String] = []
    @ObservationIgnored
    private var lastFingerprint: [ProfileFileFingerprint]?
    @ObservationIgnored
    private var reloadTask: Task<Void, Never>?

    var panels: [PanelEditorPanel] {
        _ = profiles
        return cachedPanels
    }

    var panelIDs: [String] {
        _ = profiles
        return cachedPanelIDs
    }

    func panel(withID id: String) -> PanelEditorPanel? {
        _ = profiles
        return cachedPanelsByID[id]
    }

    private func rebuildPanelCache() {
        let allPanels = profiles.flatMap(\.panels)
        cachedPanels = allPanels
        cachedPanelIDs = allPanels.map(\.id)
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
        reload()
    }

    // MARK: - Loading
    func reload() {
        do {
            let directoryURL = profilesDirectoryURL
            let result = try PanelEditorProfileImporter.loadProfiles(in: directoryURL)
            lastFingerprint = Self.fingerprint(in: directoryURL)
            apply(result: result)
        }
        catch {
            lastFingerprint = nil
            setErrorDescription(error.localizedDescription)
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
                    return .failed(error.localizedDescription)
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
            case .failed(let message):
                self.lastFingerprint = nil
                self.setErrorDescription(message)
                completion?()
            }
        }
    }

    private func apply(result: PanelEditorProfileLoadResult) {
        // Keep the last working keyboard when every package fails to load.
        if (!result.profiles.isEmpty || result.issues.isEmpty) && profiles != result.profiles {
            profiles = result.profiles
        }

        if !result.issues.isEmpty {
            setErrorDescription(result.issues.joined(separator: "\n"))
        }
        else {
            setErrorDescription(
                cachedPanels.isEmpty
                    ? "Create a keyboard panel in macOS Panel Editor, then reload profiles."
                    : nil
            )
        }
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
    case failed(String)
}
