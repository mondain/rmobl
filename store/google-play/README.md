# Google Play artwork

- `icon.png`: 512 × 512 store icon. Upload this separately from the app.
- `feature-graphic.png`: 1024 × 500 feature graphic.

The editable SVGs are in `assets/branding/`. To regenerate the PNGs and
the Android and iOS app icons, run `python3 tool/render_branding.py` with
system librsvg, Cairo and GdkPixbuf installed. The foreground is inset for Android adaptive
icon masks; the legacy launcher icons use the same artwork.

Before submitting, capture at least two genuine phone screenshots from the
Android app and upload them in Play Console. Show the current UI and avoid
exposing real contact addresses or private keys. Review Play Console's
current screenshot and listing requirements, complete the listing and
policy declarations, and configure release signing; these assets alone do
not make the app ready for publication.
