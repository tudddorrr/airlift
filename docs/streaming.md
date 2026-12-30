# Streaming

Airlift streams the picked source to the picked AirPlay 2 or Cast speaker. Capture and format conversion are shared. Each protocol owns its own transport.

## Engine and PCM format

- `cliairplay` is bundled in `Contents/Resources`. `scripts/fetch-engine.sh` pins its version and verifies the release checksum. The app never reads a PATH install.
- The engine is `music-assistant/airplay-cli`. AirPlay 1 speakers are out of scope.
- The engine reads raw interleaved PCM on stdin. Airlift sends one fixed stereo 16-bit 44100 Hz format to both protocols. AirPlay 2 expects a fixed rate and stereo, and one fixed format lets the engine keep playing when the source changes.
- The converter takes the device audio and produces the shared output format: mono duplicates to both channels, wider devices keep the first two channels, and other rates resample. It fades in at capture start and after sustained silence so pauses and resumes do not pop.
- Cast plays from a local HTTP server that serves an endless WAV stream of the same PCM. The response uses `Content-Type: audio/wav` and a 44-byte WAV header with `0xFFFFFFFF` RIFF and data sizes. It has no `Content-Length`. The server listens on the local address toward the speaker and drops connections from any other peer. It accepts a receiver fetch and a new fetch after a reconnect.

## Routing and start

- `cliairplay` does not discover speakers. Airlift resolves the picked Bonjour service to IPv4 and passes the numeric IP. A hostname alone can route differently because the engine fetches device info and can pick another route.
- The engine runs AirPlay 2 with NTP timing and receives the speaker's TXT records. NTP avoids relying on PTP ports, and TXT records keep the engine's route matching in line with Apple's sender.
- Receivers whose TXT sets the legacy pairing flag (bit 0x200) while advertising AirPlay 2 pairing get `--ap2-native`. The engine's default route sends them to the RAOP-compat flow, which some receivers reject with 403.
- Capture starts after the engine reports connected, and PCM feeds stdin as soon as capture starts. At connect, Airlift sets the speaker volume. After the engine also reports audio buffered, Airlift schedules `ACTION=START` for a moment just ahead. The start instant is scheduled, not immediate. Failed connect attempts and retries never open the microphone.
- HomePod adds fixed buffering and end-to-end latency. Do not describe the stream as lip-synced for video.
- Cast connects to the speaker over TLS on port 8009 with certificate checks off for the local device. It connects to `receiver-0`, launches the Default Media Receiver (`CC1AD845`), and connects to the app transport. It sets the receiver volume and loads `http://<local-ip>:<port>/stream.wav` with `contentType` `audio/wav` and `streamType` `LIVE`. Capture starts when the receiver session is ready. A `PING` heartbeat keeps the connection alive. After the media loads, Airlift sends a `PLAY` command to cut the Default Media Receiver live buffer delay. The media URL path still buffers several seconds. Do not describe the Cast stream as lip-synced either.

## States and errors

- The route strip between the source and speaker tiles stays visible in every state except Missing permissions. Idle shows static bars, connecting pulses them, and lifting shows the live waveform and plane.
- The menu bar mark animates while connecting and lifting. Connecting pulses its three dots center-out, and lifting drives its three bars from live audio levels with a pulsing wave and a plane bob. The bars keep moving when the audio level is steady. Reduce Motion keeps the static connecting or lifting mark. Idle and lost marks stay static, and Stop returns the menu bar to the idle mark immediately.
- Start lifting shows the connecting pulse until the engine reports playing, then the bars morph to the live waveform and the plane starts from the source icon. Stop lifting ends the stream and runs the stop animation.
- Picking another source while streaming swaps the capture and converter without restarting the output. Picking a source with no input channels stops the active output and waits for an input. A format change on the selected device rebuilds capture and converter. Device removal stops the stream and shows `<name> disconnected`, then selects the first source. Losing the selected device's input channels stops the stream and shows `<name> has no audio input`.
- Picking another speaker restarts the stream on that speaker.
- `[STATUS] receiver_closed` means another sender took the speaker. Airlift stops capture, restores mute and shows Connection lost with Reconnect. It never reconnects automatically because that fights the other sender.
- A Cast receiver `CLOSE`, a receiver app change, an idle media status after playback, or a closed Cast connection maps to Connection lost. Airlift closes the Cast connection and local listener, stops capture, restores mute and shows Reconnect. It never reconnects automatically because that fights the other sender.
- A `[STATUS] error` line stops capture and shows Failed to stream audio. A network connect failure during the initial connect retries briefly while Local Network permission settles, then shows network guidance. Other errors show the engine detail text. A blocked Local Network browse falls through to the Missing permissions card. Start lifting retries.
- A Cast connect failure during the initial connect shows network guidance and retries the same way. A Cast launch or media load failure stops capture and shows Failed to stream audio. A launch with no reply after 15 seconds counts as a launch failure. A Cast device that asks for on-screen approval waits up to 90 seconds. Denial or timeout shows `Approve the cast request on the speaker`.
- An engine exit without a status error maps network failure lines to network guidance. Other exits show an unexpected stream end, with the status when nonzero. Changing the source or speaker clears a failed strip until Start lifting runs again.

## Volume

- Airlift owns one speaker level, persists it and sends it to the active output on connect and on every change while a run is active.
- Airlift does not adopt the receiver's current volume, so the slider shows Airlift's stored value and applies it when the stream connects. Changes made while idle take effect on the next connection.
- Cast maps the stored 0 to 100 level to the receiver scale by dividing by 100.
- The volume row sits above the speaker list and shows whenever a speaker is selected and permissions are granted.

## Stop, quit and log

- AirPlay stop sends `ACTION=STOP`, closes stdin and escalates to terminate and kill if the engine does not exit. Quit kills the engine immediately and waits, so no child stays running after quit. Replacing an engine during a speaker switch terminates the old child off the main thread.
- Cast stop sends media `STOP` and receiver `STOP`, closes the TLS connection and stops the local HTTP listener and its client connections. Quit closes the connection and listener immediately, so no stream stays open.
- Every engine line and Cast session event is appended with a timestamp to the [session log](../README.md#diagnostics), along with spawn, exit, connection and command lines.
