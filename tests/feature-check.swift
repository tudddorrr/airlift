import Foundation

@main
struct FeatureCheck {
    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            FileHandle.standardError.write(Data("feature check failed: \(message)\n".utf8))
            exit(1)
        }
    }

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
        print("feature checks passed")
    }
}
