# Architecture

```                                              
  server (omp-cef plugin)                          
        │  UDP                                               
        ▼                                                    
  ┌─────────────────┐   packets    ┌──────────────┐          
  │   CefNetwork    │─────────────▶│  CefSession  │          
  │ (network thread)│◀─────────────│ (game thread)│          
  └─────────────────┘   outbound   └──────┬───────┘          
        │ KCP + secretbox                 │ events           
        │                                 ▼                  
        │                          ┌──────────────┐          
        │                          │  CefBrowser  │          
        │                          │ (game thread)│          
        │                          └──────┬───────┘          
        │                                 │ JNI              
        │                                 ▼                  
        │                          ┌──────────────┐   main   
        │                          │  CefManager  │────────┐ 
        │                          │  (Java)      │        │ 
        │                          └──────────────┘        ▼ 
        │                                              ┌─────────┐
        └──────────────────────────────────────────────│ WebView │
                     window.cef.emit → CefJsBridge    └─────────┘
```

## Threads

| Component | Thread | Rule |
|---|---|---|
| `CefNetwork` | its own `std::thread` | owns the socket and the KCP control block; callbacks fire here |
| `CefSession` | game thread (`Tick()` from the main loop) | watches the NetGame, derives the endpoint, moves packets across threads |
| `CefBrowser` | game thread | protocol → browser events; also projects World2D each frame |
| `CefBrowser::OnJsEmit` | Android main thread | called from `CefJsBridge`; forwards JS calls to the server |
| `CefManager` | Android main thread | owns every `WebView`; native calls are marshalled here |
| `CefWebView` | main thread | all `WebView` calls, no exceptions |

Nothing crosses a thread boundary implicitly. `CefNetwork` callbacks append to
a queue guarded by a mutex; `CefSession::Tick()` drains it on the game thread.
Going the other way, native → Java always posts to the main looper.

## Connection sequence

Derived from `CefNetwork.h`; the endpoint is `<server host>:<game port + 2>`.

1. Plaintext UDP `RequestJoin(playerid, version)` — retried 5× every 2 s.
2. Plaintext UDP handshake: `HandshakeChallenge` → `HandshakeFinalize`.
3. Session keys derived with the `crypto_kx_client_session_keys` equivalent
   (X25519 + BLAKE2b).
4. Plaintext UDP `JoinResponse(kcp conv id, manifest)`.
5. Everything after that rides KCP (`nodelay 1,10,2,1`, window 128/128, 10 ms
   update). Each KCP payload is one serialized packet encrypted with
   `crypto_secretbox_easy`.

Wire format is little-endian on every field, written explicitly rather than by
reinterpreting host memory, so behaviour cannot drift between x86 and ARM.

## Packet types

`PacketType` in `CefProtocol.h`, mirroring `omp-cef/src/shared/packet.hpp`:

| Type | Direction | Purpose |
|---|---|---|
| `HandshakeChallenge`, `HandshakeFinalize` | both | key agreement |
| `JoinResponse` | server → client | KCP conversation id + resource manifest |
| `ServerConfig` | server → client | feature flags / limits |
| `RequestFiles` | client → server | ask for missing page files |
| `FileData` | server → client | file chunk |
| `DownloadComplete` | both | file transfer finished |
| `PressKey` | server → client | synthesise a key press in the game |
| `EmitEvent` | server → client | `window.__cefDispatch(name, args)` in the page |
| `EmitBrowserEvent` | server → client | lifecycle event for a browser instance |
| `ClientEmitEvent` | client → server | `window.cef.emit(name, ...)` from the page |

## Browser event mapping

`CefBrowser.h` documents the one-to-one mapping to the Java layer:

```
CreateBrowser          → CefManager.createBrowser
SetBrowserVisible      → CefManager.setBrowserVisible
DestroyBrowser         → CefManager.destroyBrowser
LoadUrl                → CefManager.loadUrl
ReloadBrowser          → CefManager.reloadBrowser
FocusBrowser           → CefManager.focusBrowser
SetBrowserLayer        → CefManager.setBrowserLayer
CreateWorld2DBrowser   → CefManager.createWorld2DBrowser
SetWorld2DBrowserPos   → world2d_ entry, re-projected every tick
```

Argument typing follows the desktop client: `bool` / `int` / `double` / `string`
survive; anything else becomes `null` and is dropped by the browser process
(`VTYPE_NULL` is skipped), so non-scalar JS values never reach the server.

World2D pages are small windowless browsers (clamped 1–1024 px) whose world
position is projected with `CSprite::CalcScreenCoors` every render frame, then
drawn at `(screenX - width*pivotX, screenY - height*pivotY)`. On Android that
projection positions the WebView rect. Occlusion by world geometry is **not**
modelled, matching the desktop 2D overlay pass.

## Resources

Pages are served from two places:

- **Virtual host** `http://cef/...` — `CefResourceProvider` answers requests from
  the on-disk cache under the game directory.
- **Server URLs** — loaded directly by the WebView.

`CefResources` maintains that cache: it verifies the signed manifest, requests
missing or stale files (`RequestFiles`), assembles chunks (`FileData`), checks
hashes, and writes atomically. `CefPak` reads the packed archive format when the
server ships one instead of loose files.

## Why the split

The protocol half (`CefProtocol`, `CefCrypto`, `CefJson`, `CefPak`,
`CefNetwork`, `CefResources`) knows nothing about the game. That is what makes
it portable to another client: only `CefBrowser` (needs the camera, ped, object
and RenderWare symbols) and `CefSession` (needs the NetGame and the game
directory) are tied to the host.
