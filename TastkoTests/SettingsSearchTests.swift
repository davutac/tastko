import Testing

@testable import Tastko

// MARK: - Settings Search Tests
struct SettingsSearchTests {
    // MARK: - Section Headings
    @Test(arguments: SettingsSection.allCases)
    func sectionTitlesOpenTheCorrespondingSection(_ section: SettingsSection) {
        #expect(SettingsSection.matching(section.rawValue).first == section)
    }

    // MARK: - Ranking
    @Test func headingMatchesPrecedeRelatedControls() {
        #expect(SettingsSection.matching("dwell time") == [.pointer, .hotCorner])
        #expect(SettingsSection.matching("lock").first == .lockScreen)
        #expect(SettingsSection.matching("model").first == .provider)
        #expect(SettingsSection.matching("mechanical") == [.keys, .sounds])
    }

    // MARK: - Keywords
    @Test func matchesPrefixesAcrossLabelsAndCatalogs() {
        #expect(SettingsSection.matching("  RIGHT-click ") == [.presses])
        #expect(SettingsSection.matching("auto hide") == [.window])
        #expect(SettingsSection.matching("rose pine") == [.themes])
        #expect(SettingsSection.matching("cherry mx") == [.sounds])
        #expect(SettingsSection.matching("typ punct") == [.writing])
        #expect(SettingsSection.matching("apple intell") == [.provider])
    }

    // MARK: - Gallery Navigation
    @Test func handlesOptionsWithAndWithoutSectionNames() {
        #expect(SettingsSection.themes.galleryOption(matching: "rose pine") == "Rosé Pine")
        #expect(SettingsSection.themes.galleryOption(matching: "theme github") == "GitHub")
        #expect(SettingsSection.keys.galleryOption(matching: "bold") == "Bold")
        #expect(SettingsSection.keys.galleryOption(matching: "corners") == nil)
    }

    // MARK: - Catalog Entries
    @Test func allDisplayedNamesAreSearchable() {
        for theme in KeyboardTheme.all {
            #expect(SettingsSection.matching(theme.name).contains(.themes))
            #expect(SettingsSection.themes.galleryOption(matching: theme.name) == theme.name)
        }
        for style in KeycapStyle.allCases {
            #expect(SettingsSection.matching(style.title).contains(.keys))
            #expect(SettingsSection.keys.galleryOption(matching: style.title) == style.title)
        }
        for sound in ButtonSound.allCases {
            #expect(SettingsSection.matching(sound.title).contains(.sounds))
        }
    }

    // MARK: - Nonmatches
    @Test func excludesUnrelatedSectionsAndEmptyQueries() {
        #expect(!SettingsSection.matching("ai").contains(.sounds))
        #expect(SettingsSection.matching("dwell punctuation").isEmpty)
        #expect(SettingsSection.matching("   -  ").isEmpty)
    }
}
