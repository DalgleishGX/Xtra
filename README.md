# Xtra

Open `Xtra.xcodeproj` with Xcode 27.2 or a compatible newer version. Select
the **Xtra** scheme and an iOS 26 or newer simulator. Build and run. There is
no edition setting, export step, dependency installation or purchase setup.

For a compile-only device build without a provisioning profile, run

```sh
xcodebuild -project Xtra.xcodeproj -scheme Xtra -configuration Debug \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

For deployment to your own device, use your own development team, unique app
and nested extension bundle IDs, and a matching App Group in both entitlements
and the shared defaults code. Provision iCloud key-value storage for sync.
Keep personal signing changes local. AI provider keys are entered in Settings
and stored in Keychain. Shared History contacts a live service with usernames.

## How the edition is selected

Xcode synchronizes the app folder, the widget folder and a Shared folder
compiled by both targets. The extension defines `WIDGET_EXTENSION`.
`Shared/ProStub.swift` always declares the concrete XtraPro type. Its protocol
extension supplies defaults. When `Shared/Pro.swift` exists, its concrete
members take precedence at compile time. Always call through XtraPro directly.
Generic calls through EditionDefaults would bind to the defaults.

The public build never reads a purchase flag or starts StoreKit. It keeps the
three-account limit, theme and widget appearance controls, the default icon,
and the Home Screen and inline Lock Screen follower widgets. Purchase and
icon sections resolve to empty views. The widget bundle is selected as a whole.

## Maintaining the App Store build

Keep the ignored files in this checkout and back them up privately. Git cannot
restore them. Avoid `git clean -x`. A public clone alone cannot produce the
App Store edition. The private set includes Shared/Pro.swift, Shared/Private,
Xtra/AppIcons.swift, Xtra/AppIcons.json, alternate packages and previews in
Xtra/Icons, and the graph, streak and engagement mix widget sources in XtraWidget.
Restore them together on a new development machine.

Use the same Xtra scheme and Product → Archive with normal signing. Xtra is
the primary icon. Include All App Icon Assets lets Xcode compile the available
icons without a required list of private names. Before distribution inspect the
archive's alternate icon entries, verify all five widgets and test purchase,
restore, refund, icon switching and existing accounts on a signed installation.
A successful build alone cannot distinguish a public checkout from a release.

Put new private code and resources in Xtra/Private, XtraWidget/Private or
Shared/Private according to target membership. Add shared fallback interfaces
to ProStub.swift and concrete hooks to Pro.swift. Keep alternate icons and
previews in Xtra/Icons. Keep secrets outside synchronized resource folders.
Git ignores do not prevent Xcode from bundling a resource.

## Before publishing

1. Confirm you have permission to publish the code and default artwork.
   Review the production Shared History URL, service capacity, team and group
   identifiers, support address and intended license before making it public.
2. Inspect `git status --short --ignored`, `git diff --cached` and `git ls-files`.
   The only tracked icon files under Xtra/Icons should be Xtra.icon and its
   contents plus Xtra-icon.png. Check `git ls-files -ci --exclude-standard`
   for tracked files matching ignore rules. It should print nothing.
3. Review `git log --all --name-status` and scan all intended refs for secrets.
   Ignore rules cannot remove old blobs or block forced adds. If sensitive
   material appears, stop, rotate exposed credentials and review remediation
   before publishing. Do not force-add ignored files.
4. Test a clean checkout of the intended revision before the first publication.
   Confirm two widgets, no purchase or icon picker UI, and a three-account
   limit. Publish only reviewed commits, never a ZIP of the working directory.
