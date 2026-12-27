<div align="center">
  <img src="Xtra/Icons/Xtra-icon.png" width="128" alt="Xtra app icon" />
  <h1>Xtra</h1>
  <p><strong>Stats Tracker for X</strong></p>
  <p>More than a follower count. Keep the numbers close.</p>
  <p>
    <img src="https://img.shields.io/badge/iOS-26%2B-555555?style=flat-square&logo=apple" alt="iOS 26+" />
    <img src="https://img.shields.io/badge/Swift-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift" />
    <img src="https://img.shields.io/badge/Xcode-27.2%2B-147EFB?style=flat-square&logo=xcode&logoColor=white" alt="Xcode 27.2+" />
  </p>
  <p><a href="#features">Features</a> · <a href="#editions">Editions</a> · <a href="#getting-started">Getting started</a> · <a href="#contributing">Contributing</a></p>
</div>

---

## About Xtra

Xtra is a stats tracker for X, designed to make keeping up with your accounts feel at home on your Apple devices. Follow your growth, explore your activity and keep your follower count just a glance away.

This repository contains the public edition of Xtra. It is designed to build independently of the private App Store components, with no purchase setup or additional dependencies to install.

## Features

- **Track your growth** — Keep up with follower counts and account activity.
- **Multiple accounts** — Track up to three accounts in the public edition.
- **Home Screen widget** — Keep your follower count visible without opening the app.
- **Lock Screen widget** — See your follower count in a compact inline widget.
- **Make it yours** — Customize your theme and widget appearance.
- **Sync and history** — Optional iCloud key-value sync and Shared History, subject to configuration and service availability.

## Editions

The public edition and App Store edition share the same core project. Proprietary Pro components are not distributed in this repository.

| Feature | Public edition | App Store edition |
| :--- | :---: | :---: |
| Core stats tracking | ✓ | ✓ |
| Theme and widget appearance | ✓ | ✓ |
| Follower count Home Screen widget | ✓ | ✓ |
| Inline Lock Screen widget | ✓ | ✓ |
| Default app icon | ✓ | ✓ |
| Follower graph widget | — | Pro |
| Posting streak widget | — | Pro |
| Engagement mix widget | — | Pro |
| Alternate app icons | — | Pro |
| StoreKit purchases | — | ✓ |

The public build contains no purchase prompts or alternate icon picker. No Pro files are needed to compile it.

## Getting started

### Requirements

- A Mac with Xcode 27.2 or a compatible newer version.
- An iOS 26 or newer simulator, or a compatible physical device.

### Build and run

1. Clone or download this repository using GitHub's **Code** menu.
2. Open `Xtra.xcodeproj` in Xcode.
3. Select the **Xtra** scheme and an iOS 26 or newer simulator.
4. Press **⌘R** to build and run.

There is no edition switch, export step, dependency installation or purchase setup.

### Build from Terminal

For a compile-only device build without a provisioning profile, run:

```sh
xcodebuild -project Xtra.xcodeproj -scheme Xtra -configuration Debug \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

### Run on your own device

Use your own development team, unique app and nested extension bundle IDs, and a matching App Group in both entitlements and the shared defaults code. Provision iCloud key-value storage if you want sync. Keep personal signing changes local.

## Privacy and services

Post reviews can use an OpenAI API key or a ChatGPT subscription sign-in. Those credentials stay in Keychain. Shared History contacts a live service with usernames. Review these settings before enabling optional services in your own build.

## Contributing

If you are exploring the code or preparing a change, start with a clean public checkout. Keep changes focused on the shared functionality, avoid committing personal signing settings or credentials, and test the public build before proposing changes.

## Developer reference

<details>
<summary>Edition architecture and fallback implementation</summary>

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

</details>

<details>
<summary>Maintaining the private App Store build</summary>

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

</details>

<details>
<summary>Repository and release safety checklist</summary>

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

</details>

---

<div align="center">
  <strong>Xtra</strong><br />
  <sub>Keep the numbers close.</sub>
</div>
