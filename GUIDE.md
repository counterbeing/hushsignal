# Hushsignal setup and testing

An independent iPhone and iPad client for Frigate. Watch live cameras and listen to several rooms at the same time. Requires iOS or iPadOS 17.4 or newer.

## Try it offline

Tap **Try offline demo** at sign-in. The two illustrated scenes use bundled H.264 video, different AAC chimes and short recordings. No account or network is needed. Tap **Exit demo** to return. See the [demo walkthrough and device checks](BETA.md). Run `swift Tools/Demo.swift` with FFmpeg installed to regenerate the six media resources.

## Using an iPad

The overview uses the available window. Two cameras stack in tall portrait windows and sit beside each other in landscape. Larger sets can use three columns. Narrow the window to return to a single column. Tap a tile for full-screen controls. Recordings use the full app window, with playback beside the timeline in landscape and above it in portrait or narrow windows.

To check with synthetic media, run `Flow/testTabletDemoOverviewViewerAndHistory` on a 13-inch iPad simulator. The test launches the bundled demo with audio output muted and attaches PNGs to the local test result. On hardware, resize the window during playback, check all four orientations and verify that pinned rooms continue when the app moves to the background.

## First run

1. Open **Hushsignal** and enter your authenticated Frigate HTTPS address, username and password. A placeholder address is `https://frigate.example:8971`. Allow Local Network access when prompted. Use a viewer account with only the cameras you need.
2. If the certificate is self-signed, compare its SHA-256 fingerprint against the server certificate from a trusted source. Only confirm an exact match. Signing out forgets the session and the optional pin. A trusted HTTPS certificate is recommended, especially for recordings.
3. Select **Settings → Show on monitor** to hide individual cameras. All discovered cameras start visible. Hiding one stops its video, sound and PiP, and removes it from swiping. **Choose cameras** restores access to settings when none are visible. The app stores server-specific exclusions as digests in its own preferences, separate from the session. Signing out leaves those preferences intact.
4. Tap any playing tile to expand its live view. The selected camera plays sound automatically. A committed swipe hands listening to the new camera. Pinned background listeners continue independently. Mute stays in effect while viewing that page. Leaving the viewer ends its temporary sound. Pinch the live picture to zoom up to 6× and drag with one finger to pan. Pinch back to 1× or tap the zoom indicator to reset. At 1×, drag sideways to slide between visible cameras. The chevrons work at any zoom level. Switching cameras resets the framing. Zoom changes only the view on this screen. PiP and saved frames keep the whole image. Reduce Motion switches without the sliding animation. Tap the video to hide controls. On supported devices, tap the PiP icon on the tile or in the viewer to float that video. Switching apps does not request PiP. To hear it outside the app, turn on **Headphones**.
5. Tap the viewer’s clock to open the camera’s recording history. Drag the timeline to scroll through 12 hours. Tap the timeline or activity rows to play a moment. The slider zooms around the selected time. Use the arrows for earlier and later 12-hour windows. The calendar button jumps to a date and local time with second precision. Native playback covers up to five continuous minutes, ending at a gap. Select another time to continue. **Stop live sound** turns off this camera’s live listener so recorded audio can play.

## Saving a snapshot

Open a live camera in full screen and tap the camera icon between the navigation and sound buttons. If the controls are hidden, tap the video first. The first save requests permission to **add** to Photos. The camera stays bound to the one you tapped even if you swipe away. Wait for **Saved to Photos** with the camera, stream name and actual pixel dimensions. If access is off, open Settings for Hushsignal and allow adding photos, then tap again. Storage and connection failures do not produce a success message.

- **Quality.** To offer the main stream alongside a smaller preview, map both in the camera’s [Frigate live streams](https://docs.frigate.video/configuration/live/). Hushsignal checks the mapped names available to the signed-in [viewer](https://docs.frigate.video/configuration/authentication/) over the existing authenticated video path. It can capture a video-only stream even if Auto chose another source for sound. It uses the camera ID when no mappings exist and also considers the actual playing camera-ID fallback. It never searches other cameras, the global go2rtc list or private camera URLs.
- **Timing.** The shutter waits for a new decodable keyframe. This can be a moment after the tap, plus any upstream delay. It cannot verify the camera’s internal capture time. The current picture keeps playing while a maximum of two sources are checked at once. The check covers up to six live sources with a seven-second collection deadline. Failed, unsupported, unverified or additional sources trigger a choice to save the available dimensions or cancel. With no usable frame the app saves nothing.
- **Format.** The app compares pixel counts rather than trusting labels. It decodes an H.264 or supported HEVC frame with VideoToolbox and passes an unscaled 8-bit sRGB PNG to Photos. No screenshot, overlays or upscaling. Video compression, source color conversion and the camera’s own stream settings limit detail. Sensor-native still resolution, HDR, and higher-resolution recording-only or unlisted streams are outside this path. The app limits frames to 24 megapixels, 8192 pixels per side and 8 MiB per compressed sample.
- **Freshness.** Frigate’s [latest image route](https://github.com/blakeblackshear/frigate/blob/v0.18.0/frigate/api/media.py#L158-L228) can return an older preview or a camera error image. [Event snapshots](https://docs.frigate.video/configuration/snapshots/) represent tracked objects. Both are excluded. The live MSE transport [negotiates fragmented video](https://github.com/AlexxIT/go2rtc/blob/v1.9.14/internal/mp4/ws.go) and supplies no ready-made still photo. Its authenticated WebSocket path works with the existing server port, cookie, certificate policy and proxy prefix. No additional RTSP access or admin account is needed.
- **Privacy.** Hushsignal uses [add-only access](https://developer.apple.com/documentation/photos/phaccesslevel/addonly) and submits [image data](https://developer.apple.com/documentation/photos/phassetcreationrequest/addresource(with:data:options:)) without reading the library. Success follows [PhotoKit’s completed change](https://developer.apple.com/documentation/photos/phphotolibrary/performchanges(_:completionhandler:)). Pending frames stay in memory. The app does not retain a separate photo or upload it. The device’s Photos settings, including iCloud Photos if enabled, apply to saved pictures. Signing out does not remove them.

## Password AutoFill on iPhone and iPad

1. In iOS Settings, open **General → AutoFill & Passwords**. Turn on **AutoFill Passwords and Passkeys** and enable **1Password**.
2. In Hushsignal, type the Frigate server address or tap the native **Paste** icon beside it. Tap **Next** to reach Username.
3. Tap **Passwords** above the keyboard. If it is missing, touch and hold the username or password field and choose **AutoFill → Passwords**. Search 1Password for your Frigate login and select it. Check the server address before approving the fill. **Allow Once** fills without permanently linking the item to this app.
4. Tap **Sign in** or use **Go** on the password keyboard. If a provider fills only one field, repeat the selection on the other field.

[Apple’s password credential](https://developer.apple.com/documentation/authenticationservices/aspasswordcredential) provides a username and password. The saved website address is a separate input in this form. The URL keyboard helps with typing. [Paste](https://developer.apple.com/documentation/swiftui/pastebutton) inserts text when tapped and leaves you in control of submission. Automatic site matching depends on the provider and on verified domain associations. This client accepts user-supplied servers and does not claim a server domain. The app never enumerates the vault. Its normal sign-in request sends the entered credentials directly to the chosen server. See [1Password for iOS](https://support.1password.com/ios-autofill/) and [Apple’s AutoFill workflow](https://developer.apple.com/documentation/security/about-the-password-autofill-workflow).

### Correcting a sign-in

If a sign-in fails, the current form keeps its username and masked password in memory. Correct the server address or credentials and tap **Sign in** again. Editing or pasting never submits the form. Closing the form after a successful sign-in discards both fields. Only the established server session and optional certificate pin can be saved in Keychain.

Check the host, port and base path before submitting. Use the final HTTPS address, including any reverse-proxy prefix, without a login page, query or fragment. A trailing slash is optional. Encoded path components and explicit ports are preserved. Hushsignal refuses redirects. A public, credential-free check of the Frigate sign-in route helps catch incorrect paths before submitting a password. It cannot prove who runs a server. Check the address and any certificate fingerprint separately. A proxy must allow the public login check. If that endpoint returns 401 or 404 on an older installation, the app checks whether the login endpoint explicitly permits POST in its HTTP 405 response to GET.

## Sound controls

| Current state | Tap speaker | Tap headphones |
| --- | --- | --- |
| Muted | Listen in app | Listen now and in background |
| Listening in app | Mute | Keep playing in background |
| Background on | Mute and clear background | Continue only in app |

Each camera uses at most one live audio output. The speaker shows the sound selection and the caption reports connection and playback status. Background listening turns on sound using the current audio route, including the built-in speaker. Check the output and volume before locking the phone. Background selections are independent across cameras. Settings offers **Stop all audio**.

On cameras with multiple sources, the slider icon selects a preferred stream for this session. Choosing a different source changes the video immediately and preserves any active audio listener. The viewer identifies the audio source if it differs from the video.

### Lock Screen status

Pin one or more cameras with **Headphones**. When Live Activities are allowed, a single card shows the listener count and up to three numbered rooms. Numbers follow the order of all cameras in Settings. Rooms needing attention take priority. The system receives numbers, state, counts, timing and random session identifiers. The card has no names, images, server addresses or push service. The Lock Screen or a paired display may be visible to others. You can turn Live Activities off in the system settings for Hushsignal.

A quiet room counts if decoded audio continues to reach Core Audio. A warning on the Dynamic Island, where available, indicates a room without verified progress or an out-of-date card. **Status unavailable** means the last update expired. iOS can delay changes. Open the app to check all rooms and the actual output route.

[Apple requires authentication and unlock](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities) before Lock Screen buttons can act. Use **Open** to return to Hushsignal. To stop all live sound, tap **Stop All**, then **Confirm Stop All** within 15 seconds. Changing pinned rooms cancels confirmation. Dismissing or disabling the card leaves the audio engine and recovery alone. The card ends just before the system’s eight-hour limit. To request a fresh card, turn off all pins and pin again.

### If a room stops playing

- **Playing** means Core Audio has consumed decoded samples. That confirms progress inside the app. Check the physical output and volume separately. **Playing · quiet** means samples kept arriving with almost no signal for 15 seconds. A quiet room stays selected and does not produce a loss sound.
- If a playing room disconnects, its caption shows **Not listening**, elapsed time since detection and a reconnect or output message. A stalled network stream may take four to five seconds to detect. Each room retains its own selection during retries, including temporary video-only responses. A socket opening, a codec offer, a video frame or a successful login cannot by itself restore **Playing**.
- After 1.4 seconds of detected loss, the app tries to play one short, descending sonar tone through the current output. Simultaneous losses share a cue within two seconds. The room must play steadily for five seconds to rearm it. Intentional mute, pause, stopping a room and a camera that has never played do not trigger it. A disabled output, an interruption or iOS suspension can prevent the sound. Always check the captions.
- Retries back off through 2, 4, 8, 16 and 30 seconds. A previously playing room holds the existing audio graph for up to 20 seconds during an outage. The app releases an idle graph after that window. With no running engine in the background, subsequent retry delays are 30 seconds if iOS allows execution. There is no artificial track to keep the process alive. Return to the app if playback does not recover.
- For [audio interruptions](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions), Hushsignal pauses and offers **Resume**. It can resume automatically when iOS permits, or retry on foreground return if no end notification arrived. If iOS advises against resuming or [headphones disconnect](https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes), check the active route and resume manually. A stopped engine after a [configuration change](https://developer.apple.com/documentation/avfaudio/avaudioengineconfigurationchangenotification) can restart with existing subscriptions. A persistent output failure falls back to retries.

## Reading the timeline

- The sea-glass lane groups recording fragments separated by at most ten seconds for readability. Only the actual recording intervals are playable. Activity labels stay separate. Orange marks recording segments with a positive motion count. Cyan marks segments with objects and object labels in review items. Purple marks review intervals with audio labels. Activity intervals indicate a segment or review window and may extend beyond the instant of detection. A review item may outlive the recording.
- Audio detection depends on the server configuration. A soundtrack alone does not produce an audio event. Missing review data is reported separately from empty responses. A gap in known coverage blocks playback there. If the coverage request fails, a manual jump can still check that moment.

## Playback and limits

- The monitor and full-screen pager share a video-only WebSocket and one display layer per active camera. The grid releases off-screen feeds as its visibility changes (on iOS 17, when lazy tiles disappear). The pager keeps the current camera and adjacent pages ready for dragging. One PiP camera can stay active independently. Backgrounding stops video other than PiP. More live cameras increase network, battery and decoder use. Choose lower-resolution sources if necessary.
- Each selected listener opens an authenticated audio-only WebSocket and uses a native decoder, bounded PCM buffer and its own AVAudioSourceNode on a shared AVAudioEngine mixer. Separate video and sound clocks can differ in latency.
- **Automatic** favors a source with verified audio. An existing listener supplies that information. For automatic selection among several candidates the app silently decodes two packets without connecting to the mixer, caching the result for up to a minute. It also accepts a quiet room. Network timeouts can delay a first view and can leave audio capability unknown. An explicit video choice takes precedence for viewing. If all available sources are video-only, video still plays and the app shows **No audio**. Tap either sound control to retry that mode after changing the server. This initial state does not trigger a retry loop or count as a selection. A room that has already played in the current selection stays selected and retries if its audio track disappears.
- Each camera tries its configured live stream names, then the camera ID, using negotiated audio codecs. The best starting point is H.264 with AAC-LC in go2rtc. The client also handles Opus and go2rtc's mono, 16-bit verbatim FLAC wrapping of PCM/G.711. It offers HEVC to compatible hardware. General FLAC, HEVC profiles, B-frames, unusual audio profiles and arbitrary MP4 files are outside the tested profile. The fragment reader expects one track per socket and one sample per movie fragment.
- A video-only response, unsupported format or absent audio progress cannot set **Playing**. Core Audio must request decoded frames before the room shows **Playing**. The buffer holds up to 0.9 seconds per room. If output stalls and the buffer fills, the listener disconnects and retries. See [If a room stops playing](#if-a-room-stops-playing) for the quiet-room status, loss cue and retry limits.
- Audio uses the playback category, mixWithOthers and the background audio capability. Another app, route changes, calls, network loss or iOS may still interrupt playback. Disconnecting headphones pauses selected rooms for privacy. Check the output, then resume. After force-quit or relaunch, select rooms again. This app provides no alarms, guaranteed delivery or supervision.
- No RTSP ports, camera secrets or media relay are required on the device. A camera that only exposes usable audio via RTSP needs Frigate's go2rtc to ingest that audio and offer a supported track. Configure an AAC transcode on the server if necessary. This build does not connect directly to RTSP. Proxies must forward the authenticated WebSocket upgrade and cookies. Frigate's built-in username/password authentication is supported. External SSO and unauthenticated port 5000 are unsupported.
- The API client uses HTTPS and WSS, rejects redirects and uses an ephemeral session. The Frigate session cookie, base address and any verified certificate pin are in a device-only Keychain item accessible after first unlock. Passwords are sent only during sign-in and never persisted by the app. A refreshed cookie replaces the previous token. A session expiry requires signing in again. Video on demand uses the native AVPlayer cookie API and system TLS trust. A custom pin for the live client cannot make AVPlayer trust an otherwise untrusted certificate. No developer analytics, telemetry, cloud account, microphone access, or camera footage uploads. iOS handles its own playback buffers and diagnostics.

## Build

Open `Hushsignal.xcodeproj` in Xcode and choose the shared Hushsignal scheme and an iPhone or iPad simulator. The app appears as Hushsignal on the Home Screen. The bundle ID `com.corylogan.hushsignal` gives this installation its own container and Keychain service. Sign in afresh or try the offline demo. There are no app dependencies to fetch. After adding files or changing `project.yml`, regenerate using XcodeGen 2.49 or compatible. The original 1024 × 1024 opaque Room Frame icon is checked into the AppIcon asset catalog. Run `swift Tools/Icon.swift` on macOS to verify it against the approved PNG.

```sh
xcodebuild -scheme Hushsignal -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/Xcode build
xcodebuild -scheme Hushsignal -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build/Device CODE_SIGNING_ALLOWED=NO build
```

The unsigned Release product is a compilation check. It cannot be installed directly on a phone or submitted for review.

## Local tests

Use Python 3.9+, OpenSSL and FFmpeg with libx264, AAC, FLAC and libopus. Run `python3 Tools/fixture.py` from the project directory. It generates synthetic media in ignored `.build/fixture` and binds only to loopback on ports 18971 and 18972, plus an ephemeral loopback port that detects misdirected redirects. No camera or Frigate credentials are needed. It accepts any nonempty disposable values, issues random cookies and requires them on protected endpoints. The second listener generates a short-lived certificate without modifying device trust. Stop with Control-C.

In another terminal, select a simulator name available in `xcrun simctl list devices available` and run the suite serially.

```sh
xcodebuild test -scheme Hushsignal -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build/Xcode -parallel-testing-enabled NO
```

The system-surface tests in `ListeningFlow` require a dedicated simulator whose name starts with `Hushsignal `. They open Notification Center, may allow Live Activities for Hushsignal, and save local screenshots. Use only a clean simulator with synthetic data and no personal notifications. Run `HushsignalTests/ListeningTests` for the activity state, disabled presentation and confirmation rules. Repeat the lock and audio checks in [BETA.md](BETA.md) on hardware.

Sign-in tests inspect the native URL, username and secure password field traits, check the system AutoFill menu without opening the credential picker, and use disposable fixture data through Next, Next and Go. The retry flow checks a malformed URL, missing route, server outage, rejected login and cancelled certificate prompt, then signs in without typing either credential again. The fixture counts unexpected posts to incorrect paths and the redirect target. Provider authentication and filling an actual vault entry require manual testing on a phone. The tests cover authentication and TLS, malformed input, automatic and manual sources, video-only playback, simultaneous mixing, disconnects, output stalls, all audio transitions, HLS playback and seeking. They count live video connections across full-screen entry and return, check that the layer is identical, verify camera exclusions across servers and confirm teardown. The history fixture includes coverage, a gap, empty results, denied access, motion, object and audio labels.

UI tests use the app’s normal sign-in form with a debug-only loopback server and separate fixture Keychain item. They exercise the grid, swipe, live pinch and pan, full-screen buttons, app switches, recordings, settings, hidden cameras and sign-out. The zoom tests compare video and audio connection counts across gestures and use the illustrated demo in both orientations. The test mixer measures both 440 Hz and 660 Hz before muting the app output. Fixture recordings also start muted. Unsupported PiP is checked as disabled. Only debug simulator builds allow cleartext loopback. Never enter real credentials in a fixture.

The recovery suite checks a missing track after playback, valid silent AAC, single and simultaneous losses, cue suppression, bounded engine retention, a stopped engine with unchanged socket counts, and interruptions with and without an end notification. The mixer tap verifies identifiable tones before and after recovery. See [Review and device checks](REVIEW-DEMO.md) for the remaining physical checks.

### Snapshot regression

The unit tests include synthetic HD and substream fixtures under a proxy prefix, loss of the larger feed, a stalled socket, HEVC (when FFmpeg has libx265), photo permission and storage failures, and a swipe with two pinned rooms. These tests inject a writer and do not change Photos.

For the separate PhotoKit UI test, use a fresh, isolated simulator named with the prefix `Hushsignal Photos `, such as `Hushsignal Photos Test`. Run the suite above with that simulator as the destination. Only this opt-in simulator test accepts the system add-only prompt and saves synthetic images. It expects 640 × 360 previews, a red 1920 × 1080 PNG, then a blue 1280 × 720 PNG after a swipe. Canceling the third camera’s fallback should leave exactly two new images. The following commands check the actual saved PNG dimensions and camera colors in that isolated simulator. Do not run photo verification against a personal account.

```sh
touch .build/before-shutter
xcodebuild test -scheme Hushsignal -destination 'platform=iOS Simulator,name=Hushsignal Photos Test' -derivedDataPath .build/Xcode -parallel-testing-enabled NO -only-testing:HushsignalUITests/Flow/testShutterWritesSyntheticHDPhotosAfterSwipe
python3 Tools/check_photos.py "Hushsignal Photos Test" .build/before-shutter
```

## Before distribution

- Verify real Frigate versions, login, camera permissions, server certificates, codecs and recordings on a trusted network. Check cold launch, token refresh and sign-out.
- On a physical iPhone and iPad, listen to two identifiable feeds, lock for at least 15 minutes, open another app, then start and stop a podcast through the same AirPods. Verify both rooms remain audible, no doubling in PiP and independent Stop controls. Repeat across a network outage, call, output change, PiP exit/restore, rotation and low power mode. Measure latency, battery and data consumption.
- For a separate app, choose your own name, icon and bundle identifiers for the app and widget. Use your own signing team. Check [asset permissions](NOTICES.md#license-scope) before distributing a build. Use synthetic media for screenshots and review access.

## Compatibility references

- [Frigate authentication and permissions](https://docs.frigate.video/configuration/authentication/), [live playback](https://docs.frigate.video/configuration/live/) and [recording intervals](https://docs.frigate.video/integrations/api/recordings-camera-name-recordings-get/).
- Frigate exposes the public first-login check in [0.17.0](https://github.com/blakeblackshear/frigate/blob/v0.17.0/frigate/api/auth.py#L180-L193) and [0.18.0](https://github.com/blakeblackshear/frigate/blob/v0.18.0/frigate/api/auth.py#L212-L225).
- Frigate recording fields in [0.17.0](https://github.com/blakeblackshear/frigate/blob/v0.17.0/frigate/api/media.py#L569-L595) and [0.18.0](https://github.com/blakeblackshear/frigate/blob/v0.18.0/frigate/api/record.py#L208-L235). The camera-filtered [review API](https://github.com/blakeblackshear/frigate/blob/v0.18.0/frigate/api/review.py#L44-L147) supplies review labels. See [audio detection](https://docs.frigate.video/configuration/audio_detectors/) for configuration.
- Frigate [0.17.0 nginx routes](https://github.com/blakeblackshear/frigate/blob/v0.17.0/docker/main/rootfs/usr/local/nginx/conf/nginx.conf) and [0.18.0 nginx routes](https://github.com/blakeblackshear/frigate/blob/v0.18.0/docker/main/rootfs/usr/local/nginx/conf/nginx.conf) both expose `/live/mse/api/ws?src=…`. The older go2rtc HTTP proxy is absent in 0.18.0. Live playback therefore uses [Frigate’s MSE transport](https://github.com/blakeblackshear/frigate/blob/v0.18.0/web/src/components/player/MsePlayer.tsx). Recordings use `/vod/{camera}/start/{start}/end/{end}/master.m3u8`.
- go2rtc 1.9.14 [MSE negotiation](https://github.com/AlexxIT/go2rtc/blob/v1.9.14/internal/mp4/ws.go), [audio-only streams](https://github.com/AlexxIT/go2rtc/blob/v1.9.14/pkg/mp4/consumer.go), [PCM packaging](https://github.com/AlexxIT/go2rtc/blob/v1.9.14/pkg/pcm/flac.go) and [RFC 9639](https://www.rfc-editor.org/rfc/rfc9639.html).
- Apple [custom Liquid Glass controls](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views), [background playback](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback), [audio mixing](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/mixwithothers), [audio source nodes](https://developer.apple.com/documentation/avfaudio/avaudiosourcenode), [PiP sample buffers](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate) and [HLS cookies](https://developer.apple.com/documentation/avfoundation/avurlassethttpcookieskey).
