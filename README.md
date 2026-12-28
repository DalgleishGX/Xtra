<p align="center">
  <a href="https://dalgleishgx.com/xtra/"><img src="Xtra/Icons/Xtra-icon.png" width="104" alt="Xtra app icon"></a>
</p>

<h1 align="center">Xtra</h1>

<p align="center">Stats Tracker for X</p>

<p align="center"><a href="https://apps.apple.com/app/id6834485584">App Store</a> &nbsp;·&nbsp; <a href="https://dalgleishgx.com/xtra/">Website</a> &nbsp;·&nbsp; <a href="https://dalgleishgx.com/xtra/support/">Support</a> &nbsp;·&nbsp; <a href="https://dalgleishgx.com/xtra/privacy/">Privacy</a></p>

Add a public X handle to start tracking followers. Set a goal, check which posts drew replies, and compare growth across accounts. You can do all three without signing in to X.

<p align="center">
  <img src="docs/readme/xtra-dashboard.png" width="31%" alt="Weekly follower history and progress toward a goal">
  <img src="docs/readme/xtra-statistics.png" width="31%" alt="Engagement by likes, replies, quotes, reposts and saves">
  <img src="docs/readme/xtra-compare.png" width="31%" alt="Two accounts compared by followers, growth and engagement">
</p>

## Reading your stats

- **Followers** — Switch between 7, 30, and 90 days. Xtra records counts in the background, and you can pull down to refresh.
- **Engagement** — See how much of the last week’s activity came from replies, reposts, quotes, likes, and saves.
- **Compare accounts** — One account might gain the most followers while another grows faster by percentage. See both numbers side by side.
- **Post reviews** — Compare a post with similar ones. For an optional AI review, sign in with ChatGPT or supply your own OpenAI API key.

## Editions

This repository builds **Xtra Open**. It includes theme controls and the default app icon, and tracks up to three accounts. The widget extension and Pro features are separate from this build.

| Feature | Xtra Open | Xtra Free | Xtra Pro |
| --- | :---: | :---: | :---: |
| Follower history, dashboard and comparisons | ✓ | ✓ | ✓ |
| Tracked accounts | 3 | 3 | More than 3 |
| Home Screen and Lock Screen follower counts | — | ✓ | ✓ |
| Follower graph, streak and engagement widgets | — | — | ✓ |
| Alternate app icons | — | — | ✓ |

Free and Pro are distributed through the App Store. Pro is a one-time purchase.

## Data and privacy

**Shared History** can fill in days before you started tracking an account. It sends tracked usernames to a shared service. **iCloud Sync** keeps your account list in sync across devices. You can turn either feature off in Settings.

OpenAI credentials are stored in Keychain. Optional reviews can use your ChatGPT allowance or incur API charges. [See what gets shared](https://dalgleishgx.com/xtra/privacy/).

## Build from source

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

Select your development team and a unique bundle identifier in Xcode. Configure iCloud key-value storage if you want to test sync. Keep signing changes local.

## Contributing

Build the **Xtra** scheme from a clean checkout. For dashboard changes, test an empty account list, a newly added account, and the three-account limit. Include the iOS version and steps to reproduce any bug. Keep credentials, private artwork, widget sources, and purchase code out of pull requests.

The public build uses [Shared/ProStub.swift](Shared/ProStub.swift) for its account limit and Settings defaults. See [LICENSE](LICENSE) for the code in this repository.

Xtra is an independent app by [Jason Dalgleish](https://github.com/DalgleishGX) and is unaffiliated with X Corp.

## Developer reference

<details>
<summary>Edition architecture and release builds</summary>

The public project builds only the Xtra app. It doesn’t start StoreKit or read a purchase flag. Call members directly on `XtraPro` so the private implementation can override the protocol defaults. Generic calls through `EditionDefaults` bind to the defaults.

Keep a separate backup of the complete App Store project, including its widget target, extension schemes, entitlements, signing settings and matching App Group. Restoring ignored Swift files alone won’t recreate the extension. Git cannot recover untracked files after `git clean -x`.

Keep private implementations in `Shared/Pro.swift` and the appropriate target’s `Private/` folder. Back up the full `XtraWidget/` directory, `Xtra/AppIcons.swift`, `Xtra/AppIcons.json` and alternate icon packages and previews under `Xtra/Icons/`. Keep secrets outside synchronized resource folders because Xcode can bundle ignored files.

In the private project, archive the Xtra scheme with normal signing. Verify the primary Xtra icon, Include All App Icon Assets setting and alternate icon entries in the archive. Test all five widgets, purchases, restores, refunds, icon switching and existing accounts on a signed installation.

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
   Confirm the app has no widget extension, purchase UI or icon picker and enforces a three-account
   limit. Publish only reviewed commits, never a ZIP of the working directory.

</details>
