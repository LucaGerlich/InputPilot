import Testing
@testable import InputPilot

/// Runs against the real Text Input Sources API of the machine under test.
@MainActor
struct InputSourceServiceTests {
    // Selectable, enabled on most Macs, but not keyboard layouts: mapping a
    // keyboard to one opened the emoji viewer or dictation on every switch.
    private let paletteSourceIds: Set<String> = [
        "com.apple.CharacterPaletteIM",
        "com.apple.inputmethod.ironwood",
        "com.apple.PressAndHold",
        "com.apple.inputmethod.EmojiFunctionRowItem"
    ]

    @Test
    func onlyKeyboardInputSourcesAreOffered() {
        let service = InputSourceService()
        let enabledIds = Set(service.listEnabledInputSources().map(\.id))

        // Every Mac has at least one keyboard layout enabled; an empty list
        // would make the checks below pass for the wrong reason.
        #expect(!enabledIds.isEmpty)
        #expect(enabledIds.isDisjoint(with: paletteSourceIds))
        #expect(paletteSourceIds.allSatisfy { !service.existsEnabledInputSource(id: $0) })
    }

    /// A mapping to a layout that was removed in System Settings has to show
    /// its name. At least one of these is not enabled on any sensible Mac.
    @Test
    func layoutsThatAreNotEnabledStillHaveAName() throws {
        let service = InputSourceService()
        let disabledId = try #require([
            "com.apple.keylayout.Icelandic",
            "com.apple.keylayout.Maltese",
            "com.apple.keylayout.Welsh"
        ].first { !service.existsEnabledInputSource(id: $0) })

        let name = try #require(service.installedInputSourceName(id: disabledId))
        #expect(name != disabledId)
        #expect(service.installedInputSourceName(id: "com.apple.keylayout.DoesNotExist") == nil)
    }
}
