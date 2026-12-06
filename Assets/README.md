# Closer visual assets

Closer uses native SF Symbols for interface actions and an original C/minus monogram for its app icon. The monogram is original project artwork; no SF Symbol, third-party logo, stock asset, font or remote image is embedded in it. System symbols and running applications' icons stay in their native macOS UI contexts.

- Editable master: `Closer.icon/icon.json` and `Closer.icon/Assets/Closer.svg` (1024×1024 vector canvas).
- Compatibility asset: `Closer.icns`, generated from that master by Apple's asset compiler, with ten representations from 16×16 to 1024×1024 pixels. Keep this file with the source so packaging also works with Command Line Tools or older Xcode.
- Modern output: ignored `build/icon-assets/Assets.car` and a small companion `.icns`, compiled automatically by `build-app.sh` when Xcode 26+ is selected. Bundle metadata selects the catalog icon; legacy packaging selects the full `.icns` instead.

The default background is deep teal (`#05666f`, rounded from sRGB 0.020/0.400/0.435), with white foreground. Dark appearance uses the system dark tile and a brighter mint foreground (sRGB 0.350/0.900/0.880). Keep the silhouette the same across appearances. The SVG has no background, platform mask, shadow, raster content, text glyphs or external references. The compiler supplies platform treatment; don't add another rounded tile or baked shadow to the SVG.

After changing the master, regenerate the complete checked-in fallback with Xcode 26+:

```sh
./scripts/build-icon.sh --update-fallback
./scripts/build-app.sh
```

Then inspect small sizes, light/dark UI, and the real bundled icon; validate the signature. Rebuilding icons alone does not refresh an already running app's cached images. Use a fresh QA bundle identity when verifying a change. Do not reset global icon caches or change system appearance preferences for this task.

Fallback updates copy to a private temporary file before replacing the existing icon. A failed copy preserves the previous fallback; a failed fallback installation also restores the previous compiled outputs. An abrupt crash can leave `Assets/.closer-fallback.*` temporary files alongside the build lock/staging artifacts. Inspect the lock and any `build/.closer-icon.*/previous` backup before recovery; never clear an active build's lock. These ordinary-error safeguards do not make the multi-file update crash-atomic.

Interface rules: preserve native application artwork; keep a fixed square image slot and aspect ratio, hide decorative images from accessibility, and supply the application's name as adjacent text. Use native SF Symbols with semantic foreground colors for actions/status; never use a symbol as the app logo. No hero graphics, photography, mascots or animations are needed for this utility.

Run `./scripts/test-build-icon.sh` after changing the icon pipeline; it exercises the fallback, rollback and lock handling with simulated tools.
