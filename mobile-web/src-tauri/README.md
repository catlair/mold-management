# 移动端 Tauri 壳（Android / iOS）

将 `mobile-web`（Vue 3 + TDesign 移动 Web PWA）打包为原生 App 的 Tauri 2 壳工程。

## 架构

- **UI 复用**：直接加载 `mobile-web` 构建产物（`../dist`），数据层保持
  「Supabase 直连 + IndexedDB 离线优先」，与 Web PWA 版完全同源，无需 Rust 命令桥接。
- **PWA 差异**：Tauri 构建走 `npm run build:tauri`（`vite build --mode tauri`），
  跳过 Service Worker（产物打进二进制，自定义协议自带缓存）；Web PWA 构建不受影响。
- **前端热更（OTA）**：集成 `tauri-plugin-hot-update`。APK 壳只含基线前端，之后的纯前端
  改动走热更包，无需重新出 APK：

  ```powershell
  powershell -ExecutionPolicy Bypass -File scripts/publish-hot-update.ps1 -Version <下一序号>
  ```

  流程：build:tauri → hot-update-sign 打包 dist + minisign 签名 → 上传
  `mold-updates/tauri-hot-update/`（manifest.json / .minisig / bundle-*.tar.gz）。
  App 启动 8s 后静默下载，**下次冷启动生效**；manifest 版本须严格大于已发 bundle
  （独立于壳版本递增），`--min-shell` 门槛可要求旧壳先升级 APK。
  密钥：`hot-update.key`（Tauri signer 生成，base64 包装）→ `.key.minisign`（CLI 用
  标准格式），密码在 `hot-update.properties`；公钥已编译进壳（tauri.conf.json pubkeys）。
  坏包保护：启动时 `notifyAppReady` 确认健康，未确认的 bundle 会被拉黑回滚。
- **原生能力**：opener（拉起系统浏览器）；后续需要推送、扫码、文件导出等能力时，
  在 `src/lib.rs` 注册 `tauri-plugin-*` 并扩充 capabilities。

## 环境要求

- Rust（含 Android target）：

  ```powershell
  rustup target add aarch64-linux-android armv7-linux-androideabi i686-linux-android x86_64-linux-android
  ```

- JDK 17（`JAVA_HOME`）
- Android SDK + NDK（`ANDROID_HOME` 指向 SDK 根目录，NDK 位于 `<sdk>/ndk/<版本>`）

## 常用命令（均在 `mobile-web/` 下执行）

```powershell
npm run tauri:dev        # 桌面窗口预览移动 UI（412x900 视口）
npm run android:init     # 生成/刷新 Android 工程（gen/android）
npm run android:dev      # 真机/模拟器热更新调试
npm run android:build    # 构建 release APK（全架构）
```

指定单架构（更快）：`npx tauri android build --apk --target aarch64 --debug`

产物位置：`gen/android/app/build/outputs/apk/universal/<debug|release>/*.apk`

iOS 需在 macOS 上执行 `npx tauri ios init` / `npx tauri ios build`（本仓库未生成 iOS 工程）。

## 本机踩坑备忘

- `services.gradle.org` 不可直连：`gen/android/gradle/wrapper/gradle-wrapper.properties`
  已改为腾讯镜像（`mirrors.cloud.tencent.com/gradle/...`），与 `mold_mobile/android` 一致，
  可复用 `~/.gradle/wrapper/dists` 中已下载的 Gradle 8.14.3 缓存。
- 生成的 Android 工程使用 AGP 8.11.0，与 Flutter 工程相同，Maven 依赖命中本地 Gradle 缓存。
- release 构建未配置正式签名时产出 `-unsigned.apk`；正式发布需在
  `gen/android` 配置 `keystore.properties`（已在 .gitignore 中）。
