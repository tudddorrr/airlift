// sources: src/Theme.swift
// frameworks: AppKit SwiftUI

import Foundation
import SwiftUI

@main
struct SpeakerKindCheck {
    static func main() {
        expect(speakerKindIconColor(kindSelected: true, rowSelected: true) == Palette.accent, "selected row's chosen kind uses the accent")
        expect(speakerKindIconColor(kindSelected: false, rowSelected: true) == Palette.icon, "selected row's other kind stays in the icon tone")
        expect(speakerKindIconColor(kindSelected: true, rowSelected: false) == Palette.icon, "unselected row's chosen kind stays in the icon tone")
        expect(speakerKindIconColor(kindSelected: false, rowSelected: false) == Palette.icon, "unselected row's other kind stays in the icon tone")

        print("speaker kind checks passed")
    }
}
