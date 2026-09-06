# 同一套前端源码，为何 Web 正常、App 写入需绕行？——运行时差异分析

> 2026-09-06。事故事实与修复细节见 `incident-mobile-write-failed-fetch-2026-09-06.md`；
> 本文只回答一个反复被问的问题：**移动 Web（PWA）与移动 App 用的是同一份 `mobile-web/` 前端，
> 为什么 Web 一切正常、App 在壳内写入却稳定失败？**

## 1. 结论先行

- **不是前端代码的差异**：Web 与 App 的写逻辑、本地缓存、离线队列**完全同一份代码**（仅构建 mode 不同）。
- Web「正常」是因为它在**同源 + 浏览器网络栈**下**从未走进失败分支**；App 走的是**跨源 + 壳内 WebView
  网络栈**，稳定命中失败点。
- 既然代码没分叉，修复就只能**绕开触发点**——工程上已做：全部云端写改最小头直连 REST + GET 回读校验
  （0.2.30），取号同规则（0.2.28/0.2.29）。

## 2. 同一份源码的两个宿主

| 项 | 移动 Web PWA | 移动 App（Tauri Android） |
|---|---|---|
| 前端源码 | `mobile-web/` | `mobile-web/`（同源码，`vite --mode tauri`） |
| API 地址 | `https://cy.thefish.icu/api/supabase` | 相同（`.env.web` 与 `.env.tauri` 同值） |
| 页面加载 origin | `https://cy.thefish.icu` | `http://tauri.localhost`（App 内嵌 WebView） |
| API 是否跨源 | **同源**（同一 CF Worker） | **跨源** |
| 写请求形态 | supabase-js（浏览器） | 早期也是 supabase-js（壳内 WebView）→ 0.2.30 起最小头 |
| 观测结果 | 写入一直成功 | supabase-js 形态 POST 稳定 `Failed to fetch`；GET 与最小头写正常 |

## 3. 三条差异线（根因链）

### 3.1 同源 vs 跨源：决定了「要不要过 CORS 预检」这一整条链路

- **Web PWA** 页面与 API 同源（`cy.thefish.icu` 一个 Worker 同时出页面和反代 API）。
  同源请求**不发预检、不查 Access-Control-*、头想带多少带多少**，supabase-js 的
  `Prefer / accept-profile / x-supabase-api-version / apikey` 等扩展头一路直通。
  这是 Web「从来没事」最直接的原因之一。
- **App** 的页面 origin 是 `http://tauri.localhost`，访问 `https://cy.thefish.icu/api/supabase` 属于跨源；
  一旦请求带自定义头/`application/json` POST，就触发 CORS **预检**（OPTIONS）+ 主请求两层协商。
  虽然 CF Worker 的预检响应（204 / ACAO / ACAH）经 curl 验证全部正确，壳内主请求仍失败。

### 3.2 壳内 WebView 与浏览器的网络栈差异（写请求专属）

- 服务端侧（curl / node 逐项模拟 App 请求形态）**全部通过**——排除 Worker、Supabase、RLS、账号。
- 壳内侧实测：同一 URL、同一登录态下，
  - GET：稳定 200；
  - **最小头 POST（仅 apikey + Authorization + Content-Type）：稳定成功**（0.2.28 起取号靠它拿到 `LS0075`）；
  - supabase-js 形态 POST（带 Prefer/扩展头组合）：稳定 `TypeError: Failed to fetch`，重试与卸载重装无效。
- 这指向 Android WebView 对「跨源 + 复杂头 POST」的握手/内核实现问题（非安全 context、扩展头组合等），
  未追到内核层定论——因为**工程上不需要**：只要绕开该形态即可，且已用 GET 回读做真实性兜底。
- 同理，0.2.15 前壳内分页同步 `Failed to fetch` 也是同类（缺 `range-unit` 预检头）——**历史是重复的**，
  壳内 WebView 的「跨源请求」是本项目最深的雷区，详见 §5。

### 3.3 失败分支的可见性：Web 从未走到，App 走到又被吞

- 0.2.19 之前存在多层**静默失败**：RLS 静默过滤返回 200+0 行、IndexedDB 写失败不抛、取号失败不报、
  全量同步会把未推送的本地行抹掉。
- Web 在线 + 同源 + 网络通畅，写请求从不失败 → 静默分支从未被触发 → 看起来「完全正常」。
- App 离线/弱网/壳内写故障时进入失败分支 → 又被静默吞掉 → 表现为「提示成功但云端没变，
  下次同步把本地改回云端旧值、行数越用越少」。
- 结论：**「Web 正常」只是失败分支在 Web 上从未被点亮**；点亮它的都是 App 运行时才有的条件。

## 4. 另一类「Web 看起来没事」：UI 布局 bug 其实与平台无关

0.2.31~0.2.33 修的「全屏无法关闭的弹窗」，以及离线提示堆叠，**不是** WebView 专属：

- 待同步横幅被 `.app-shell > :not(.m-tabbar) { min-height:100dvh }` 误命中撑成整屏 fixed 巨卡——
  纯 CSS，浏览器同样触发，条件是「有 pending 待同步记录」；
- tdesign Dialog 顶部溢出视口——纯 CSS，条件是「窄视口 + 内容较高」。

之所以「Web 正常」，只是因为日常验证时：PC 浏览器宽视口、无待同步记录（在线同步即清）、
也未刻意构造这些触发条件。**移动 Web PWA 若离线有 pending，同样会中招**——这类 bug 与载体无关，
回归时应在窄屏 + 离线状态下验证。

## 5. 治理与工程建议（防复发）

1. **壳内新增任何写调用前**，先确认走 `minimalRest`（无 Prefer/扩展头），或先在壳内实测——
   「在浏览器里能跑通」不能作为壳内依据（3.1/3.2 就是反例）。
2. **GET 回读校验是真实性底线**：PostgREST 无 Prefer 时拿不到受影响行数，RLS 静默过滤 = 200+0 行无错误；
   一律写后回读（updated_at 比对 / 行消失）。
3. **写通道两侧已分叉**：`mobile-web/src/api/*`（minimalRest）与 `src/api/web/*`（PC Web，supabase-js 浏览器可正常）
   是手动同步副本；改动两侧语义需一致，勿把壳内 workaround 贸然回灌 PC Web，反之亦然。
4. **UI 回归清单**：窄屏 + 离线 + pending>0 + 大内容 Dialog 四条件至少测一次（见 incident §6）。
5. **失败可见性**：一切入队路径必须有「可关闭 + 常驻入口（横幅/数据页一行）+ 诊断上报」三者之一，
   不许静默；`operation_log` / `app_diagnostics` 是 anon 可写，能写入不代表带登录态。

## 6. 相关文档

- 事故全记录（现象/证据/修复/清单）：`incident-mobile-write-failed-fetch-2026-09-06.md`
- 移动端技术栈与发布（架构/链路/代理头清单）：`mobile-stack-2026-09-03.md`
- 历史同类事故（壳内分页 `range-unit` 缺头）：`CHANGELOG.md` v0.2.15 段
