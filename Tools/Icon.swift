import Foundation
import CryptoKit

// The approved Room Frame artwork is the source asset, so never redraw it.
let file = URL(fileURLWithPath: "Hushsignal/Assets.xcassets/AppIcon.appiconset/Icon.png")
let expected = "9d60406c880ede149a23fbcb588b569f969b595710bd83dd35fdfeeec00dca9c"
let data = try Data(contentsOf: file)
let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
guard digest == expected else {
    FileHandle.standardError.write(Data("AppIcon differs from the approved Room Frame PNG.\n".utf8))
    exit(1)
}
print("Room Frame matches the original 1024 × 1024 opaque PNG.")
