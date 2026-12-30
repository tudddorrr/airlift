// sources: src/AirPlayFeatures.swift

import Foundation

@main
struct FeatureCheck {
    static func main() {
        expect(parseAirPlayFeatures("0x4A7FCA00,0x3C354BD0") == 0x3C354BD04A7FCA00, "parse two-word features")
        expect(parseAirPlayFeatures("0x1234") == 0x1234, "parse one-word features")
        expect(parseAirPlayFeatures(",") == 0, "comma-only features")
        expect(parseAirPlayFeatures(nil) == 0, "nil features")
        expect(parseAirPlayFeatures("not-hex") == 0, "invalid features")

        expect(supportsAirPlay2(features: "0x4A7FCA00,0x3C354BD0"), "HomePod features have AirPlay 2 bits")
        expect(supportsAirPlay2(features: "0x00000000,0x00000040"), "bit 38 marks AirPlay 2")
        expect(supportsAirPlay2(features: "0x00000000,0x00010000"), "bit 48 marks AirPlay 2")
        expect(!supportsAirPlay2(features: "0x00000000,0x00000001"), "plain AirPlay 1 features rejected")
        expect(!supportsAirPlay2(features: nil), "no features rejected")

        expect(
            requiresNativeAirPlay2(features: "0x7F8AD0,0x38BCF46", flags: "0x244"),
            "legacy pairing flag forces native AirPlay 2"
        )
        expect(
            requiresNativeAirPlay2(features: "0x4A7FCFD5,0x38174FDE", flags: "0x204"),
            "legacy pairing flag on another receiver forces native AirPlay 2"
        )
        expect(
            !requiresNativeAirPlay2(features: "0x4A7FCA00,0x3C354BD0", flags: "0x80404"),
            "HomePod stays on the engine route"
        )
        expect(
            !requiresNativeAirPlay2(features: "0x00000000,0x00000001", flags: "0x200"),
            "legacy flag without pairing bits stays on the engine route"
        )
        expect(!requiresNativeAirPlay2(features: nil, flags: nil), "missing txt stays on the engine route")
        print("feature checks passed")
    }
}
