# 移动端写入失败（假成功）事故全记录与交接

> 2026-09-05 ~ 09-06 排查，**事故已于 0.2.33 闭环**。本文为**接手者权威文档**：现象、证据、
> 已确认根因、已做修复、版本流水、验证清单、工具用法、踩坑清单。
> 「为什么同一套前端源码 Web 正常、App 需绕行」的分析见
> **docs/analysis-mobile-webview-vs-browser-2026-09-06.md**。
> 阅读顺序：先看「0. 最新状态」，再看 §1-§4，最后 §5-§7。

---

## 0. 最新状态（2026-09-06 v0.2.33，事故已闭环）

**写入通道已根治**：不再依赖 supabase-js 的写请求。所有云端写（INSERT/UPDATE/DELETE，含离线补推）
统一走 `minimalRest()`（仅 apikey + Authorization + Content-Type，**不含任何 Prefer/accept-profile
扩展头**），存在性/生效性校验改用 GET 回读（GET 通道在壳内证明稳定）：

- `crud.ts`：`cloudWriteRow`（GET 判存在 → PATCH 或 POST；写入后 updated_at 回读校验，RLS 静默过滤如实报错）、
  `cloudDeleteRow`（DELETE 后 GET 校验行已消失）、`webAdd/webUpdate/webDelete/webDeleteWhere/pushPendingOp` 全部接入。
- 取号（`next_id`）0.2.28/0.2.29 已走最小头直连并修正 `/rest/v1` 路径。
- 诊断 `err=[object Object]` 序列化 bug 修复（`errText`）。

**UI 真实性**：离线/失败入队时 crud 返回 `_queued: true` 标记 + 一条统一 toast；
各创建/编辑表单成功提示加了 `_queued` 门槛，入队时不再谎报「已创建/已保存」。

**UI 收尾（0.2.31→0.2.33，含此前反复报告的全屏「无法关闭弹窗」真因）**：
- 真身是**待同步横幅**被通用规则误命中：App.vue `.app-shell > :not(.m-tabbar) { min-height:100dvh }`
  命中了同为 `.app-shell` 直接子节点的 `.pending-banner`（fixed 定位）→ 被撑成**固定定位整屏巨卡、顶部顶出视口、盖住全站**。
  已从选择器排除并加 `min-height:0` 防御；
- tdesign(桌面版) Dialog 窄屏适配：顶对齐 + safe-area 边距 + 内容超高内部滚动，关闭按钮始终在视口内；
- 顶部 toast 补 safe-area 偏移（不被状态栏/刘海遮挡）；
- 离线入队 toast 合并：主表+级联关联同刻多次入队只弹一条；表单不再补刀重复提示。

**版本**：mobile-web 0.2.33（OTA + Web PWA 均已发布，min-shell 0.2.5）。
写入事故相关提交已压缩为 3 个主题提交并入 main（见 §5），引用 hash 请以 `git log` 为准。

**用户验收（09-06）**：离线新建提示收敛为一条统一提示 + 底部小横幅，全屏巨卡消失，App 可正常使用。

---

## 1. 现象（用户视角）

- **App（Tauri Android 壳 + mobile-web 前端）**：新建/编辑/删除提示**成功**，但云端数据不变；
  下一次同步把本地改回云端旧值；本地行数越用越少（56 条 vs 云端 65 条）。
- **同源的 Web PWA（浏览器）**：一切正常。
- 用户删除过的螺丝（如 `LS0067 "99 × 99"`）云端一直还在，且其 6 条附件元数据也在。
- 用户新建的测试行（101 / tz / fuck / 99*88 等）云端始终没有。
- 09-06 出现新形态：App 里新建 `LS0075` 成功拿到号（本地+日志都有），**但 INSERT 上云仍失败**（见 §4.2）。

## 2. 环境/架构速览

| 项 | 值 |
|---|---|
| 移动 Web 端 | `mobile-web/`，Vue3 + TDesign，PWA @ cy.thefish.icu（CF Worker `cymy-lsgl`） |
| 移动 App | `mobile-web/src-tauri/`（Tauri 2 Android 壳），**前端与 Web 同一份代码**（`--mode tauri`），前端更新走 OTA 热更（`scripts/publish-hot-update.ps1`，免重装 APK） |
| API 链路 | 前端 `VITE_SUPABASE_URL = https://cy.thefish.icu/api/supabase`（CF Worker 反代 Supabase，国内直连 supabase.co 不稳定）。`.env.web` 与 `.env.tauri` 都指向它 |
| 云端 | Supabase 项目 `xdujtbamwdvayishwzqi`；业务表 RLS = `authenticated` + `is_internal_user()`（邮箱后缀白名单，域名私有不开放注册） |
| 特殊表 | `operation_log` / `app_diagnostics` 有 **anon INSERT** 策略（匿名可写）——排障时注意：这两张表「能写」**不代表**请求带了登录态 |
| 账号 | 手机用 `admin@mold.local`（密码 Mold@Admin#2026）；`chaoyi@mold.local`（Chaoyi@View#2026）；`desktop-sync@thefish.icu`（.dev 里有） |

**诊断数据入口**（排障第一步永远是查它）：

```sql
select id, created_at at time zone 'utc' as utc, version, category, left(message, 300) as msg
from public.app_diagnostics order by id desc limit 10;
```

前端写入失败/离线入队/取号失败都会自动写入该表（含**登录邮箱 + token 过期时间 + 网络自检结果**）。

## 3. 已证事实清单（全部有一手证据，可复现）

服务端侧（curl/node 直接模拟 App 的全部请求形态，均通过）：

1. CF 代理对 App 的 Origin（`http://tauri.localhost`）**预检 204、ACAO 正确回显、ACAH 白名单齐全**。
2. `admin@mold.local` 登录正常；读计数 **65**（= 云端真实总数）；POST 插入 201；DELETE `*/1`。
3. `chaoyi@mold.local` 同样全通。RLS 对手机账号**没有**过滤任何行。
4. `rpc/next_id` 的预检与实际 POST（curl，带 App Origin）返回 200 并正常出号（如 `LS0074`）。

壳内侧（`app_diagnostics` 证据）：

5. 手机上 supabase-js 发起的 **POST（rpc/insert）稳定 `TypeError: Failed to fetch`**；重试 3 次、
   最小头重试均失败；同一秒内：
   - 对**同路径新 URL** 的探针 POST → **404 正常返回**（`GET=200 POST=404`）——POST 管道本身是通的；
   - 对 **GET** → 200 正常。
6. 会话完全正常：`email=admin@mold.local tokenExp=... expired=false`（不是匿名/过期问题）。
7. 卸载重装（全新 WebView 存储）后依旧——**不是**陈旧 CORS 预检缓存。
8. 09-06 最新形态：取号已修好（最小头直连 POST 成功拿到 `LS0075`），但随后的
   **INSERT（supabase-js 形态）仍 `Failed to fetch` 入队**。

**结论：壳内 WebView 对 supabase-js 形态的写请求（POST，带 prefer/accept/扩展头）稳定失败；
GET 与「最小头 POST」正常。服务端（Worker/Supabase/RLS）已完全排除。**

## 4. 根因链与逐层修复

- 4.1 假成功（0 行静默、IndexedDB 静默失败、取号静默失败、全量同步抹 OL-、对账删 pending）→ 0.2.19~0.2.24 修复。
- 4.2 壳内 supabase-js 写请求（扩展头组合）失败 → **0.2.30 根治：写一律最小头直连 + GET 校验**。
- UI 全屏横幅事故（0.2.26）→ 0.2.27 撤销为底部小横幅/更多页一行。
- 0.2.28 toast 可关闭 4s；0.2.29 取号兜底 URL 补 /rest/v1；0.2.30 写通道根治 + 提示真实化。

（原文逐条明细保留在 §3/§5 历史与 §6-8 经验中，此处压缩不再赘述。）

## 5. 版本流水（以版本号为准）

> 2026-09-06 历史整理：同一写入事故链的 17 个提交已压缩为 **3 个主题提交**（按时间序）：
> ①写入假成功与一致性修复（0.2.19→0.2.24）②壳内 WebView 写通道根治 + 失败可见性收敛（0.2.26→0.2.30）
> ③提示可见性收尾：横幅/弹窗/Toast 去重 + 本文档终稿（0.2.31→0.2.33）。
> 表格不引用具体 hash（已随重写失效）；需要定位代码改动请 `git log --oneline`。

| 版本 | 内容 |
|---|---|
| 0.2.33 | 离线入队提示去重（主表+级联同刻多次入队只弹一条）；表单成功提示加 `_queued` 门槛 |
| 0.2.32 | 待同步横幅被 `min-height:100dvh` 规则误命中 → 整屏巨卡；已排除 + `min-height:0` 防御 |
| 0.2.31 | tdesign Dialog 窄屏适配（顶对齐/超高内部滚动/关闭钮在视口内）；toast safe-area 偏移 |
| 0.2.30 | **写通道根治**：crud 全量改 `minimalRest` + GET 回读校验（cloudWriteRow/cloudDeleteRow）；离线入队返回 `_queued`；errText 修 `[object Object]`；离线删除补 toast |
| 0.2.29 | 取号兜底 URL 补 `/rest/v1`（拿到 LS0075）；失败提示改回顶部小 toast |
| 0.2.28 | 警告 toast 可关闭/4s/去重；取号终极兜底最小头直连 |
| 0.2.27 | 撤销全局常驻横幅（0.2.26 布局事故），收敛到更多页一行 |
| 0.2.26 | 待同步队列常驻横幅（后被撤销） |
| 0.2.23 | 网络自检探针（GET/POST 通道） |
| 0.2.22 | 取号重试×3+上报；全量同步合并保护 pending；对账保护集 |
| 0.2.21 | 补 0.2.20 漏发的静默写入诊断 |
| 0.2.20 | IndexedDB 写失败抛错+上报；云端成功与本地写透解耦 |
| 0.2.19 | 删除/更新带 count 校验（修 RLS 静默过滤假成功）；附件级联时序与同步顺序保护（0.2.16~0.2.18 期） |

关键文件（均在 `mobile-web/src/`，**`src/api/web/` 下是 PC 端同步副本——注意：PC Web 走 supabase-js
写通道（浏览器正常），与 mobile-web 的 minimalRest 实现已分叉；改动时注意两侧语义差异**）：

- `api/crud.ts` — 写通道（minimalRest）/对账保护/取号/警告 toast/诊断上报
- `api/supabaseClient.ts` — 客户端、minimalRest、errText、网络自检、sessionSnapshot
- `api/sync.ts` — 先补推后拉取、pending 行保护、全量合并、对账
- `api/cache.ts` — IndexedDB 持库
- `views/ScrewSpecForm.vue` / `PunchForm.vue` / `DieForm.vue` — 创建成功提示（_queued 判断）
- `App.vue` / `views/More.vue` — 待同步横幅/数据页行

## 6. 给接手者：回归清单（事故已闭环，防复发）

1. **写通道回归**：在 App（当前版本）新建/编辑/删除各一条 → 查诊断 SQL：
   - 无 `network-failed queued` 新条目，且其他端同步后能看到/消失该行 → 通过；
   - 若再失败：看新诊断的 err（已是真实文本而非 `[object Object]`）→ 依据错误继续。
2. **提示真实性回归**：断网新建一条 → 只应出现一条「已保存到本机，尚未上云（离线），联网后自动补推」+ 底部小横幅；
   不应出现「已创建/已保存」类成功提示；联网同步后横幅清零。
3. **UI 布局回归**：保持离线 + 待同步 >0 时，确认是**底部小横幅**而非全屏卡片；窄屏下打开内容较长的
   Dialog/更新弹窗，标题与关闭按钮应在视口内可点。
4. **历史遗留**：若旧队列残留 OL-/正式 ID 测试行，会在下一次联网同步自动补推；测试行可直接删。

## 7. 踩坑清单（接手者必读）

1. **双端同步副本**：`mobile-web/src/api/*.ts` ↔ `src/api/web/*.ts` 是手动同步副本，**0.2.30 起写通道已分叉**：
   mobile-web 用 minimalRest，src/api/web（PC Web）仍走 supabase-js。PC Web 写通道稳定，勿贸然回灌；
   其余读/缓存/outbox 逻辑仍应保持一致。
2. **CRLF**：仓库工作区 CRLF；补丁脚本先 `replace(/\r\n/g,'\n')` 或用编辑工具。
3. **版本三处同步**：`mobile-web/package.json`、`mobile-web/src-tauri/tauri.conf.json`、OTA manifest。
   Web 部署 = `deploy-mobile-web.ps1`；App 前端 = `publish-hot-update.ps1 -Version x.y.z`（OTA 需 App 完全退出重开两次生效）。
4. **诊断上报本身也可能失败**——「没有新记录」≠「没有失败」，结合业务表交叉判断。
5. **写操作 POST 扩展头是壳内雷区**：新增任何 supabase-js 写调用前，确认走 `minimalRest` 或先壳内验证。
6. **`operation_log` / `app_diagnostics` 有 anon INSERT**——能写入不代表带了登录态。
7. **PostgREST 语义**：RLS 过滤的 PATCH/DELETE = 200 + 0 行**无错误**；INSERT 被拒 = 42501。
   无 Prefer 时拿不到受影响行数 → 用 GET 回读校验（updated_at 比对 / 行是否消失）。
8. **err 序列化**：用 `errText`/JSON.stringify，勿 String(对象)。
9. **测试账号**：admin@mold.local / Mold@Admin#2026（手机实际账号）；chaoyi@mold.local / Chaoyi@View#2026。
