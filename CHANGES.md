# UNO Master — Grand Plaque Loading Screen + Card Fan Crest Logo

Royal Casino Luxe theme, now with Muhammad's chosen **Grand Plaque**
loading screen (rebuilt in **portrait**) and **Logo D: Card Fan Crest**
as the game logo and app icon.

## What's new

### Loading screen (`lib/ui/screens/loading_screen.dart`, new)
- Portrait composition: burgundy velvet damask + double gold frame +
  spotlight wash from above.
- **Card Fan Crest logo as the hero** at the top.
- **Grand Plaque title plate** below it: ornate notched plaque, dark
  burgundy with gold rim, marquee bulbs chasing around the border
  (animated), gold serif **UNO / MASTER**, and UNO card backs peeking
  out behind both sides — like the reference.
- Dotted gold progress lights up over ~2.8 seconds,
  **ENTERING THE ROYAL TABLE...**, rotating gameplay tips, version line.
- Then it fades into the lobby. **Tap to skip** after the first moment.
- Startup, audio init and profile behavior in `main()` are unchanged;
  the loading screen is simply the first screen now.

### Logo (`lib/ui/widgets/card_fan_crest_logo.dart`, new)
- Code-drawn Card Fan Crest: gold shield, fan of red/yellow/green/blue
  UNO cards, crown with jewels above, laurel branches at the sides.
  No image asset, so it stays sharp at every size.
- Used on the loading screen, as a small mark in the home-screen
  footer, and rendered to generate the app icons.

### App icon
- Android: `ic_launcher.png` + `ic_launcher_round.png` for mdpi (48),
  hdpi (72), xhdpi (96), xxhdpi (144), xxxhdpi (192); adaptive icon
  (foreground 432 + burgundy background color + `mipmap-anydpi-v26`
  XML) for modern launchers.
- `play_store_icon.png` (512x512) for the Play Store listing.
- iOS: full `AppIcon.appiconset` with `Contents.json` (bonus).

## What did NOT change
- `lib/engine/`, `lib/models/`, `lib/network/`, `lib/audio/` are
  byte-identical to the original project. All game logic, LAN
  multiplayer, bots and audio are untouched.
- No new packages, no assets, `pubspec.yaml` unchanged.

## Install
1. Back up `E:\uno_game\lib` (rename it to `lib_backup`).
2. Extract this zip and copy its `lib` folder into `E:\uno_game`.
3. Copy the zip's `android` folder into `E:\uno_game`, merging with
   your existing `android` folder (this only adds/replaces launcher
   icon files under `android\app\src\main\res\`).
   - If your `AndroidManifest.xml` uses a different icon name than
     `@mipmap/ic_launcher`, either rename these files to match or set
     `android:icon="@mipmap/ic_launcher"` (and
     `android:roundIcon="@mipmap/ic_launcher_round"`).
4. (Optional, iOS) Copy the `ios` folder contents over yours the same way.
5. Run:
   ```
   flutter pub get
   flutter analyze
   flutter run
   ```
6. If the home-screen icon still shows the old one, uninstall the old
   app from the phone first, then install again — launchers cache icons.

## Verification done
- `flutter analyze`: **No issues found.**
- Widget/golden tests (11 total, all passing): loading screen renders
  in portrait at 390x844 and fits 360x640 without overflow, loading
  navigates to the lobby when complete, home screen still renders with
  the approved composition, crest logo + icon renders at large/small sizes.
- Not run on a physical phone: please sanity-check the loading -> home
  transition, tap-to-skip, and the new launcher icon on your device.

## Honest note
The crest and plaque are drawn in code to match your reference images
in composition, colors and mood; they are clean vector-style artwork,
not a pixel-for-pixel copy of the photographic render. That also means
the logo stays crisp from the 48px launcher icon to the loading screen.
