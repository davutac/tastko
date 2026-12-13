import AVFAudio
import Defaults
import Foundation

// MARK: - CustomButtonSoundStore
@MainActor
final class CustomButtonSoundStore {
    static let shared = CustomButtonSoundStore()

    /// Key sounds play on every press, so long clips are rejected.
    static let defaultMaximumDuration: TimeInterval = 1

    private let directory: URL
    private let preference: Defaults.Key<StoredButtonSound?>
    private let maximumDuration: TimeInterval
    private var cachedRawPreference: Data?
    private var hasCachedFileURL = false
    private var cachedFileURL: URL?

    // MARK: - Initialization
    init(
        directory: URL? = nil,
        preference: Defaults.Key<StoredButtonSound?>? = nil,
        maximumDuration: TimeInterval = CustomButtonSoundStore.defaultMaximumDuration
    ) {
        self.directory =
            directory
            ?? URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "Tastko", directoryHint: .isDirectory)
            .appending(path: "ButtonSounds", directoryHint: .isDirectory)
        self.preference = preference ?? .customButtonSound
        self.maximumDuration = maximumDuration
    }

    // MARK: - Saved Sound
    var fileURL: URL? {
        // `Defaults` stores Codable values as JSON `Data` or UTF-8 `String` in `suite`.
        // Checking the raw value avoids `JSONDecoder` + `NSString` bridging on every keypress.
        let raw = rawPreferenceBytes()
        if hasCachedFileURL, raw == cachedRawPreference {
            return cachedFileURL
        }
        let resolved: URL?
        if let sound = Defaults[preference],
            !sound.fileName.isEmpty,
            sound.fileName != ".",
            sound.fileName != "..",
            !sound.fileName.contains("/"),
            sound.fileName == (sound.fileName as NSString).lastPathComponent
        {
            resolved = directory.appending(path: sound.fileName)
        }
        else {
            resolved = nil
        }
        cachedRawPreference = raw
        cachedFileURL = resolved
        hasCachedFileURL = true
        return resolved
    }

    private func rawPreferenceBytes() -> Data? {
        let obj = preference.suite.object(forKey: preference.name)
        if let data = obj as? Data { return data }
        if let string = obj as? String { return Data(string.utf8) }
        return nil
    }

    // MARK: - Import
    func importSound(from source: URL) throws {
        let hasAccess = source.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { source.stopAccessingSecurityScopedResource() }
        }

        // Validate audio readability and duration before copying large files on disk.
        let sourcePlayer = try AVAudioPlayer(contentsOf: source)
        guard sourcePlayer.prepareToPlay() else { throw ImportError.unreadableAudio }
        guard sourcePlayer.duration <= maximumDuration else {
            throw ImportError.tooLong(maximumDuration)
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: UUID().uuidString)
            .appendingPathExtension(source.pathExtension)

        do {
            try fileManager.copyItem(at: source, to: destination)
        }
        catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }

        let previousURL = fileURL
        Defaults[preference] = StoredButtonSound(
            fileName: destination.lastPathComponent,
            displayName: source.lastPathComponent
        )
        hasCachedFileURL = false
        if let previousURL {
            try? fileManager.removeItem(at: previousURL)
        }
    }

    // MARK: - Import Error
    enum ImportError: LocalizedError, Equatable {
        case unreadableAudio
        case tooLong(TimeInterval)

        var errorDescription: String? {
            switch self {
            case .unreadableAudio:
                "This file could not be read as audio. Choose a different sound file."
            case .tooLong(let maximum):
                "Key sounds can be at most \(Self.format(maximum)) long. Choose a shorter sound file."
            }
        }

        private static func format(_ seconds: TimeInterval) -> String {
            Duration.seconds(seconds).formatted(.units(width: .wide))
        }
    }
}
