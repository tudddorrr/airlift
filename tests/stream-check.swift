import Foundation

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data("stream check failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
struct StreamCheck {
    static func main() {
        let connect = Streamer.failureMessage(
            for: "[STATUS] error code=connect_failed http=0 detail=\"No route to the device\"",
            speakerName: "Study"
        )
        expect(connect == "Check that Study is on the same network.", "connect failure uses the speaker name")

        let other = Streamer.failureMessage(
            for: "[STATUS] error code=auth_required http=0 detail=\"device requires a password\"",
            speakerName: "Study"
        )
        expect(other == "device requires a password", "other errors use the detail")

        let fallback = Streamer.failureMessage(
            for: "[STATUS] error code=start_failed http=0 detail=\"\"",
            speakerName: "Study"
        )
        expect(fallback == "The stream failed.", "empty detail falls back")

        print("stream checks passed")
    }
}
