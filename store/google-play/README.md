# Google Play submission

| Item | Where | Play Console field |
| --- | --- | --- |
| Icon, 512 x 512 | `icon.png` | Main store listing, App icon |
| Feature graphic, 1024 x 500 | `feature-graphic.png` | Feature graphic |
| Phone screenshots, 1080 x 1920 | `screenshots/phone/` | Phone screenshots |
| 7-inch tablet screenshots | `screenshots/tablet-7/` | 7-inch tablet screenshots |
| 10-inch tablet screenshots | `screenshots/tablet-10/` | 10-inch tablet screenshots |
| Name, descriptions, release notes | `listing/*.txt` | Main store listing and the release |
| Privacy policy | `web/privacy.html` in the repository root | App content, Privacy policy |
| Form answers | `listing/console-answers.txt` | Store settings and App content |

## Regenerating

Screenshots, with an Android emulator running:

```sh
tool/play_screenshots.sh
```

It stages the app with made-up peers. The test it runs uninstalls the app, so
the script refuses anything but an emulator.

The feature graphic and icons are rendered from `assets/branding/` with
`python3 tool/render_branding.py`, which needs system librsvg, Cairo and
GdkPixbuf.

## Building the app bundle

Play takes an app bundle signed with your upload key. Create the key once and
keep it and its password safe and out of the repository:

```sh
keytool -genkeypair -v -keystore ~/rmobl-upload.jks -alias upload \
  -keyalg RSA -keysize 2048 -validity 10000
```

Then write `android/key.properties`, which Git ignores:

```properties
storeFile=/home/you/rmobl-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

```sh
flutter build appbundle --release
```

The bundle is `build/app/outputs/bundle/release/app-release.aab`. Without
`key.properties` it is signed with the debug key, which Play rejects.

Once `key.properties` exists, release APKs are signed with that key too. A phone
with a debug-signed RMobl then has to uninstall it first, which deletes its
identity and contacts: export the identity before doing that.

## Before submitting

- Check that the [privacy policy](https://mondain.github.io/rmobl/privacy.html)
  still says what the app does. It is deployed with each release, from v0.4.0.
- Raise the build number in `pubspec.yaml` for every upload.
- A personal developer account created after 13 November 2023 must run a closed
  test with at least 12 testers for 14 days before it can publish to
  production.
