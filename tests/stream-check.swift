import Foundation

@main
struct StreamCheck {
    static func main() {
        let connect = Streamer.failureMessage(
            for: "[STATUS] error code=connect_failed http=0 detail=\"No route to the device\"",
            speakerName: "Study"
        )
        expect(connect == "Check that Study is on the same network", "connect failure uses the speaker name")

        let other = Streamer.failureMessage(
            for: "[STATUS] error code=auth_required http=0 detail=\"device requires a password\"",
            speakerName: "Study"
        )
        expect(other == "device requires a password", "other errors use the detail")

        let fallback = Streamer.failureMessage(
            for: "[STATUS] error code=start_failed http=0 detail=\"\"",
            speakerName: "Study"
        )
        expect(fallback == "The stream failed", "empty detail falls back")

        expect(
            Streamer.isNetworkFailure("[AP2] Realtime RTP send failed seq=5559 bytes=408: No route to host"),
            "route failure is detected"
        )
        expect(!Streamer.isNetworkFailure("[STATUS] playing elapsed_ms=1000"), "normal status is not a route failure")
        expect(Streamer.isNetworkGuidance("Check that Study is on the same network"), "network guidance is retried")
        expect(!Streamer.isNetworkGuidance("The stream failed"), "other failures are not retried")
        expect(Streamer.isFirstConnectLine("[STATUS] connected", alreadyConnected: false), "first connect emits connected")
        expect(!Streamer.isFirstConnectLine("[STATUS] connected", alreadyConnected: true), "duplicate connect is ignored")
        expect(!Streamer.isFirstConnectLine("[STATUS] playing", alreadyConnected: false), "other lines are not connects")
        expect(
            Streamer.exitMessage(status: 1, speakerName: "Study", networkFailure: true)
                == "Check that Study is on the same network",
            "route failure exit uses the network hint"
        )
        expect(
            Streamer.exitMessage(status: 1, speakerName: "Study", networkFailure: false)
                == "The stream ended unexpectedly (status 1)",
            "other non-zero exit shows the status"
        )
        expect(
            Streamer.exitMessage(status: 0, speakerName: "Study", networkFailure: false)
                == "The stream ended unexpectedly",
            "zero exit omits the status"
        )

        print("stream checks passed")
    }
}
