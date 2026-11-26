# omp-cef-android

[omp-cef](https://github.com/aurora-mp/omp-cef) 协议的 Android 客户端实现，从
[SA-MP Mobile](https://github.com/XiaoNiaoa/samp-mobile) 中提取出来，便于其他
open.mp / SA-MP Android 客户端复用。

服务端下发 HTML 页面，客户端把它渲染在游戏画面上：覆盖层浏览器、世界坐标锚定页面、
双向 JS 桥，以及一套能在恶劣网络下活下来的传输层。

> **不是 Chromium。** 这里没有任何 CEF 二进制，也不需要下载。Android 上的页面载体是
> 系统 `WebView`，本项目实现的是协议、加解密、资源缓存，以及把 `WebView` 调教成
> 桌面端浏览器层那样的一整套胶水代码。

---

## 功能

- **与 omp-cef 1.3.0.0 线格式兼容** —— 同样的报文类型、事件名和 `window.cef` 接口，
  原版 omp-cef 服务端插件不改一行就能对接。
- **自带传输层** —— 明文 UDP 握手（X25519 + BLAKE2b），之后走 KCP，每条消息用
  `secretbox` 加密。
- **资源管线** —— 签名清单、哈希校验的文件缓存、分片下载与续传、`.pak` 打包格式，
  以及直接由磁盘供出的 `http://cef/...` 虚拟主机。
- **Overlay2D 与 World2D** —— 世界锚定的页面每帧重新投影，用的就是桌面端那套算法。
- **输入仲裁** —— 页面获得焦点后，按键和返回键优先给它，同时屏蔽游戏内聊天。
- **8 个原生编译单元里有 6 个与引擎无关**，可以单独编成静态库（见下文）。

## 目录结构

```
native/Cef/                  C++ 层，落到 app/src/main/cpp/SAMPMOBILE/Cef/
├── CefProtocol.{h,cpp}      线格式、报文与事件枚举、序列化
├── CefCrypto.{h,cpp}        X25519、BLAKE2b、secretbox、AES
├── CefJson.{h,cpp}          JS 桥用的极简 JSON
├── CefPak.{h,cpp}           资源打包格式读取
├── CefNetwork.{h,cpp}       UDP + KCP 传输、握手状态机
├── CefResources.{h,cpp}     清单、缓存、分片下载
├── CefSession.{h,cpp}       游戏线程监管、端点推导              [依赖宿主]
├── CefBrowser.{h,cpp}       浏览器层、JS 桥、World2D/3D 每帧推进  [依赖宿主]
├── CefWorldMath.h           投影计算
└── thirdparty/              KCP、TweetNaCl、tiny-AES-c、BLAKE2、PicoSHA2

android/ui/cef/              Java 层，落到 .../game/ui/cef/
├── CefManager.java          浏览器注册表、生命周期、主线程封送
├── CefWebView.java          WebView 本体
├── CefResourceProvider.java 从缓存供出 http://cef/...
├── CefJs.java               JS 注入与求值
├── CefJsBridge.java         window.cef.emit → native
├── CefKeys.java             按键名映射
├── CefLogic.java            页面侧逻辑辅助
└── CefOverlayView.java      覆盖层容器

tests/cef/                  已知答案测试、假服务端、真机回归
cmake/CMakeLists.txt        与引擎无关那半边的独立构建
scripts/                    一键装进 samp-mobile 检出目录
docs/INTEGRATION.md         逐线程列出的精确挂载点
docs/ARCHITECTURE.md        数据流与线程模型
```

## 环境要求

| 组件 | 版本 | 说明 |
|---|---|---|
| **JDK** | 17 – 21（推荐 21） | Gradle 8.13 不支持 JDK 25+（`Unsupported class file major version 69`） |
| **Android SDK** | `compileSdk 35` / `targetSdk 35` / `minSdk 24` | 需要 Platform 35 与 Build-Tools 35 |
| **Android NDK** | **`25.1.8937393`** | 由宿主工程锁定 |
| **CMake** | 3.22.1 | 可在 SDK Manager 里装 |
| **Python 3** | 3.10+ | 宿主侧脚本使用 |

不需要 CEF SDK，不需要 Chromium 源码，除 `z` 和 `log` 外没有额外原生依赖。

---

## 完整构建

从干净机器到可安装 APK 的全过程。宿主工程是
[`XiaoNiaoa/samp-mobile`](https://github.com/XiaoNiaoa/samp-mobile)，本项目提供 CEF 这一半。

### 0. 准备工具链

```bash
# Android SDK platform 35 + build-tools 35、NDK 25.1.8937393、CMake 3.22.1
# （用 Android Studio 的 SDK Manager，或命令行 sdkmanager）
export ANDROID_SDK_ROOT="$HOME/Android/Sdk"
export ANDROID_NDK="$ANDROID_SDK_ROOT/ndk/25.1.8937393"
export JAVA_HOME="/path/to/jdk-21"
```

### 1. 克隆宿主客户端

```bash
git clone https://github.com/XiaoNiaoa/samp-mobile.git
cd samp-mobile
cp local.properties.example local.properties
```

然后在 `local.properties` 里填 `sdk.dir`：

```properties
# Windows
sdk.dir=C\:\\Users\\<You>\\AppData\\Local\\Android\\Sdk
# macOS / Linux
sdk.dir=/home/<you>/Android/Sdk
```

### 2. 提取 GTA:SA v2.10 运行库

客户端链接的 `libGTASA.so` 需要从你合法持有的 GTA: San Andreas v2.10 Android 副本中提取，
本仓库不分发任何专有文件。

```bash
# 手机上已装 v2.10，直接经 ADB 抽取
python3 tools/engine/prepare_gtasa.py --from-adb

# 或把 APK 放进 dist/ 再提取
python3 tools/engine/prepare_gtasa.py --apk dist/gtasa_2.10_arm64.apk

# 32 位 + 64 位分包
python3 tools/engine/prepare_gtasa.py --apk dist/gtasa_2.10_arm32.apk dist/gtasa_2.10_arm64.apk
```

**只跑一次**，不要每个 APK 跑一次。

### 3. 装入本 CEF 层

```bash
cd ..                                # 与 samp-mobile 检出目录同级
git clone https://github.com/a2664955622/omp-cef-android.git
cd samp-mobile
bash ../omp-cef-android/scripts/install-into-samp-mobile.sh . --force
```

脚本会把三棵目录树放到位，并在宿主 CMake 没有收集 `Cef/*.cpp` 时给出警告。
它**不会**改宿主源码 —— 六个原生挂载调用和 Java 侧接线加起来就几十行，
[`docs/INTEGRATION.md`](docs/INTEGRATION.md) 里逐条写明了（§2 CMake、§3 原生、§4 Java）。
编译前先把这些接上。

### 4. 编译 APK

```powershell
# Windows（PowerShell）—— 若默认 JDK 是 25+，先把 JAVA_HOME 指到 17–21
# $env:JAVA_HOME = "C:\Path\To\jdk-21"
.\gradlew.bat assembleDebug
```

```cmd
:: Windows（CMD）
set JAVA_HOME=C:\Path\To\jdk-21
gradlew.bat assembleDebug
```

```bash
# macOS / Linux
export JAVA_HOME=/path/to/jdk-21
./gradlew assembleDebug
```

产物：`app/build/outputs/apk/debug/samp.apk`。

常用开关：

```bash
# 只验 C++ 能否编译，不要求已提取 GTA 文件
./gradlew assembleDebug -PskipGtasaCheck=true

# release 包（先在 local.properties 里配好 SAMP_STORE_FILE /
# SAMP_STORE_PASSWORD / SAMP_KEY_ALIAS / SAMP_KEY_PASSWORD）
./gradlew assembleRelease
```

### 5. 装到设备

```bash
adb install -r app/build/outputs/apk/debug/samp.apk
adb shell am start -n com.sampmobile.launcher/.ui.MainActivity
```

### 6. 验收

```bash
# 宿主工程自检：APK 结构、JNI 导出、对齐、签名
python3 tests/check.py --require-apk

# CEF 层：已知答案测试 + 假服务端 + 真机回归
bash tests/cef/verify_all.sh
```

---

## 单独构建协议核心

与引擎无关的那半边可以脱离游戏代码编译 —— 移植时最有用，也是确认提取出来的源码
没缺文件的最快方式：

```bash
cmake -S cmake -B build-core -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24
cmake --build build-core -j
```

会从 `CefProtocol`、`CefCrypto`、`CefJson`、`CefPak`、`CefNetwork`、`CefResources`
和内置的 C 源码编出 `libcef_core.a`，共 11 个构建步骤。

## 协议

| 项 | 值 |
|---|---|
| omp-cef 版本 | `1.3.0.0`（`0x01030000`） |
| 传输 | UDP 握手 → KCP（`nodelay 1,10,2,1`，窗口 128/128，10 ms） |
| 密钥交换 | X25519 + BLAKE2b（`crypto_kx_client_session_keys`） |
| 载荷加密 | 每条 KCP 消息 `crypto_secretbox_easy` |
| 端点 | `<服务器地址>:<游戏端口 + 2>` |
| 字节序 | 小端，逐字段显式写出 |

完整的报文与事件表见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

## 已知限制

- 线上 `wKeys` 是 16 位，只有 SA-MP 逻辑键能到服务端；字母键和功能键只在本地生效。
- World2D 页面绘制在世界几何体之上，不做遮挡 —— 与桌面端的 2D overlay 通道一致。
- WorldObject3D 需要宿主渲染器提供纹理上传通路；没有的话把 `TickWorldObject3D`
  实现成空函数即可，协议层面依然兼容。
- 音频与 HUD 事件会被记为「不支持」而不是伪造成已实现。
- R8 必须保留 `com.sampmobile.game.ui.cef.**` —— 原生代码按名字调用这些方法。

## 许可证

GPL-3.0，见 [`LICENSE`](LICENSE)。来源与第三方声明见 [`NOTICE`](NOTICE)。

---

[English](README.md) · 简体中文
