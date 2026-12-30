# iOS Share Extension setup (receive_sharing_intent)

**Update**: this guide originally used `receive_sharing_intent` 1.9.0, which
dropped CocoaPods for Swift-Package-Manager-only. Enabling SPM for this
project triggered a real Flutter bug — a double-percent-encoding of the space
in this repo's parent folder name ("Mohan Projects") that breaks Xcode's
package resolution entirely (`fileNotFound` errors trying to load
`pubspec.yaml` through a mangled `file://` URL). Rather than moving the
project to a space-free path, we pinned back to **1.8.1**, the last version
with a working CocoaPods podspec, and wired it into the Share Extension
target via the Podfile instead (already done — see step 6 below, now much
shorter). SPM has been disabled again (`flutter config
--no-enable-swift-package-manager`) since nothing else in this project needs
it. **If you already completed steps 1–5 from an earlier version of this
guide, they're still valid — nothing about the App Group / Info.plist /
target-creation steps changes.** Only step 6 is different now.

The Dart/Android side of "receive a shared link" is already wired up (see
`lib/core/services/share_intent_service.dart`). iOS additionally needs a
**Share Extension** Xcode target, which can only be created through Xcode's
GUI and requires your own Apple Developer account (to register an App Group
ID). This doc is the exact, order-sensitive sequence to do that.

App's bundle ID (from `ios/Runner.xcodeproj/project.pbxproj`): `com.circlefinds.com.app`.
Suggested App Group ID, following that convention: `group.com.circlefinds.com.app`
(you choose the exact string when you create it in step 3 — just keep it
consistent everywhere below).

## 1. Create the Share Extension target

- Open `ios/Runner.xcworkspace` in Xcode.
- File -> New -> Target... -> **Share Extension**.
- Product Name: `Share Extension` (matches the package's own example and the
  paths below; you can use a different name but must adjust paths/class
  references accordingly).
- Team: your Apple Developer team. Language: Swift.
- Ensure the extension's deployment target matches Runner's.
- When prompted to "Activate" the new scheme, Activate.

## 2. Replace `ios/Share Extension/Info.plist`

Replace the generated file with:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>AppGroupId</key>
    <string>$(CUSTOM_GROUP_ID)</string>
    <key>CFBundleVersion</key>
    <string>$(FLUTTER_BUILD_NUMBER)</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionAttributes</key>
        <dict>
            <key>PHSupportedMediaTypes</key>
            <array/>
            <key>NSExtensionActivationRule</key>
            <dict>
                <!-- Text/link shares only — this pass deliberately does not
                     handle shared images or files. -->
                <key>NSExtensionActivationSupportsText</key>
                <true/>
                <key>NSExtensionActivationSupportsWebURLWithMaxCount</key>
                <integer>1</integer>
            </dict>
        </dict>
        <key>NSExtensionMainStoryboard</key>
        <string>MainInterface</string>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.share-services</string>
    </dict>
  </dict>
</plist>
```

(Only the text/URL activation rules are included, matching this pass's
link/text-only scope — no `Image`/`Movie`/`File` entries.)

## 3. Add App Groups capability to BOTH targets

- Select the **Runner** target -> Signing & Capabilities -> + Capability ->
  **App Groups**. Add a new group, e.g. `group.com.circlefinds.com.app`.
- Select the **Share Extension** target -> Signing & Capabilities -> +
  Capability -> **App Groups**. Check the same group you just created (do not
  create a second one).

## 4. Add the `CUSTOM_GROUP_ID` build setting to BOTH targets

- For **Runner**: Build Settings tab -> + (top left, "Add User-Defined
  Setting") -> name it `CUSTOM_GROUP_ID` -> value `group.com.circlefinds.com.app`.
- Repeat identically for the **Share Extension** target.
- This must match the App Group string from step 3 exactly.

## 5. Add to `ios/Runner/Info.plist`

Add (do not replace the whole file — merge these keys into the existing
dict alongside the ones already there):

```xml
<key>AppGroupId</key>
<string>$(CUSTOM_GROUP_ID)</string>
<key>CFBundleURLTypes</key>
<array>
    <dict>
        <key>CFBundleTypeRole</key>
        <string>Editor</string>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>ShareMedia-$(PRODUCT_BUNDLE_IDENTIFIER)</string>
        </array>
    </dict>
</array>
```

(`CFBundleURLTypes` may already have an entry from Firebase/Google Sign-In —
if so, add this as an *additional* dict inside the existing array, don't
remove the existing one. `NSPhotoLibraryUsageDescription` is already present
in this app's Info.plist and does not need to be re-added.)

## 6. Link the package to the Share Extension target — already done

This is now handled via CocoaPods instead of Xcode's SPM picker (see the note
at the top of this doc). `ios/Podfile` already has a `target 'Share
Extension' do ... pod 'receive_sharing_intent', :path => ... end` block, and
`pod install` has already been run — `Pod installation complete! ... 20 total
pods installed` — with `receive_sharing_intent (1.8.1)` linked to both
`Runner` and `Share Extension`. **Nothing to do in Xcode for this step** —
just make sure you open `ios/Runner.xcworkspace` (not `.xcodeproj`) so the
Pods integration is actually loaded, and if Xcode was already open, close and
reopen the workspace to pick up the new target's pod dependency.

## 7. Reorder the "Embed Foundation Extension" build phase

- Select the **Runner** target -> Build Phases tab.
- Drag **Embed Foundation Extension** so it is *above* **Thin Binary** in the
  list.
- (If you skip this, the Share Extension build fails with "No such module
  'receive_sharing_intent'".)

## 8. `ShareViewController.swift`

Replace the generated `ios/Share Extension/ShareViewController.swift` with:

```swift
import receive_sharing_intent

class ShareViewController: RSIShareViewController {
}
```

This uses the package's default behavior: `shouldAutoRedirect()` returns
`true` by default, so no extra compose UI is shown — the shared text is
processed and the extension immediately redirects into CircleFinds, which is
what this feature wants (share -> app opens straight into Add Review with
the link already searched).

Also set, in `ios/Share Extension/Info.plist` (already done by step 2's
replacement) and confirm in the target's Build Settings:

```xml
<key>NSExtensionPrincipalClass</key>
<string>$(PRODUCT_MODULE_NAME).ShareViewController</string>
```

## 9. Runner's SceneDelegate

This app targets a single scene and doesn't run any other library that also
claims incoming URLs (no `uni_links`/`flutter_branch_sdk`), so no
`SceneDelegate` override is required — the package registers itself with the
Flutter scene lifecycle automatically. Skip this step unless a future
dependency also intercepts incoming URLs, in which case see the
"Adopt UISceneDelegate" section of the package README for the
disambiguating override.

## 10. Build and verify

- Build the **Runner** scheme (not the Share Extension scheme) to a real
  device (share extensions do not appear in the simulator's share sheet in
  all iOS versions — test on a device).
- From Safari or the Amazon app, share a product link and confirm CircleFinds
  appears in the share sheet, and that picking it opens the app straight into
  the Add Review search step with the link already searched.

## Reference

Full README (Android + iOS instructions, troubleshooting):
`~/.pub-cache/hosted/pub.dev/receive_sharing_intent-1.9.0/README.md`
Working example project (for cross-checking exact file contents):
`~/.pub-cache/hosted/pub.dev/receive_sharing_intent-1.9.0/example/ios/`
