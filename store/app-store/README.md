# App Store submission checklist

Bundle ID `org.gregoire.rmobl`, development team `HQRAH8M36X`, version in
`pubspec.yaml` (`MAJOR.MINOR.PATCH+BUILD`). These images alone do not make the
app ready for the App Store. Check App Store Connect for its current size and
field requirements before uploading.

## Images

| Item | Required | Size | In this repo |
| --- | --- | --- | --- |
| App icon | Yes | 1024 × 1024, no alpha | Done: in the asset catalog, `ios/Runner/Assets.xcassets/AppIcon.appiconset/`, built from `assets/branding/` |
| iPhone screenshots, 6.9-inch | Yes, 1 to 10 | 1320 × 2868 | Done: `iphone-6.9/`, eight screens, from the iPhone 17 Pro Max simulator |
| iPad screenshots, 13-inch | Yes, because the app runs on iPad | 2064 × 2752 | Done: `ipad-13/`, the same eight screens, from the iPad Pro 13-inch (M5) simulator |
| iPhone screenshots, 6.5-inch | Only if there are no 6.9-inch ones | 1284 × 2778 | Not needed; the 6.9-inch set covers it |
| App preview video | No | | Not made |

`iphone-device/` holds the same eight screens taken on a real iPhone 17e, at
1170 × 2532. That is not an App Store size, so do not upload them. They show
the phone's own status bar, and its dark appearance for screens 01 to 07. Use
them as a check that the simulator images match a real device.

The screens are: `01-connect`, `02-peers`, `03-calling`, `04-in-call`,
`05-linked`, `06-receiving`, `07-contacts`, `08-dark`. All use made-up peers
and addresses, never the device's own identity or contacts.

To take them again after a UI change:

```sh
tool/store_screenshots.sh iphone ipad   # simulators; status bar set to 9:41
tool/store_screenshots.sh device        # the connected iPhone
```

The device run keeps the app installed (`--no-uninstall`), so iOS keeps the
developer trust, and it only stages screens in memory.

## Listing text

| File in `listing/` | App Store Connect field | Limit |
| --- | --- | --- |
| `name.txt` | Name | 30 characters |
| `subtitle.txt` | Subtitle | 30 characters |
| `promotional-text.txt` | Promotional Text | 170 characters |
| `description.txt` | Description | 4000 characters |
| `keywords.txt` | Keywords | 100 bytes |
| `whats-new.txt` | What's New (not asked for the first version) | 4000 characters |
| `review-notes.txt` | App Review Information, Notes | 4000 bytes |
| `connect-answers.txt` | Categories, URLs, privacy, age rating, export | |

- [ ] Enter the text above, the URLs and the copyright line
- [ ] Age rating questionnaire
- [ ] Price and availability

## App privacy

- [ ] Fill in the App Privacy answers. Check what the app really does first:
  the identity and contacts stay on the device, audio goes to the peer you
  choose over Reticulum, and the app talks to the node you enter. None of this
  goes to a server run by the developer
- [ ] Permissions, in `ios/Runner/Info.plist`, each with a usage description:
  microphone, Bluetooth, local network. Make sure the descriptions are accurate
  for the reviewer
- [ ] Export compliance: `ITSAppUsesNonExemptEncryption` is set to `false`,
  which is doubtful for this app. See `listing/connect-answers.txt` and settle
  it before uploading

## Build and signing

- [ ] Apple Developer Program membership, and the team in Xcode
- [ ] Raise `BUILD` in `pubspec.yaml` above any build already uploaded
- [ ] `tool/build_ios_native.sh`, then `flutter build ipa --release`
- [ ] Check that the release binary still has the native symbols:
  `nm -gU` on `Runner` should list `rmobl_ptt_create`
- [ ] Upload with Xcode Organizer or Transporter, then test through TestFlight
  on a real iPhone and an iPad
- [ ] Open source notices: Codec2 is LGPL 2.1, and libopus and Reticulum-C have
  their own licenses. The app's About screen lists them

## Review

- [ ] Review notes with a Reticulum node address the reviewer can reach (the
  app does nothing useful without one), or a demo account
- [ ] Contact details for App Review
- [ ] A short description of how a call and push-to-talk work, for the reviewer
