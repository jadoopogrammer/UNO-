# UNO Master — Audit Fixes

## Phase 1 — Core fixes (2026-12-13)
Verified: `flutter analyze` clean; `flutter test` 62/62 passed.

- **C-01 / H-06 / H-07 Multiplayer identity & chat** (`game_server.dart`, `game_packet.dart`, `game_client.dart`): player id bound to WebSocket at handshake; packets with mismatched/unbound senderId dropped+logged; actions use bound id only; duplicate/host/bot id handshakes rejected with error+close, socket map never overwritten, disconnect cleanup identity-checked; rematch/startDealing host-gated; chat sender id/name server-derived, text trimmed/truncated to 300 chars, rate limit 5 msgs/3s per connection, private recipient must exist. Malformed packets dropped, never crash handler. Host (in-process) and bots (server-side) have no socket and are unaffected.
- **H-02 Bot UNO**: multiplayer bot plays first, then calls UNO at exactly 1 card (was calling at 2, a no-op). Solo bot already correct. Bots resolve drawn-card state (play drawn or pass), no stall loop.
- **H-08 copyWith clearing** (`game_state.dart`): sentinel pattern — omit=keep, explicit null=clear, value=set — for topDiscardCard, pendingWildCardId, winnerId, lastActionDescription, explicitDrawPileCount, drawnCardId, unoVulnerablePlayerId. Unit-tested per field.
- **M-01 Quick Blitz**: game screen timer uses `rules.effectiveTurnTimeout` (15s).
- **H-03 Draw-and-play**: standard draw of a playable card keeps turn with `GameState.drawnCardId` set; only that card may be played, or PASS (new Royal PASS plaque, drawn card highlighted, others dimmed). Unplayable draw passes as before. Penalty draws and drawUntilMatch grant no play. Engine `passTurn()`, protocol `PacketType.passTurn` + `GameClient.sendPassTurn()` (new packet type — host and clients must run the same build). Timer expiry in drawn state passes. Solo/host/client + bots handled.
- **H-05 catchUno**: challenger must be a real in-game player != target; target at 1 card, UNO uncalled, and inside the catch window (`unoVulnerablePlayerId`: opens when a player ends an action at 1 card uncalled, closes when next player completes an action, UNO is called, or catch succeeds). Invalid catch = unchanged state. Catch allowed during colorSelectionPending; not in lobby/roundOver/gameOver/challengePending.
- **Widget test**: rewritten for loading screen -> lobby (START SOLO MATCH etc.), bounded pumps for repeating animations. Lobby footer row wrapped in FittedBox (overflow under test font).
- **L-01/L-02/L-03**: proper README, accurate pubspec description, `deprecated_member_use` suppression removed and the deprecated uses fixed (`material_ui` imports, `translateByDouble`, Switch `activeThumbColor`). `android.rar` removed from repo, `*.rar` gitignored.

### Remaining after Phase 1
House rules implementation, +4 challenge, release signing, discovery/Bluetooth/audio/profile/reconnection (Phases 2-3).

## Phase 2 signing setup

Release builds are no longer hard-wired to the debug key. `android/app/build.gradle.kts` now loads `android/key.properties` if it exists and signs the release build with the keystore named there. If the file is absent, the release build falls back to debug signing (with a warning comment in the Gradle file and a `WARNING` line printed during the build) so `flutter run --release` keeps working for local testing. A debug-signed build must not be published or shared as a release: Google Play rejects it, and it cannot update a properly release-signed install (or vice versa). No keystore, password, or `key.properties` file was generated as part of this change — Muhammad creates and owns them himself, using the steps below. `.gitignore` now covers `key.properties`, `*.jks`, and `*.keystore`.

### 1. Create the upload keystore (run this yourself, once)

`keytool` ships with the JDK (and with Android Studio's bundled JDK). Run:

```sh
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

It will ask you to choose a keystore password (and a key password — pressing Enter reuses the keystore password), then your name/organization details for the certificate. Pick strong passwords and store them in a password manager; they cannot be recovered if forgotten.

Where to put the resulting `upload-keystore.jks`: preferably **outside the repo** entirely (for example in a private folder on your PC that you back up). Putting it in `android/` also works because `*.jks` is gitignored, but outside the repo is safer — it can then never be committed or zipped up with the project by accident.

### 2. Create `android/key.properties`

Create a file named `key.properties` in the `android/` folder (next to `settings.gradle.kts`, **not** inside `android/app/`), with exactly these four lines. Replace every placeholder with your real values:

```properties
storePassword=<your keystore password>
keyPassword=<your key password>
keyAlias=upload
storeFile=<path to upload-keystore.jks>
```

`storeFile` is resolved relative to `android/app/`, so:

- keystore kept in `android/`: `storeFile=../upload-keystore.jks`
- keystore kept outside the repo: use its absolute path with forward slashes, e.g. `storeFile=C:/Users/YourName/keys/upload-keystore.jks`

### 3. Build the release

```sh
flutter build appbundle --release
```

If `android/key.properties` is present, the bundle/APK is signed with your upload key. If you see the `WARNING: android/key.properties not found` line, the build was debug-signed — do not publish it.

### Warnings

- **Never commit or share the keystore or its passwords.** Not to GitHub, not in a zip, not in chat. `key.properties`, `*.jks`, and `*.keystore` are gitignored, but double-check `git status` before committing anyway. Anyone holding the keystore + passwords can sign apps as you.
- **Back the keystore up** in at least one safe place separate from your PC (encrypted backup / password-manager attachment). If you lose it, you cannot sign updates for installs made with it.
- **Play App Signing:** when you publish on Google Play, enroll in Play App Signing. Google then holds the final app signing key and this keystore is only your *upload* key; if the upload key is ever lost or compromised, Google support can reset it. Without Play App Signing (or for direct APK sharing), losing this keystore means users cannot update in place — they would have to uninstall and reinstall.

### Version process

Bump `version:` in `pubspec.yaml` for every release, in the form `version: <versionName>+<buildNumber>` (for example `1.0.1+2`). The part after `+` becomes Android's `versionCode` and must increase with every upload to Google Play — Play rejects a bundle whose version code was already used. The part before `+` is the version name users see.

## Phase 2 — All house rules + official +4 challenge (2026-12-13)
Verified: `flutter analyze` clean; `flutter test` 195/195 passed (Phase 1: 62).

All 14 house rules now enforced in engine + solo bots + multiplayer (server-validated, bound-id) + Royal UI prompts/highlights:
1. Stacking, 2. Draw Until Match, 3. 7-0 (verified + tests), 10. Quick Blitz (Phase 1).
4. **Jump-In**: identical non-wild card out of turn; effects apply, turn continues from jumper; blocked during reaction/penalty/drawn-pending. Bots jump ~50%.
5. **Skip Bounce**: reaction window for next player holding a Skip; chain bounces; decline = skipped. 2-player unchanged.
6. **Pure Wild +4**: anytime, no challenge/legality; overrides official challenge.
7. **Mercy**: >=15 cards after draws/penalties/7-0 => eliminated (hand leaves play, skipped in turn order, sole active player wins, announcement shown).
8. **Double Play**: same-number pair, first playable, second sets active color, PLAY PAIR button, bots pair ~60%.
9. **Super Stack**: +2 on +4 and +4 on +2 (cross-stack even without allowStacking; same-type still needs allowStacking).
11. **Safe UNO**: one completed action of grace before catch is valid (`unoCatchableAfterActions`).
12. **Reverse Deflection**: reaction window to bounce draw penalty back with a Reverse; chains; decline resumes penalty/stack flow.
13. **Blind Mystery Draw**: drawn playable card auto-plays; drawn wild must be played with color choice (no PASS).
14. **Monopoly Color Lock**: wild color locked 2 turns, active color forced, wild choices forced, lock chip in UI.
**Official +4 Challenge** (default on): challengePending window — bluff (held active color) => +4 player draws 4, challenger keeps turn; no bluff => challenger draws 6 and loses turn; accept => draw 4, lose turn. `challengeBluff` never serialized to clients. Precedence: Pure Wild > challenge/legality; stacking/Super Stack disables challenge window (penalty flow); challenge beats deflection; reactions block normal actions. Official challenge off + Pure Wild off => +4 illegal while holding active color (engine throws).
Protocol additions: PacketType jumpIn/playDouble/react/declineReaction (host+clients same build required). Server reaction safety timeout 20s auto-decline; reactor disconnect auto-declines.
Lobby gained the missing Official +4 Challenge toggle. Flaky pre-existing drawPileCount test expectations made range-based (starting action card may draw).

## Phase 3 — Remaining audit items (2026-12-13)
Verified: `flutter analyze` clean; `flutter test` 299/299 passed (twice; Phase 2: 195, Phase 1: 62).
Android APK build NOT run: no Android SDK/Java in this environment. All android XML validated; Kotlin/Gradle changes follow standard patterns but need first compile on Muhammad's machine (`flutter build apk --debug`).

- **M-03 Cleartext**: `network_security_config.xml` added, `usesCleartextTraffic` removed. Mitigated: Android NSC scopes by hostname, cannot whitelist private IP ranges, and LAN peers are arbitrary IPs — config therefore permits cleartext for the platform stack with the limitation documented in the XML; app code only aims cleartext ws/http at LAN/user-entered peers. Add a domain-config if a public backend ever exists.
- **M-04/M-05 Discovery**: UDP beacon/probe primary (2s); HTTP subnet probe fallback only, first after 4s then 4s->8s->12s backoff, <=64 IPs/round, <=16 concurrent, 400ms timeout, targeted gateways + rotating own-subnet window (/24-/30 only). Broadcast from real prefix length via native `getNetworkInterfaces` (Dart /24 fallback documented). Stream onCancel/stop cancels timers/sockets/lock; lobby join dialog dismissal/rescan leaks fixed.
- **M-06/M-09/L-07 Bluetooth**: runtime BLUETOOTH_CONNECT permission flow (Android 12+), typed `HardwareResult`/`HardwareStatus` (unsupported/noPermission/error/unknown distinct), UI honestly labeled "Bluetooth Tethering Assist" everywhere (incl. connection_mode strings), distinct permission/unsupported/error/off states with Settings/Retry.
- **M-07/M-08 Hotspot/ARP**: reflection fully guarded, tri-state enabled/disabled/unknown (never false "off"), interface heuristic fallback; ARP read guarded, optional-only, never primary discovery.
- **M-10/M-11/M-12/M-18/L-06 Audio**: runApp first, audio init async; initialized flag only on success, logged failures, retryable, concurrent-init guard; settings persisted JSON in app files dir (bgm/sfx on-off, volumes, custom track copied into app files, missing-file fallback); 4-player SFX pool round-robin.
- **M-13/M-19 Profile**: app files dir via platform channel (no hardcoded /data paths), legacy profile migration, field validation/clamps, corrupt file -> defaults + `.bak` kept, logged errors.
- **M-14 Logging**: no empty catch blocks remain in lib/; tagged `dart:developer` logs (uno.server/client/packet, LanDiscovery, AudioManager, HardwareManager...); client errors surface on errorStream + UI snackbars/banners.
- **M-15 Reconnection**: session tokens + 60s seat grace in-game (lobby leave immediate), client auto-reconnect every 3s up to 60s with token+room code, state resync, reconnecting/reconnected + opponent-disconnected banners. After grace: seat removed from roster, server force-moves zombie seat so game continues; rematch excludes removed players. Disconnected current player stalls up to grace unless host turn timer forces a move (by design).
- **M-16 Packet validation**: strict deserialize (64KiB cap, object, type whitelist, senderId/payload/timestamp types), malformed dropped+logged, fuzz-ish tests.
- **M-17 Server auth**: 6-digit room code required for guests (host screen shows it big, guests enter it on join; not in discovery beacon), per-player session tokens (constant-time compare), unauthenticated/mismatched packets rejected (Phase 1 binding). LAN threat model; code has no handshake rate limit — do not expose to internet.
- **L-04/L-05**: template TODOs removed, version 1.1.0+2, release process documented.
- **Edge tests** (audit S7): reshuffle, 1-card discard, double-play attempt, +4 last card, win with pending penalty, rematch reset, bot 1 card. Note documented behavior: last-card +2/+4 wins before penalty is drawn/tallied (official scoring variant not implemented).
- Also fixed: host waiting-room dispose stopping the server mid-match on match start (handoff flag).

## Audit ID status table
| ID | Status | Notes |
|---|---|---|
| C-01 identity trust | Fixed | Socket-bound identity, bound-id actions |
| C-02 debug signing | Needs-Muhammad | key.properties wiring done (Phase 2); he generates keystore/passwords, see signing section |
| H-01 house rules | Fixed | All 14 + challenge (Phase 2) |
| H-02 bot UNO | Fixed | Play-then-call, solo+multiplayer |
| H-03 draw-and-play | Fixed | drawnCardId + PASS, all modes/bots |
| H-04 +4 challenge | Fixed | Full state machine, bluff never serialized |
| H-05 catch validation | Fixed | Window + challenger validation (+Safe UNO grace) |
| H-06 duplicate IDs | Fixed | Rejected; token reconnect allowed |
| H-07 chat trust | Fixed | Server-derived identity, cap, rate limit |
| H-08 copyWith clearing | Fixed | Sentinel, tested |
| M-01 Quick Blitz | Fixed | effectiveTurnTimeout |
| M-02 stale wild state | Fixed | Via H-08 sentinel |
| M-03 cleartext | Mitigated | NSC in place; Android cannot scope private IPs (documented) |
| M-04 subnet scanning | Fixed | UDP-first, capped/backoff fallback |
| M-05 /24 broadcast | Fixed | Real prefix length via native channel |
| M-06 Bluetooth transport | Mitigated | Honest tethering-assist labeling; no direct BT transport (by design now) |
| M-07 hotspot hidden API | Mitigated | Guarded + unknown state + heuristic |
| M-08 ARP discovery | Mitigated | Optional-only, guarded |
| M-09 BT permissions | Fixed | Runtime request flow, typed states |
| M-10 audio delays start | Fixed | runApp first, async init |
| M-11 audio init errors | Fixed | Success-only flag, logged, retry |
| M-12 custom music persist | Fixed | Settings JSON + track copied to app files |
| M-13 hardcoded profile path | Fixed | Channel files dir + migration |
| M-14 silent network errors | Fixed | Tagged logging, no empty catches |
| M-15 reconnection | Fixed | Token + 60s grace + auto-reconnect/resync |
| M-16 packet parsing | Fixed | Strict validation + size cap + tests |
| M-17 server auth | Fixed | Room code + session tokens (LAN model) |
| M-18 SFX single player | Fixed | 4-player pool |
| M-19 profile persistence | Fixed | Validation, corrupt fallback, logged |
| L-01 README | Fixed | Proper readme |
| L-02 pubspec description | Fixed | Accurate description |
| L-03 deprecated suppression | Fixed | Suppression removed, deprecated uses migrated |
| L-04 metadata/TODOs | Fixed | Cleaned |
| L-05 version process | Fixed | 1.1.0+2 + documented process |
| L-06 audio settings persist | Fixed | See M-12 |
| L-07 Bluetooth empty results | Fixed | Typed results |

## What Muhammad must still do
1. Generate release keystore + key.properties himself (steps in Phase 2 signing section); never commit/share them.
2. First Android compile on his machine: `flutter build apk --debug` (Kotlin/Gradle uncompiled here), then device tests: solo all house rules, 2-device LAN host/join with room code, wrong code, disconnect/reconnect within 60s, chat, Bluetooth tethering permission flow, hotspot discovery, audio persistence after restart, profile migration.
3. Play Store listing/privacy/signing enrollment when publishing.
Protocol changes (same build required host+clients): passTurn, jumpIn, playDouble, react, declineReaction packets; handshake requires roomCode; handshakeAck carries sessionToken; state JSON gains reaction/lock/drawn/eliminated fields.
