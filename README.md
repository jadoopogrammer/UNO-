# UNO Master

A portrait, Android-first UNO card game built with Flutter, dressed in the
**Royal Casino Luxe** theme: burgundy velvet, gold foil serif titles, a
bulb-lit Grand Plaque loading screen, and the code-drawn Card Fan Crest logo.
No image or font assets — the cards, crest, plaque, and backgrounds are all
drawn in code, and the music and sound effects are synthesized at runtime.

## Game modes

- **Solo match (vs bots)** — Play against AI opponents. Choose the table
  size (2, 3, 4, 6, 8, or 10 players including you) and your player name
  before the match starts.
- **Host local game** — Host a multiplayer room on your local network.
  Works over a shared Wi-Fi router, with the host phone's personal
  hotspot, or via Bluetooth tethering assist (Bluetooth tethering
  creates the local network; the game itself connects over that
  network, not directly over Bluetooth), so friends nearby can join
  without internet access. The waiting room shows a 6-digit **room
  code** — share it with your friends, they must enter it to join.
- **Join local game** — Join a hosted room on the same Wi-Fi, hotspot,
  or Bluetooth tethering network. Nearby rooms are discovered
  automatically; a manual IP entry is available as a fallback if
  auto-discovery doesn't find the host. Either way you enter the
  host's 6-digit room code to join. If your connection drops mid-game
  the app reconnects automatically and your seat is held briefly.

The lobby also has a **How to Play** guide, a player profile (name saved
between sessions), and audio settings (background music and sound effects,
including picking your own music file from device storage).

## Rules

Official UNO rules are the default: match the discard pile by color, number,
or symbol; Skip, Reverse, Draw Two, Wild, and Wild Draw Four behave as
expected; call **UNO** when you're down to one card or risk a penalty.

The official **Wild Draw Four challenge** is implemented: the next player
may challenge whether a +4 was played legally (i.e. while holding a card
of the current color), with the penalty going to whoever was wrong.

A **House Rules** screen offers 14 optional rule toggles plus a per-turn
timer. All 14 are implemented:

1. **Card Stacking** — +2 on +2, +4 on +4; the penalty accumulates.
2. **Draw Until Match** — keep drawing until you can play (timer pauses).
3. **7-0 Hand Swap** — a 7 swaps hands with a chosen player; a 0 shifts
   every hand around the table.
4. **Jump-In** — play an identical card out of turn.
5. **Skip Bounce** — playing a Skip passes the skip forward.
6. **Pure Wild +4** — Wild Draw Four may be played anytime, no challenge.
7. **Mercy Rule** — a hand of 15+ cards is eliminated.
8. **Double Play** — matching number pairs may be played together.
9. **Super Stack** — a +2 may stack on a +4.
10. **Quick Blitz** — fast 15-second turn timer.
11. **Safe UNO Protection** — friendly grace period after reaching one card.
12. **Reverse Deflection** — Reverse bounces draw penalties back.
13. **Blind Mystery Draw** — a drawn card that matches is auto-played.
14. **Monopoly Color Lock** — locks the current color for two turns.

**Multiplayer compatibility:** the host and every joining player must run
the **same build** of the game. Recent builds added protocol messages
(for example pass-after-draw and the +4 challenge), so mixing old and new
builds in one room will not work reliably — update everyone first.

**Versioning / release process:** the app version lives in
`pubspec.yaml` as `version: <name>+<build>` (currently `1.1.0+2`).
**Bump the build number (the part after `+`) for every Play Store
upload** — Play rejects an upload whose build number (`versionCode`)
is not higher than the previous one, even if the version name changed.
Bump the version name too for user-visible releases (e.g. `1.1.0+2` →
`1.1.1+3` for a patch, `1.2.0+4` for a feature release). You can also
override at build time with `flutter build appbundle
--build-name=1.1.1 --build-number=3`, but keeping `pubspec.yaml` as
the single source of truth is preferred so the repo always shows what
was shipped.

**Release signing:** release builds are signed from
`android/key.properties` when that file exists; without it they fall back
to debug signing for local testing only and must not be published. See
the "Phase 2 signing setup" section of `CHANGES_AUDIT.md` for the exact
`keytool` steps to create your own upload keystore.

## Running the game

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install)
installed and an Android device or emulator connected.

```sh
flutter pub get
flutter run
```

The game is locked to portrait orientation and is designed for phones.
To check the code and run the tests:

```sh
flutter analyze
flutter test
```

## Project structure

```
lib/
  main.dart              App entry point, theme, portrait lock, audio init
  audio/                 Procedural music/SFX synthesis and playback
  engine/                Game engine, deck, rule validation, bot AI
  models/                Cards, players, game state, rules, saved profile
  network/               Local multiplayer: host server, client,
                         LAN room discovery, packet definitions
  ui/
    screens/             Loading, lobby, game, host/join waiting rooms
    cards/               Code-drawn UNO card widget
    hand/                Player hand layout
    table/               Game table widgets
    theme/               Royal Casino Luxe colors and plaque/velvet widgets
    widgets/             Card Fan Crest logo and other shared widgets
    audio/               Audio settings dialog
test/                    Engine unit tests and the app widget test
android/                 Android app configuration and launcher icons
```

## Theme

Royal Casino Luxe throughout: burgundy velvet damask with a double gold
frame, notched gold/dark plaque buttons, gold-foil serif UNO / MASTER
titles, the Grand Plaque loading screen with chasing marquee bulbs, and the
Card Fan Crest (gold shield, fan of four cards, crown, laurel) as the logo
and app icon.
