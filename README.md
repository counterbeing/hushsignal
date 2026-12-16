# Hushsignal

[Website](https://hushsignal.corylogan.com/) · [App Store](https://apps.apple.com/us/app/hushsignal/id6846290384)

An independent iPhone and iPad viewer for [Frigate](https://frigate.video/). Watch live video, swipe between cameras, listen to several rooms together and replay recordings. The app connects directly to your server. It has no developer cloud service or analytics.

## Try it

Open `Hushsignal.xcodeproj` in Xcode, choose the **Hushsignal** scheme and an iPhone or iPad simulator, then run. Hushsignal is the name on the Home Screen. Tap **Try offline demo** on the sign-in screen to explore two illustrated cameras with generated chimes and sample recordings. No account or network is needed for the demo.

For a real connection, enter the final HTTPS address of your Frigate installation, including any port or proxy prefix. Use a least-privilege Frigate account. You can paste the address, then select your username and password with iOS Password AutoFill. Check the destination before signing in.

- **Speaker** turns sound on in the app or mutes the camera in both modes.
- **Headphones** keeps the camera audible after you leave. Turn it off to continue in the foreground. You can select several cameras.
- **Live Activity** shows how many pinned rooms have recent audio, using room numbers only. After authenticating on the Lock Screen, open Hushsignal or use **Stop All** and **Confirm Stop All**. Dismissing the card leaves playback alone.
- **Full screen** plays the selected camera. Pinch to zoom and drag to pan. Tap the zoom indicator to reset. At 1×, swiping transfers temporary sound and preserves pinned rooms. Tap **Picture in Picture** to opt in on supported devices.
- **Camera** in full screen saves a fresh video frame to Photos. The app compares the selected camera’s configured live streams, shows the saved source and dimensions, and asks before using a frame when it cannot verify every source. [Snapshot quality and limits](GUIDE.md#saving-a-snapshot).
- **Recordings** opens a twelve-hour timeline. Drag to scroll, tap to play and use the slider to zoom. Short gaps may be grouped visually. Only retained footage can play.

## Compatibility

| Area | Scope and limits |
| --- | --- |
| iPhone and iPad | iOS or iPadOS 17.4 or later. PiP depends on the device. Locked playback, route changes and mixing with other apps need physical-device testing. |
| Server | Built-in Frigate password login over HTTPS. Routes checked against 0.17.0 and 0.18.0 source and exercised with a synthetic server. This is not certification of every installation or version. |
| Live | Authenticated go2rtc MSE WebSocket through Frigate. Start with H.264 and AAC-LC. Opus and a limited PCM/FLAC format are supported. HEVC depends on hardware and profile. Video-only feeds remain watchable. |
| Network | A proxy must preserve the base path, cookies, public login check and WebSocket upgrades. Direct RTSP, external SSO and cleartext server access are unsupported. |
| Replay | Frigate recordings and native HLS playback. System certificate trust is required for HLS. Object, motion and audio indicators depend on data returned by your server. |

A disconnected listener keeps its selection and shows **Not listening** with elapsed time. The app tries to play one short sonar cue for a sustained loss. Valid silent audio stays healthy. The offline demo can simulate losing one room.

**Audio can stop** during network loss, interruptions or session expiry. iOS can suspend recovery or prevent the cue. Check playback and the output route directly. Do not rely on this app for alarms, emergency response or supervision.

## Development and help

- [Setup, privacy, playback limits, version references and test commands](GUIDE.md)
- [Offline walkthrough and device checks](BETA.md)
- [Loss test, physical-device checks and local verification](REVIEW-DEMO.md)
- [Contributing and safe reproductions](CONTRIBUTING.md)
- [Private security reporting](SECURITY.md)
- [Tools and artwork provenance](NOTICES.md)

Keep account details, server addresses, camera names, recordings, screenshots, logs and household information out of issues and pull requests. Use the offline demo or a synthetic fixture when reporting a problem.

## Website

The informational website lives in [docs/](docs/). Serve that directory alone for local preview and GitHub Pages.

## License

The code and its accompanying technical documentation use the [MIT License](LICENSE). Cory Logan reserves the Hushsignal name and Room Frame logo. Use your own name and icon for a separate app. See [licensing and asset details](NOTICES.md#license-scope) for the artwork, demo media and third-party terms.
