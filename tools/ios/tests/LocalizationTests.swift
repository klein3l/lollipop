// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import Foundation

@main
struct LocalizationTests {
    static func main() throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1])
        let italian = Bundle(path: resources.appending(path: "it.lproj").path)!
        let french = Bundle(path: resources.appending(path: "fr.lproj").path)!
        let english = Bundle(path: resources.appending(path: "en.lproj").path)!
        precondition(L10n.text("Cancel", bundle: italian) == "Annulla")
        precondition(L10n.text("Cancel", bundle: french) == "Annuler")
        precondition(L10n.text("Cancel", bundle: english) == "Cancel")
        precondition(
            L10n.text("A screenshot could not be captured.", bundle: italian)
                == "A screenshot could not be captured.")
        precondition(
            L10n.text("A future untranslated label", bundle: french)
                == "A future untranslated label")
        let slot = String(format: L10n.text("Slot %lld", bundle: italian), arguments: [Int64(7)])
        precondition(slot.contains("7") && !slot.contains("%"))
        let joined = String(format: L10n.text("%@ joined", bundle: italian), arguments: ["Player"])
        precondition(joined.contains("Player") && !joined.contains("%@"))
        let preferred = Bundle.preferredLocalizations(
            from: ["en", "pt-BR", "it"], forPreferences: ["pt-BR"])
        precondition(preferred == ["pt-BR"])
        print(
            "PASS: native language lookup, regional selection, English fallback, and translated formats"
        )
    }
}
