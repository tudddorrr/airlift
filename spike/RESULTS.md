# Phase 1 results

Run on 2026-12-18.

- macOS 27.0.1 (26A434), arm64, Xcode 27.3.
- Engine: `cliairplay` v0.5.30, `cliairplay-macos-arm64`, sha256 `0e0341c3e37e169e576f8243cff599cf592f9e034ebf34a692b998ab7965215c` verified against `SHA256SUMS`.
- Receiver: `Study` (`AudioAccessory5,1`, `osvers=27.2.1`) at `192.168.1.115:7000`.
- Default output device: `BuiltInSpeakerDevice` (`MacBook Pro Speakers`, 44.1 kHz).

Build and fetch:

```
./spike/fetch-engine.sh
./spike/build.sh
```

Artifacts: `spike/tone`, `spike/tap-test`, `spike/spike-app.app`, `spike/bin/cliairplay`.

## Phase 1 check

- `tone` plays on the HomePod: `./spike/tone --host Study.local --seconds 4 --timing ntp` exited 0 with `[STATUS] started ... at_unix_ms=1797601337923`, `[STATUS] playing elapsed_ms=6` through `elapsed_ms=5011`, `[STATUS] stopped`, `summary: started=true errors=0`.
- `spike-app` plays on the HomePod: direct launch (`./spike/spike-app.app/Contents/MacOS/spike-app --autostart --host Study.local`) logged `spawned pid=1703`, `[STATUS] connected`, `[STATUS] started`, `[STATUS] playing elapsed_ms=6` and `1004`. After `pkill -TERM -x spike-app`, `pgrep -lf 'cliairplay|spike-app'` printed nothing. An `open` launch with Local Network granted also played (question 2); a rebuild reset that grant (question 2).
- `tap-test` captures non-zero PCM while Music plays: `./spike/tap-test --app Music --seconds 3` exited 0 with non-zero peaks on both aggregate setups (see question 1).
- Aggregate setup that delivered callbacks: both tap-only and tap plus default output delivered; tap-only is the setup to use (details below).

Playing status comes from `cliairplay` receiver acknowledgements; I did not measure acoustic output at the HomePod.

## Open questions

### 1. Which tap aggregate-device setup reliably delivers IOProc callbacks on macOS 27?

Both setups delivered callbacks on macOS 27.0.1 while Music played. Tap-only delivered more frames and needs no output subdevice, so use it and skip the fallback.

Command:

```
./spike/tap-test --app Music --seconds 3
```

Output (`/tmp/tap-test.log`):

```
target app: Music pids=99953
matched process objects: 122
default output device UID: BuiltInSpeakerDevice
=== mode=tap ===
mode=tap tap=124 aggregate=125
mode=tap input format: rate=48000.0 channels=2 bits=32 bytesPerFrame=8 format=float
mode=tap t=1s callbacks=90 frames=46080 peak=0.0751
mode=tap t=2s callbacks=94 frames=48128 peak=0.0751
mode=tap t=3s callbacks=94 frames=48128 peak=0.0751
mode=tap result: callbacks=278 frames=142336 peak=0.0751
=== mode=tap+output ===
mode=tap+output tap=127 aggregate=128
mode=tap+output input format: rate=48000.0 channels=2 bits=32 bytesPerFrame=8 format=float
mode=tap+output result: callbacks=257 frames=131584 peak=0.0751
=== summary ===
mode=tap created=yes callbacks=278 frames=142336 peak=0.0751
mode=tap+output created=yes callbacks=257 frames=131584 peak=0.0751
```

When Music was open but not playing, both modes created their devices and printed `callbacks=0 frames=0 peak=0.0000` for 2 seconds (`/tmp/final-tap.log`). Callbacks arrived only after playback started (`./spike/tap-test --app Music --seconds 2` then printed `callbacks=186 frames=95232 peak=0.4418` for tap and `callbacks=170 frames=87040 peak=0.4418` for tap+output).

Setup used by `tap-test`:

- `CATapDescription(stereoMixdownOfProcesses: [processObjectID])`, `isPrivate = true`, `isProcessRestoreEnabled = true`, mute behavior `0` (unmuted).
- Private aggregate dictionary: `uid`, `name`, `private=1`, `tapautostart=1`, `taps=[{uid: <tap UUID>, drift=1, "drift quality": 0x60}]`.
- Tap-only has no subdevices.
- Tap+output adds `subdevices=[{uid: default output device UID, drift=1, "drift quality": 0x60}]`, `master=<UID>`, `clock=<UID>`.
- `AudioDeviceCreateIOProcIDWithBlock` on a serial queue, then `AudioDeviceStart`.

TCC behavior observed for `tap-test`:

```
log show --last 3m --style compact --predicate 'process == "tccd"'
```

Output excerpt:

```
service="kTCCServiceAudioCapture"
... attribution={responsible={TCCDProcess: identifier=com.stablyai.orca ...}, accessing={TCCDProcess: identifier=tap-test, pid=156, ... binary_path=.../spike/tap-test}}
```

I ran `tap-test` from the terminal, so it inherited the terminal host's `kTCCServiceAudioCapture` grant; no prompt appeared. The service checked is Audio Capture, not Screen Recording. A standalone app bundle will need its own grant and `NSAudioCaptureUsageDescription`.

### 2. How does the Local Network permission prompt behave for a binary spawned by a signed app? Verify whether the app or the child owns the prompt.

The app owns the prompt. The child inherits the app's permission and gets blocked until the app is allowed.

Command, first launch before permission was granted:

```
open spike/spike-app.app --args --autostart --host Study.local
```

Output (`~/Library/Logs/Airlift/spike-app.log` and unified log):

```
[13:43:25.612] stderr: [AP2] Cannot connect to 192.168.1.115:7000: No route to host
[13:43:26.615] stderr: [STATUS] error code=connect_failed http=0 detail="No route to the device. macOS may be blocking local network access for this program: allow it in the macOS prompt or under System Settings > Privacy & Security > Local Network"
[13:43:26.655] cliairplay exited status=1
```

```
log show --start '2026-12-18 13:43:56' --end '2026-12-18 13:43:59' --style compact --predicate 'process == "nehelper"'
```

Output excerpt:

```
Local network allowed by preference for spike-app (com.tudor.airlift.spike), but received prompt. Clearing cached UUIDs and restarting session.
```

```
log show --start '2026-12-18 13:44:30' --end '2026-12-18 13:44:32' --style compact --predicate 'process == "tccd"'
```

Output excerpt:

```
attribution={responsible={TCCDProcess: identifier=com.tudor.airlift.spike, pid=99662 ... binary_path=.../spike/spike-app.app/Contents/MacOS/spike-app}, ...}
```

A later launch with permission granted connected and played:

```
open spike/spike-app.app --args --autostart --host Study.local
```

```
[13:44:31.469] spawned pid=99669: cliairplay ...
[13:44:31.913] stderr: [STATUS] connected
[13:44:31.961] stderr: [STATUS] started requested_unix_ms=1797601472911 at_unix_ms=1797601472911
[13:44:32.914] stderr: [STATUS] playing elapsed_ms=6
```

Notes: `cliairplay` waits 1 second (its `LOCAL_NETWORK_PROMPT_MS`) for the prompt before reporting the Local Network detail. The app's own `NWBrowser` for `_airplay._tcp` listed `Study`, `Tudor's MacBook Pro`, and earlier `[LG] webOS TV OLED48C5ELB` on the same run. Because macOS attributes the prompt to the app bundle, the final app must request Local Network permission before spawning the engine.

The grant did not survive a rebuild of `spike-app.app`. After the last `./spike/build.sh`, `open spike/spike-app.app --args --autostart --host Study.local` failed again with the same `No route to the device` detail at `13:47:44`, while launching `./spike/spike-app.app/Contents/MacOS/spike-app --autostart --host Study.local` directly from the terminal connected and played at `13:47:52`. `log show --start '2026-12-18 13:44:19' --end '2026-12-18 13:44:20' --style compact --predicate 'process == "tccd"'` shows that direct launch attributed the request to `responsible={... identifier=com.stablyai.orca ...}` while every `open` launch attributed it to `com.tudor.airlift.spike`. Plan for a permission request and a retry after Allow in the app.

### 3. Does the HomePod need PTP on the user's network? If NTP works, avoid privileged ports entirely.

NTP works on this network. The HomePod does not need PTP. Use `--timing ntp` in the app to avoid UDP 319/320.

Command:

```
./spike/tone --host Study.local --seconds 4 --timing ntp
```

Output (`/tmp/tone-ntp.log`):

```
[STATUS] route protocol=airplay2 flow=native timing=ntp buffered=0
[AP2] auto-selected: native AP2, transient, realtime; timing=NTP; features=0x0; flags=0x0; bitdepth=16
[HAP] Transient pair-setup completed successfully
[STATUS] audio buffered_ms=92
[STATUS] started requested_unix_ms=1797601337923 at_unix_ms=1797601337923
[STATUS] playing elapsed_ms=6
[STATUS] playing elapsed_ms=5011
[STATUS] stopped
summary: started=true errors=0
```

PTP also worked here and bound UDP 319/320 without root:

```
./spike/tone --host Study.local --seconds 2 --timing ptp
```

Output (`/tmp/tone-ptp.log`):

```
[STATUS] route protocol=airplay2 flow=native timing=ptp buffered=0
[PTP] Engine started on UDP 319/320, clockID=1a2b3d4ea1b2c3d4, mcast=224.0.1.129, iface=default
[STATUS] clock_ready mode=ptp state=probing ...
[STATUS] clock_ready mode=ptp state=ready ...
[STATUS] playing elapsed_ms=6
[STATUS] playing elapsed_ms=3007
[STATUS] stopped
summary: started=true errors=0
```

Port check as uid 501:

```
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 319)); print("bind 319 ok as uid", __import__("os").getuid())'
```

```
bind 319 ok as uid 501
```

Automatic timing selection: with no `--txt`, `--timing auto` chose NTP; with the HomePod TXT record, it chose PTP.

```
./spike/tone --host Study.local --seconds 2 --timing auto --txt 'acl=0 deviceid=A6:1E:DD:F4:A4:E6 c=1 features=0x4A7FCA00,0x3C354BD0 flags=0x80404 model=AudioAccessory5,1 osvers=27.2.1 srcvers=1005.13.2 vv=1'
```

Output (`/tmp/tone-txt.log`):

```
[STATUS] route protocol=airplay2 flow=native timing=ptp buffered=0
[AP2] auto-selected: native AP2, transient, realtime; timing=PTP; features=0x3c354bd04a7fca00; flags=0x80404; bitdepth=16
[STATUS] started requested_unix_ms=1797601535621 at_unix_ms=1797601535621
[STATUS] playing elapsed_ms=6
summary: started=true errors=0
```

So if TXT auto-selection is wired up later, force `--timing ntp` to stay off privileged ports.

### 4. Does `cliairplay` auto-discover devices itself, or must the app always pass IP and TXT?

`cliairplay` does not discover devices. The app must resolve and pass the host IP. TXT is optional.

Command without a host:

```
./spike/bin/cliairplay --protocol airplay2 --port 7000 --cmdpipe /tmp/nope.fifo
```

Output (exit 1):

```
Usage: ./spike/bin/cliairplay [options] --cmdpipe <path> <host_ip>
```

Command with host IP and no TXT (all `tone` runs above), output (`/tmp/tone-ntp.log`):

```
[AP2] No TXT record given; using the receiver's own from /info
[STATUS] connected
```

The app therefore needs `getaddrinfo` (or `NWBrowser` resolution) for the chosen device and passes the numeric IP; TXT can be passed when discovered, but the run above proves IP-only works.

### 5. Will bundling a GPL-3.0 binary inside a notarized app pass signing and subsequent updates without issue?

Not fully answerable in Phase 1. Verified: the app bundle with `cliairplay` in `Contents/Resources` signs and verifies with the Apple Development identity.

Command:

```
codesign --verify --strict --verbose=2 spike/spike-app.app
```

Output:

```
spike/spike-app.app: valid on disk
spike/spike-app.app: satisfies its Designated Requirement
```

Notarization and updates need a Developer ID Application identity and `notarytool`; defer to Phase 4. `LICENSE` and `THIRD_PARTY_NOTICES.md` from the release assets must ship with the app in Phase 4.

### 6. What happens when the HomePod already has an active session from another device? Define the reconnect or takeover UX.

A second sender takes over. The first sender gets `[STATUS] receiver_closed` and exits 0 with no error.

Commands (two tones overlapping; B starts 3 seconds after A):

```
./spike/tone --host Study.local --seconds 6 --timing ntp > /tmp/takeover-a.log 2>&1 &
sleep 3
./spike/tone --host Study.local --seconds 2 --timing ntp > /tmp/takeover-b.log 2>&1
```

Output A (`/tmp/takeover-a.log`):

```
[580ms] stderr: [STATUS] started ...
[1541ms] stderr: [STATUS] playing elapsed_ms=6
[2542ms] stderr: [STATUS] playing elapsed_ms=1004
[3180ms] stderr: [STATUS] receiver_closed
[3424ms] cliairplay exited status=0
[3487ms] summary: started=true errors=0
```

Output B (`/tmp/takeover-b.log`):

```
[985ms] stderr: [STATUS] started ...
[1847ms] stderr: [STATUS] playing elapsed_ms=6
[2848ms] stderr: [STATUS] playing elapsed_ms=1004
```

Proposed UX for Phase 2/3: treat `receiver_closed` as "Another device took over", stop showing streaming state, and offer Reconnect. Starting a new session takes the speaker back. This was tested sender-to-sender between two `cliairplay` processes, not against an iPhone or Home app session.

## Other observations

- Transient pairing works with no PIN and no stored credentials. Every NTP run logged `[HAP] Performing HAP transient pair-setup...` then `[HAP] Transient pair-setup completed successfully`.
- WAV input works. `./spike/tone --host Study.local --wav /tmp/tone-660.wav --timing ntp` logged `wav: /tmp/tone-660.wav 2.00s`, `[STATUS] started`, `[STATUS] playing elapsed_ms=6..3007`, `[STATUS] stopped`, exit 0.
- `--protocol airplay2` without TXT already selected native transient AirPlay 2. `--ap2-native` was not needed.
- `cliairplay` status lines arrive on both stdout (route, capabilities, latency) and stderr (lifecycle, clock, playing, errors). The spike readers capture both.
