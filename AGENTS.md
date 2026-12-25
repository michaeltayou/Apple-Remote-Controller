# Apple TV Remote — Agent Guide

> Separate project from the ATUM web platform in the parent folder.
> Flutter + Kotlin + Chaquopy (embedded Python/pyatv) + pure-Dart ESPHome lamp client.
> Human docs: [`README.md`](README.md) — this file holds agent-only knowledge.

## Current state (all working, on-device verified)

Controls **Apple TV 4K Gen 3 "Séjour"** (tvOS 27.2.1, 192.168.1.180) and the
**living-room lamp** (NodeMCU ESP8266, ESPHome 2026.11.2, `lampe-chambre.local`,
TCP 6053). Phone: Samsung Galaxy A53, usually via USB adb (`RZCTB1Q683H`;
Wi-Fi adb `192.168.1.163:5555` is flaky). Release APK ~80 MB, installed.

Features: TV remote (touchpad/D-Pad hold-repeat, transport ⏮/±10s/⏭,
drag-to-seek scrub bar, volume row, keyboard input, power sleep+wake via
Wake-on-LAN, pairing persists, auto-connect, in-place reconnect overlay,
hardware volume keys → TV volume); **Apps sheet** ("Detect my apps": ~110
bundle-ID catalog, launch-probe = detection, saved grid + manual add);
**Living tab** (room hub for the ESPHome living-room lamp and Yeelight);
**Bedroom tab** (HA-backed Lexman light over **Zigbee** since 2025-12-25 — was
BLE via a custom Pi integration, now retired; the HA entity id stayed
`light.lexman_bulb` via an entity-registry rename of the ZHA entity
`light.adeo_zbek_2`, so phones needed no reconfiguration. The Zigbee bulb
has no scene effects beyond `colorloop` — the app's moods (Night/Sleep/Relax/
Reading/Love/Daylight/Nightclub) are plain kelvin/brightness/RGB/effect
presets via `BedroomLightController.applyPreset`, and the LockStar widget's
Night/Day buttons send `color_temp_kelvin`+`brightness_pct` — NOT the old
`kelvin` field, which HA removed (service call silently fails));
**Home Assistant** (shared REST source for TV
and lights; token lives only on the phone — never commit);
**Shade media card** (`TvMediaService`: foreground `MediaSessionCompat` card in
Android's notification shade + lockscreen + Bluetooth buttons).

## ⚠️ THE build rule (this bit us ~5 times)

Dart-only changes are silently NOT rebuilt — neither `flutter clean` nor
 Gradle up-to-date checks are reliable here. Before EVERY install:

```powershell
cd android; $env:JAVA_HOME="C:\Program Files\Android\Android Studio\jbr"
.\gradlew.bat --stop; cd ..
flutter clean
Remove-Item -Recurse -Force build, .dart_tool, android\.gradle
flutter pub get
flutter build apk --release
# VERIFY the new code is inside the APK before installing:
#   lib/arm64-v8a/libapp.so must contain a NEW runtime string (not a comment —
#   comments are stripped in AOT!)
adb -s RZCTB1Q683H install -r build\app\outputs\flutter-apk\app-release.apk
adb -s RZCTB1Q683H shell am force-stop com.example.appletv_remote
adb -s RZCTB1Q683H shell am start -n com.example.appletv_remote/.MainActivity
```

Also: `run-as` only works on the DEBUG build (pull `files/pyatv.conf` creds by
briefly installing debug — same signature, data persists). Python changes:
check with `compile(src,'x','exec')` (ast.parse misses `global` errors).

## Hard-won facts

### Gradle / Chaquopy layout (load-bearing)
- Flutter needs AGP/Kotlin in `android/settings.gradle`; Chaquopy finds AGP only
  on the **app module's buildscript classpath** → `app/build.gradle` has a
  `buildscript { classpath AGP + chaquopy }` block + `apply plugin:` (the
  `plugins {}` DSL can't resolve same-file buildscript plugins).
- Python target **3.10** = the build machine's `python` (Chaquopy pip runs
  under it; minor versions must match). Groovy trap: `version = "3.10"` inside
  `chaquopy { defaultConfig { py -> ... } }` binds to Project.version — write
  `py.version = "3.10"`.
- **Pip pins** (`app/build.gradle`): `pyatv==0.14.5`, `cryptography==42.0.8`
  (newest Chaquopy Android wheel), `pydantic<2` (v2 needs Rust pydantic-core),
  `srptools==1.0.1` (2.0 broke SRPClientSession). No explicit Chaquopy runtime
  dependency (plugin injects it).

### pyatv 0.14.5 + tvOS 27 (verified against the real device)
- `FileStorage(filename, loop)` takes the loop (removed in 0.15+; bridge tries both).
- **Pairing never persists by itself** — must call `storage.save()` after pairing.
- Storage iteration = `storage.settings` matched by protocol identifiers
  (NOT `storage.configs` — doesn't exist).
- Connect needs a FRESH scan config; app scans before auto-connecting.
- tvOS 27 killed: `FetchAttentionState` (power state) and
  `FetchLaunchableApplicationsEvent` (app list) — both timeout, Apple-side,
  all pyatv versions. Workarounds: power tracked locally + WoL wake;
  app "detection" by launch-probing bundle IDs.
- `_launchApp` responses: installed app → clean; missing →
  `_eu/_ec FBSOpenApplicationErrorDomain`. Bridge wraps `_send_command` to
  raise on launch errors (pyatv ≤0.14.5 silently ignores them).
- Verified bundle IDs: Music = `com.apple.TVMusic` (tvOS 27 renamed it!),
  HBO = Max `com.wbd.stream`, TV app = `com.apple.TVWatchList`,
  Settings = `com.apple.TVSettings`, App Store = `com.apple.TVAppStore`.
- Connection lifecycle: ONE reconnector only (event-driven); stale
  `connection_lost` from deliberately-closed links must be ignored
  (`_DeviceListener(atv)` identity check) or you get reconnect storms.
  `_connect_async` swaps links atomically (new before old closes).

### Lamp (ESPHome native API, pure Dart in `lib/services/lamp_service.dart`)
- Frame: `0x00` varint + varint length + varint msg-type + protobuf payload.
  Handshake = Hello(1)/HelloResponse(2) ONLY (Connect removed in ESPHome
  2026.1.0). ListEntities(11)→Done(19); Switch entity 17 / Button entity 61;
  SwitchCommand 33 (key=fixed32 field1, state=field2), ButtonCommand 62.
- Entities matched by EXACT name: `Lampe`, `Luminosité +/-` (é!), `Kelvin +/-`,
  `Jumeler`; keys cached in memory.
- Persistent session reused per press (connect-per-press caused ~1 s lag);
  mDNS cached; ping(7/8) after 20 s idle; ≥300 ms between physical presses.
- "connecting" status must NOT downgrade reachability (volume-key capture
  flapped otherwise → phone volume leaked).

### Shade media card (`TvMediaService.kt`)
- Toggle: remote header ⋮ menu → "Shade media controls" (`media_shade_enabled`
  in SharedPreferences). Android 13+ `POST_NOTIFICATIONS` is requested on enable;
  if denied, the toggle stays off and a SnackBar links to app settings.
- Lock screen: rows use channel `tv_media_v2` (DEFAULT importance, no sound) +
  `VISIBILITY_PUBLIC`; the lamp row also carries a standard action button
  (`Turn on`/`Turn off`) because One UI renders action buttons on the lock
  screen but not custom-view buttons. Samsung needs Settings → Lock screen →
  Notifications → "Show silent notifications" ON (`lock_screen_show_silent_
  notifications` = 1).
- On Samsung One UI (Galaxy A53) the card sits at the top of the notification
  shade under **"Live notifications"** (Previous / Play-Pause / Next + seek bar).
  SystemUI reads the **live `MediaSessionCompat`**, not just `MediaStyle` — the
  service must actually be running (`adb shell dumpsys media_session` /
  `dumpsys activity services com.example.appletv_remote` to verify).
- Sync: Flutter pushes metadata/artwork on change (`ACTION_UPDATE`, deduped),
  and the service ALSO polls Python every 4 s (`HandlerThread`) with cold-start
  reconnect (`ensure_connected`) + small-backwards-jump position smoothing so
  play/pause/time/artwork stay accurate when the UI is backgrounded. Null art
  URLs clear `artBitmap` immediately.
- Wi-Fi gate: the card only runs when the phone's Wi-Fi IPv4 is on the same
  /24 subnet as the Apple TV (`isOnHomeWifi`, no location permission needed).
- **LockStar lock-screen widget** (`LampWidgetProvider.kt`): real AppWidget with
  ON/OFF buttons. LockStar (Good Lock) supports third-party widgets on the
  lock screen (since the 2023-08 update; still present in One UI 7 — which
  REMOVED LockStar's notification styling, so widgets are the only app surface
  there). Taps = explicit broadcasts to the (non-exported) provider → HA
  `switch/<lampEntityId>` POST directly (no service/Python needed) → state
  persisted in `tv_media_state/lamp_on` → widget + service rows update. Add
  via Good Lock → LockStar → widget picker ("Bedside lamp"). Verified pattern:
  this lock screen hides ALL notification rows, so actionable notifications do
  NOT appear there; the widget does.
- **Network-monitor pitfall** (lamp widget): `registerNetworkCallback`
  fires its PendingIntent IMMEDIATELY on registration — so re-registering
  inside the NET_CHANGED handler makes an infinite register→fire loop
  (logcat flood, constant re-renders, battery drain). Register only on
  enable/onUpdate/BOOT_COMPLETED; on NET_CHANGED just `updateAll()`.
- Verifying widget taps via `adb shell am broadcast` is unreliable: a
  force-stopped app silently drops manifest broadcasts (wake the app with
  `monkey -p ... LAUNCHER` first), and the lock screen times out in ~5 s
  (wake + tap within one command chain, then check state via HA API).
- Buttons: compact 0–2 = Previous / Play-Pause / **Lamp** (One UI's lockscreen
  media widget renders only 3 buttons; the lamp toggle lives there so it is
  usable from the lock screen). Expanded 3–6 = Next / Volume − / Volume + /
  Sleep. Companion `RemoteViews` rows sit below the card: Volume −/+ / Sleep
  (`VOLUME_NOTIF_ID = 43`) and Bedside lamp on/off (`LAMP_NOTIF_ID = 44`,
  toggled via HA `switch/<lampEntityId>`; also carries a standard action so it
  shows a Turn on/off button in the shade and on lock screens that DO render
  notification rows).
- Swipe dismiss: `ACTION_DISMISSED` always persists `dismissed = true` in
  `tv_media_state` prefs and stops the service (background `ACTION_UPDATE`
  restarts are blocked in both Kotlin and `MainActivity`). Reopening the app
  clears it via `ACTION_START` while `media_shade_enabled` is true.

### UI architecture notes
- Tabs (TV | Living | Bedroom) in `HomeShell` (IndexedStack). Volume-key
  routing lives in HomeShell: TV→TV volume, Living→ESPHome brightness,
  Bedroom→Lexman brightness; capture is enabled only while the target is
  connected/online (`setVolumeKeyCapture` native call).
- Remote screen: navigation area (touchpad/D-Pad) is FIXED outside the scroll
  view — swiping it must never scroll the page.
- `RemoteCircleButton` = the one pressable (splash + scale + optional
  hold-repeat + optional long-press). Release icon tree-shaking forbids
  dynamic `IconData(...)` — use const icons only (recover by catalog lookup).
- Detected apps persist in SharedPreferences (`detected_tv_apps`,
  name+bundleId JSON); user-added apps merge and survive re-detection.

## Commands

```powershell
flutter analyze; flutter test           # Dart checks (4 widget tests)
# build+install: see THE build rule above
adb -s RZCTB1Q683H logcat -s python.stderr:* AndroidRuntime:E   # live logs
adb -s RZCTB1Q683H shell screencap -p /sdcard/s.png; adb -s RZCTB1Q683H pull /sdcard/s.png .
adb -s RZCTB1Q683H shell input tap <x> <y>    # drive the UI remotely
# PC-side pyatv probing (venv at %TEMP%\atvtest, creds at %TEMP%\pyatv_pc.conf):
#   scripts in %TEMP%: test_launch_only.py / test_atv_apps.py (raw _send_command logging)
```

## BLE lab (`ble_lab/`) — Lexman ZBEK-2 bulb (side quest, 2026-12-23)

> **Status: retired 2025-12-25** — the bulb moved to Zigbee (ZHA on the Pi;
> the SONOFF ZBDongle-E dongle lives on the HA host). Kept for reference.

Reverse-engineered the "RGB smart bulb" (Adeo Lexman ZBEK-2, FW 2.11.00,
`E0:72:91:64:59:41`) for later Home Assistant replication. Full protocol in
[`ble_lab/PROTOCOL.md`](ble_lab/PROTOCOL.md), ready client in
[`ble_lab/bulb.py`](ble_lab/bulb.py) (bleak, asyncio), capture tooling
`capture.py` (cmd.txt-driven) / `scan.py`. Verified live: power `0x1001`,
brightness `0x1101`, kelvin `0x1201` (value=1e6/mireds), **color `0x1307`**
(`0x1317` from the ENKI apk is ignored by this FW!), register `0x2001`,
queries `0x1002/0x1102/0x1202/0x131D`; notifies on `a102` =
`00 00 cmd len payload` (`0x1003`/`0x1103`/`0x1203`/`0x1303`/`0x1306`/`0x1309`/
`0x130E` mode). Bulb takes ONE connection; fades are slow (kelvin ~60s,
quantized plateaus); writes ack ONLY on change; bare commands have NO length
byte; firmware command buffer ≈6-7/connection then silently drops writes
(bulb.py self-limits to 4 + reconnects — NEVER burst at connect); after
disconnect the bulb keeps a ghost link for minutes — quick reconnects are
"secondary" (queries OK, writes ignored, no notifies) and ENKI
auto-reconnect causes exactly that (phone must be away / power-cycle bulb). HA integration:
[`ble_lab/ha_integration/`](ha_integration/README.md) (drop-in
custom_components `lexman_bulb` light platform, bleak-based, budget +
pacing rules baked in). Method: jadx on ENKI (`com.leroymerlin.enki`) apk →
class family {ja5, il2, el2, ml2, zqb, bvb, e75} → replay via bleak.
Phone HCI snoop (`bluetooth_btsnoop_default_mode=full`) writes to
`/data/misc` (root-only) and Samsung bugreports DON'T include it — apk
decompilation beat snooping.

## Rules for changes
- Verify before done: analyze clean + tests + nuclear build + APK string check
  + install + on-device confirmation (screenshot/logcat).
- Keep pip pins & Gradle layout untouched unless deliberately replacing them.
- Never commit/push without an explicit ask. Commits: no AI co-author trailer.
