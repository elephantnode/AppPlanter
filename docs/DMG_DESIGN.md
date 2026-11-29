# AppPlanter DMG — Digital Greenhouse × Growth Horizon

## Design and project findings

The app uses SwiftUI/AppKit and the macOS system font, with no bundled font files or
third-party packages. `ThemePalette.midnightSlate` supplies the dark canvas
(`#101722`), panels (`#1B2737`), upper gradient (`#293B50`), and blue-gray accent
(`#8CAED4`). Light appearance uses Soft White and Deep Teal. The existing app icon
is the green sprout in a terracotta planter; there is no separate logo asset.

The DMG continues that palette and typography. Muted emerald light, a small outlined
sprout, and thin root/horizon curves suggest growth. The actual app icon supplies
the strongest green. The center stays clear for the two real Finder items and a
simple arrow. The background contains neither item icons nor item labels.

Copy:

- AppPlanter
- A space for your apps to grow.
- Drag AppPlanter to Applications to install.
- elephantnode solutions

Finder chooses the filename color. Small blue-gray label backplates (`#6F777F`)
support both black and white system labels. In the tested Finder version,
unselected filenames remained black over a picture in both appearances. Their
WCAG contrast is 4.62:1 against black and 4.54:1 against white. These plates are
part of the background; the labels themselves remain native Finder text.

## Sources and outputs

- **Editable vector source:** `tools/dmg/Artwork.swift`. Curves, gradients, type,
  copy, icon coordinates, and dimensions are code, with no raster input assets.
- **Tracked vector export:** `assets/dmg/background.svg`. System-font glyphs are
  outlined so viewing the SVG does not require a font download. Regenerate it
  after changing the source; the release build always renders from the code.
- **Generated assets:** `background.png` (640 × 420 px at 72 dpi),
  `background@2x.png` (1280 × 840 px at 144 dpi), `background.tiff` containing both
  representations, and `background.svg`.
- **Native geometry:** icon size 96 pt; app center (184, 204); Applications center
  (456, 204). Label backplates occupy y=258…284, leaving the lower horizon and
  instruction separate from the labels.
- **Window frame:** 640 × 452 pt, including the 32 pt title bar observed on the
  validation Mac. The artwork/content area is 640 × 420 pt. Finder chrome and
  window geometry should be checked again on the oldest supported macOS.

CoreGraphics, CoreText, ImageIO, Swift, Clang, and `tiffutil` are supplied by macOS
and Xcode. No Homebrew, pip, npm, network asset, or new app dependency is required.
The system font can evolve with macOS; regeneration is reproducible in layout and
process, not a promise of identical font rasterization across OS versions. DMGs
also contain filesystem timestamps/IDs and are not byte-for-byte reproducible.

Generate the artwork without building an app or mounting a disk image:

```bash
tools/build_dmg.sh --artwork-only build/dmg-artwork
cp build/dmg-artwork/background.svg assets/dmg/background.svg
```

## Packaging and release integration

The previous `tools/release.sh` copied the app and the Applications symlink to a
temporary directory and ran `hdiutil create`. Only that packaging step now calls
`tools/build_dmg.sh`. Archive, Developer ID export, app/helper signature checks,
app notarization/stapling, DMG signing/notarization/stapling, and Gatekeeper checks
retain their existing order and arguments. The app bundle is copied with `ditto`
and is not changed by packaging.

Build an **unsigned DMG** from an already-built app:

```bash
tools/build_dmg.sh /path/to/AppPlanter.app build/AppPlanter-preview.dmg
```

The output must not already exist. The script creates a temporary HFS+ read/write
image, mounts it without opening Finder, generates `.DS_Store` against the mounted
background, ejects it, converts it to compressed read-only UDZO, verifies the
image, and moves it into place. Only `AppPlanter.app` and the `/Applications`
symlink are visible. Temporary app copies are unregistered from LaunchServices
before removal. If ejection fails, the temporary directory is retained and its
path is printed instead of deleting a mounted image's contents.

The normal release entry points remain:

```bash
tools/release.sh --skip-notarize
tools/release.sh
```

The packaging helper never signs, submits, or publishes anything. Use the existing
release checklist for a distributable artifact; a preview DMG is not a release.

## Finder metadata

`tools/dmg/FinderStore.swift` writes a bounded, single-leaf `.DS_Store` using only
the records this layout needs. Its buddy allocator reserves the header and emits
nonoverlapping allocated/free ranges. It refuses to exceed a 4096-byte leaf.
`bwsp` requests hidden toolbar, sidebar, path bar, tab bar, and status bar; `icvp`
sets the picture, icon and text sizes, and manual arrangement; `Iloc` stores the
two icon positions. Finder's existing-window state and user view preferences can
override some chrome settings, so validate by opening the DMG as a new window.

The background reference is created **after mounting**, since it contains the
volume and file identities. `Alias.c` is a small native bridge to the legacy
Carbon Alias Manager: Finder still requires an AliasRecord in
`backgroundImageAlias`, rather than modern URL bookmark data. The legacy calls
are isolated to the packaging tool, not linked into AppPlanter. No Finder
AppleScript, Automation permission, Accessibility permission, or screen capture
is required to build the DMG.

Format references (not runtime dependencies):

- [dmgbuild's Finder settings and mounted background handling](https://github.com/dmgbuild/dmgbuild/blob/main/src/dmgbuild/core.py)
- [DSStore's format implementation and background alias notes](https://github.com/sindresorhus/DSStore)

## Validation

For an automated readback of a generated DMG:

```bash
mkdir -p build/dmg-check-volume
hdiutil attach build/AppPlanter-preview.dmg -readonly -nobrowse -noautoopen \
  -mountpoint "$PWD/build/dmg-check-volume"
/usr/bin/python3 tools/dmg/verify_layout.py build/dmg-check-volume
diff -qr /path/to/AppPlanter.app build/dmg-check-volume/AppPlanter.app
hdiutil detach "$PWD/build/dmg-check-volume"
```

The verifier is independent of the writer and uses Python's standard library. It
checks the allocator's alignment and complete address-space coverage, B-tree and
record structure, window/chrome settings, icon positions, actual Applications
symlink, visible root items, and both TIFF representations and their DPI.

Implementation-session checks on 2026-11-29:

- Current checkout's unsigned Release build: passed with Xcode outside the
  restricted execution sandbox; initial restricted build could not run Swift
  macros correctly. App code was not changed.
- Background export: 640 × 420 / 1280 × 840, at 72 / 144 dpi.
- DMG generation and `hdiutil verify`: passed.
- Mounted DMG metadata/TIFF readback: passed.
- Source app versus packaged app, `diff -qr`: identical.
- Finder review found and corrected unreadable black labels and a clipped footer
  caused by counting the title bar inside the artwork height.
- Opening the validation DMG normally in Finder: all four text lines visible,
  actual icons correctly positioned, background alias resolving after remount,
  toolbar/sidebar/tab/path/status chrome hidden.
- Explicit Light and Dark appearance: visually checked, including selected
  AppPlanter and Applications labels. Appearance was restored to its original
  **Automatic** setting, and the test window was closed.
- The normal Finder-mounted volume passed the same metadata/TIFF and bundle
  comparison checks after remount. Test volumes were then ejected and temporary
  development app copies removed/unregistered; preexisting mounts were retained.
- No app was launched from the test DMG, and no drag-install was performed. The
  validation DMG contains the current checkout's unsigned Release build. Formal
  Developer ID signing, notarization and Gatekeeper checks were not run.

Before release, confirm on the final signed/notarized artifact:

- Open the DMG normally; verify all four text lines are visible and chrome is
  hidden, with the icons and labels inside their intended spaces.
- Verify light and dark appearance, selected/unselected labels, Retina and 1x
  displays, and the minimum supported macOS version.
- Confirm the Applications item opens `/Applications`; drag-install and launch
  only on the clean-machine profile used by the existing release checklist.
- Run the existing full signing/notarization/Gatekeeper workflow. Those network
  and credential-dependent stages are not established by local preview checks.

Do not leave development copies or test DMGs mounted while validating the hosts
helper. The existing release checklist explains the duplicate bundle-ID/build
number issue. Unmount only volumes created for this check; preserve any preexisting
mounts and installed apps.
