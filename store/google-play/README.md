# Google Play artwork

- `icon.png`: 512 × 512 store icon. Upload this separately from the app.
- `feature-graphic.png`: 1024 × 500 feature graphic.
- `screenshots/`: three 1080 × 2130 phone screenshots from the Android app,
  with the status and navigation bars cropped off. All show it not connected.

The editable SVGs are in `assets/branding/`. To regenerate the PNGs and
the Android and iOS app icons, run `python3 tool/render_branding.py` with
system librsvg, Cairo and GdkPixbuf installed. The foreground is inset for Android adaptive
icon masks; the legacy launcher icons use the same artwork.

Before submitting, upload the screenshots in Play Console, taking new ones if
the UI has changed. Avoid exposing real contact addresses or private keys. Review Play Console's
current screenshot and listing requirements, complete the listing and
policy declarations, and configure release signing; these assets alone do
not make the app ready for publication.
