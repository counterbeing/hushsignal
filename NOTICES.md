# Tools and assets

The app uses Swift, C and Apple system frameworks. There are no vendored packages, third-party runtime frameworks or server binaries in the app. Frigate and go2rtc are separate server projects. Names and source links identify the APIs this client targets. Hushsignal is an independent project.

- The Room Frame icon is the original selected project artwork. `Tools/Icon.swift` verifies its digest.
- Harbor and Cove in `Hushsignal/Demo` are generated illustrations and sounds. `Tools/Demo.swift` draws the scenes and synthesizes the audio. The six media files include separate live tracks and combined replay clips.
- XcodeGen generates the project. FFmpeg with libx264 and audio encoders generates synthetic media. Python and OpenSSL support the loopback fixture. These development tools and their source are not bundled. Video bitstreams can contain encoder attribution.
- SF Symbols are requested through Apple APIs. No symbol library, system font files, Frigate artwork, household media or server configuration is distributed in this source tree.

The static site contains the product mark and a vector playroom illustration. It uses system fonts and has no external script or media dependencies.

## License scope

The [MIT License](LICENSE) covers the original app and widget source, tests, scripts, project configuration, website code and accompanying technical documentation. This includes the Swift code that generates the demo scenes and sounds.

Cory Logan reserves the Hushsignal name and Room Frame logo. The code license grants no right to brand a separate product as Hushsignal or use its logo for that product. The logo artwork appears in `Hushsignal/Assets.xcassets/AppIcon.appiconset/Icon.png` and `docs/icon.png`. Keep the required copyright and license notices when you redistribute the code.

The packaged media in `Hushsignal/Demo/`, the illustration in `docs/playroom.svg` and the logo artwork are outside the code license. This repository offers no separate license for those files. Use replacement assets or obtain permission for reuse where required.

Third-party components, development tools, names, symbols and services remain subject to their respective terms. The project license does not change those terms.
