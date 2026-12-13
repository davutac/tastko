import Foundation
import Testing

@testable import Tastko

// MARK: - PanelEditorProfileStoreTests
@MainActor
struct PanelEditorProfileStoreTests {
    // MARK: - First Launch
    @Test func missingDirectoryNeedsNoSetupAndDiscoversLaterProfiles() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let profiles = directory.appending(path: "Profiles")
        let store = PanelEditorProfileStore(profilesDirectoryURL: profiles)

        #expect(!FileManager.default.fileExists(atPath: profiles.path))
        #expect(store.errorDescription == nil)
        #expect(store.profiles == [BuiltInKeyboards.profile])
        #expect(store.selectedPanel(for: nil) == BuiltInKeyboards.standard)
        #expect(store.selectedPanel(for: "unknown") == BuiltInKeyboards.standard)
        let largeID = BuiltInKeyboards.largeKeys.id
        #expect(store.selectedPanel(for: largeID) == BuiltInKeyboards.largeKeys)

        try writeProfile(in: profiles)
        await withCheckedContinuation { continuation in
            store.reloadIfChangedInBackground { continuation.resume() }
        }
        #expect(store.errorDescription == nil)
        #expect(store.selectedPanel(for: nil).name == "Fixture Panel")
        #expect(store.selectedPanel(for: largeID) == BuiltInKeyboards.largeKeys)
    }

    // MARK: - Empty Profiles
    @Test func emptyProfilesDoNotDisplaceBuiltIns() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)
        #expect(store.panels == BuiltInKeyboards.profile.panels)
        #expect(store.errorDescription == nil)
        try writeProfile(in: directory, empty: true)
        store.reload()
        #expect(store.panels == BuiltInKeyboards.profile.panels)
        #expect(store.errorDescription == nil)
    }

    // MARK: - Application Associations
    @Test func appSpecificLayoutTemporarilyOverridesBuiltInChoice() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeProfile(in: directory)
        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)
        let largeID = BuiltInKeyboards.largeKeys.id
        let associated = PanelEditorProfileStore.preferredPanel(
            in: store.profiles,
            forApplicationBundleIdentifier: "com.example.Editor",
            currentPanelIdentifier: largeID
        )
        #expect(associated?.name == "Fixture Panel")
        let other = PanelEditorProfileStore.preferredPanel(
            in: store.profiles,
            forApplicationBundleIdentifier: "com.example.Other",
            currentPanelIdentifier: largeID
        )
        #expect(other == BuiltInKeyboards.largeKeys)
    }

    // MARK: - Loading
    @Test func malformedPackageDoesNotHideValidProfiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeProfile(in: directory)
        try FileManager.default.createDirectory(
            at: directory.appending(path: "Broken.ascconfig"),
            withIntermediateDirectories: true
        )

        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)

        #expect(store.panels.map(\.name) == ["Fixture Panel", "Standard", "Large Keys"])
        #expect(store.errorDescription?.contains("Broken.ascconfig") == true)
    }

    @Test func failedReloadKeepsLastWorkingKeyboardAndRecovers() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let definitionsURL = try writeProfile(in: directory)
        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)
        let originalPanels = store.panels
        try Data("Invalid property list".utf8).write(to: definitionsURL)

        store.reload()

        #expect(store.panels == originalPanels)
        #expect(store.errorDescription != nil)

        try writeProfile(in: directory, panelName: "Updated Panel")
        store.reload()

        #expect(store.panels.map(\.name) == ["Updated Panel", "Standard", "Large Keys"])
        #expect(store.errorDescription == nil)
    }

    @Test func removingAllProfilesFallsBackToStandard() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeProfile(in: directory)
        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)
        try FileManager.default.removeItem(at: directory.appending(path: "Fixture.ascconfig"))

        store.reload()

        #expect(store.panels == BuiltInKeyboards.profile.panels)
        #expect(store.selectedPanel(for: "FIXTURE::PANEL") == BuiltInKeyboards.standard)
        #expect(store.errorDescription == nil)
    }

    @Test func directoryReadFailureKeepsLastWorkingKeyboard() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeProfile(in: directory)
        let store = PanelEditorProfileStore(profilesDirectoryURL: directory)
        let originalPanels = store.panels
        try FileManager.default.removeItem(at: directory)

        store.reload()

        #expect(store.panels == originalPanels)
        #expect(store.errorDescription != nil)
    }

    // MARK: - Fixtures
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "TastkoProfileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @discardableResult
    private func writeProfile(
        in directory: URL,
        panelName: String = "Fixture Panel",
        empty: Bool = false
    ) throws -> URL {
        let contents = directory.appending(path: "Fixture.ascconfig/Contents")
        let resources = contents.appending(path: "Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = [
            "ASCConfigurationIdentifier": "FIXTURE", "ASCConfigurationDisplayName": "Fixture",
        ]
        let button: [String: Any] = [
            "ID": "A", "PanelObjectType": "Button", "Rect": "{{0, 0}, {40, 40}}",
            "Actions": [
                [
                    "ActionType": "ActionPerformKeyMacro",
                    "ActionParam": [
                        "Events": [
                            [
                                "ActionType": "ActionPressKeyCode",
                                "ActionParam": ["USBKeyCode": 4],
                            ]
                        ]
                    ],
                ]
            ],
        ]
        let definitions: [String: Any] = [
            "Panels": [
                "PANEL": [
                    "Name": panelName, "Rect": "{{0, 0}, {200, 100}}",
                    "ShowPanelLocationString": "DefaultHomePanel",
                    "AssociatedApplications": [["ApplicationBundleID": "com.example.Editor"]],
                    "PanelObjects": empty ? [] : [button],
                ]
            ]
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        let definitionsURL = resources.appending(path: "PanelDefinitions.plist")
        try PropertyListSerialization.data(fromPropertyList: definitions, format: .xml, options: 0)
            .write(to: definitionsURL)
        return definitionsURL
    }
}
