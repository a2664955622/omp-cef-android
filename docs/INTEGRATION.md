# Integration Guide

How to graft this layer onto an existing open.mp / SA-MP Android client that
already ships `libSAMPMOBILE.so` (or an equivalent native game library) plus a
Java activity hosting the render surface.

The reference host is [XiaoNiaoa/samp-mobile](https://github.com/XiaoNiaoa/samp-mobile).
All file paths below are relative to that project's root.

---

## 1. Where the files go

| This repo | Host destination |
|---|---|
| `native/Cef/` | `app/src/main/cpp/SAMPMOBILE/Cef/` |
| `android/ui/cef/` | `app/src/main/java/com/sampmobile/game/ui/cef/` |
| `tests/cef/` | `tests/cef/` (optional, verification only) |

Keep the directory name `Cef`. `CefBrowser.cpp` and `CefSession.cpp` include
host headers with relative paths (`../Client.h`, `../Net/NetGame.h`,
`RenderWare/rw.h`), so they only compile from that exact location. The other
six translation units are engine-independent — see §6.

One-shot copy:

```bash
./scripts/install-into-samp-mobile.sh /path/to/samp-mobile
```

The script refuses to overwrite an existing `Cef/` directory unless you pass
`--force`.

---

## 2. CMake

Add to `app/src/main/cpp/SAMPMOBILE/CMakeLists.txt`, before `add_library(...)`:

```cmake
# omp-cef protocol client (Android port): transport, crypto, session glue and
# vendored third-party C sources (tweetnacl, kcp, tiny-AES-c, BLAKE2 ref).
# CONFIGURE_DEPENDS: new Cef/*.cpp files must be picked up without a clean build.
file(GLOB CEF_SOURCES CONFIGURE_DEPENDS
        Cef/*.cpp
        Cef/thirdparty/*.c
)
```

then add `${CEF_SOURCES}` to the `add_library(... SHARED ...)` source list.

Nothing else changes: the layer uses only `z`, `log` and the C++ standard
library, all of which the host library already links. There is **no CEF /
Chromium binary to download** — the page surface is the Android system WebView.

---

## 3. Native hook points (`Client.cpp`)

Six calls, all on the **game thread**. They must run before `pNetGame->Process()`
and outside any `if (pNetGame)` guard, so the offline debug path still works.

```cpp
#include "Cef/CefBrowser.h"
#include "Cef/CefSession.h"
```

**a. `JNI_OnLoad`** — resolve Java classes while the bootstrap class loader is
still available. Threads attached later via `AttachCurrentThread` use a
different loader and cannot `FindClass` these.

```cpp
g_vm = vm;
CefBrowser::OnJniLoad(env);
```

**b. Per-frame tick** — in the main game loop, after `Java::processPendingInputs()`
and before `pNetGame->Process()`:

```cpp
CefBrowser::Get().Install();           // attach the overlay to the DecorView (idempotent)
CefBrowser::Get().DrainGameThreadQueue();  // run JNI entry points queued by the UI thread
CefSession::Get().Tick();              // transport + protocol state machine
CefBrowser::Get().TickWorld2D();       // re-project world-anchored pages once per frame
CefBrowser::Get().TickWorldObject3D(); // pull one frame per object-attached page
```

Order matters: `DrainGameThreadQueue()` must precede anything that touches CEF
state this frame, and `Tick()` must precede the two `TickWorld*` calls.

---

## 4. Java hook points

| File | Call | Why |
|---|---|---|
| `game/SAMP.java` | `CefManager.install(activity)` after `ui.initializeUI()` | attach the WebView layer to the DecorView; replays commands queued before install |
| `game/SAMP.java` | `CefManager.shutdown()` in `onDestroy`, right before `killProcess()` | destroys every WebView; skipping it leaks a WebView per activity recreation and leaves CEF callbacks pointing at a dead activity |
| `game/ui/GameInputArbiter.java` | `CefManager.handleKeyEvent(event)` first | a focused browser consumes keys before the game does |
| `game/ui/GameInputArbiter.java` | `CefManager.isAnyBrowserFocused()` / `onBackPressed()` | Back must close the page, not leave the game |
| `game/ui/UI.java` | `CefManager.onGameChatStateChanged(visible)` | hides the on-screen keyboard when the page owns focus |
| `game/ui/UI.java` | `CefManager.shouldBlockChat()` | the game's own chat must not open while a page is focused |

`CefManager.shutdown()` must be called **before** `killProcess()`. If the
process is killed first, `quitAndWait()` waits the full 10 s timeout on a dead
main looper and the activity tears down with pending callbacks.

---

## 5. Manifest and network policy

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
```

```xml
<application android:networkSecurityConfig="@xml/network_security_config" ...>
```

`res/xml/network_security_config.xml`:

```xml
<network-security-config>
    <base-config cleartextTrafficPermitted="true" />
</network-security-config>
```

This looks too permissive, and it is deliberate. Pages come from two sources:

1. the local virtual host `http://cef/...`, served by `CefResourceProvider`;
2. arbitrary URLs sent by the server, which in the SA-MP ecosystem are almost
   always `http://<ip>:<port>`.

A whitelist limited to `cef` / `localhost` was tried on a device and every
server page failed with `net::ERR_CLEARTEXT_NOT_PERMITTED`. Domain rules also
cannot express IP ranges, so "allow only the LAN" is not expressible. The
boundary is enforced elsewhere: the layer only loads URLs the server pushes and
does not accept in-page navigation.

---

## 6. Splitting the layer

Translation units and their host dependencies:

| File | Host headers | Could be reused standalone |
|---|---|---|
| `CefProtocol.cpp` | — | yes |
| `CefCrypto.cpp` | — | yes |
| `CefJson.cpp` | — | yes |
| `CefPak.cpp` | — | yes (zlib) |
| `CefNetwork.cpp` | — | yes |
| `CefResources.cpp` | — | yes |
| `CefSession.cpp` | `../Client.h` (game dir, settings) | no |
| `CefBrowser.cpp` | `../Client.h`, `Game/*`, `Entity/*`, `RenderWare/*` | no |

The six "yes" rows build as a static library with no game code:

```bash
cmake -S cmake -B build-core -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24
cmake --build build-core -j
```

That is the recommended starting point when porting to a client whose engine
symbols differ from `samp-mobile`: reuse the protocol half unchanged, rewrite
only `CefBrowser` / `CefSession`.

---

## 7. Verification

```bash
cd /path/to/host
bash tests/cef/verify_all.sh            # full: logic + APK + install + device regression
bash tests/cef/run_kat.sh               # known-answer tests only (needs NDK clang)
python3 tests/cef/gen_vectors.py        # regenerate protocol vectors
```

`verify_all.sh` assumes the host project layout (it reads `../../gradlew` and
`app/build/...`), which is why the tests are copied into the host rather than
run from this repository.

---

## 8. Limits worth knowing before porting

- **`wKeys` is 16-bit** and only logical SA-MP keys reach the server. Letter and
  function keys work locally only.
- **World2D occlusion is not modelled** — pages draw on top of world geometry,
  matching the desktop client's 2D overlay pass.
- **WorldObject3D needs a texture path.** The Android port pulls a frame per
  attached page and uploads it into the RenderWare texture the object material
  points at; a client without that plumbing can implement `TickWorldObject3D`
  as a no-op and stay protocol-compatible.
- **Audio and HUD events are logged as unsupported**, not faked. Adding them
  means implementing the corresponding handler, not just forwarding the event.
- **Keep JNI callback names stable.** R8 will strip or rename Java methods that
  are only called from native code unless they are kept; the host app's
  `proguard-rules.pro` must keep `com.sampmobile.game.ui.cef.**`.
