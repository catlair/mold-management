# 移动端写入失败（假成功）事故全记录与交接

> 2026-09-05 ~ 09-06 排查。本文为**接手者权威文档**：现象、证据、已确认根因、已做修复、
> 当前卡点、下一步实验清单、工具用法、踩坑清单。
> 阅读顺序：先看「当前状态」和「未解决的核心问题」，再看时间线补上下文。

---

## 0. 最新状态（2026-09-06 0.2.30）

**写入通道已根治**：不再依赖 supabase-js 的写请求。所有云端写（INSERT/UPDATE/DELETE，含离线补推）
统一走 `minimalRest()`（仅 apikey + Authorization + Content-Type，**不含任何 Prefer/accept-profile
扩展头**），存在性/生效性校验改用 GET 回读（GET 通道在壳内证明稳定）：

- `crud.ts`：`cloudWriteRow`（GET 判存在 → PATCH 或 POST；写入后 updated_at 回读校验，RLS 静默过滤如实报错）、
  `cloudDeleteRow`（DELETE 后 GET 校验行已消失）、`webAdd/webUpdate/webDelete/webDeleteWhere/pushPendingOp` 全部接入。
- 取号（`next_id`）0.2.29 已走最小头直连。
- 诊断 `err=[object Object]` 序列化 bug 修复（`errText`）。

**UI 真实性**：离线/失败入队时 crud 返回 `_queued: true` 标记 + 「云端暂不可达，已保存到本地待补推」toast；
螺丝规格/冲头/牙板创建表单据此显示「已保存到本机，联网后自动同步到云端」，不再谎报「已创建」。
App.vue 仅保留底部小横幅（点击去更多页同步），0.2.27 起已撤销全屏常驻横幅。

**版本**：mobile-web 0.2.30（OTA bundle 0.2.30，min-shell 0.2.5）。Web PWA 已同步部署。

**待用户验证**：
1. 让用户把 App 完全退出两次（OTA 生效），新建一条螺丝 → 其他端同步应能看到；
2. 「更多→数据」待同步行数应降到 0；
3. 若仍出现全屏无法取消弹窗，请记录出现该弹窗的具体页面/触发动作（0.2.27+ 代码里无此 UI）。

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

## 5. 版本流水（时间倒序）

| 版本 | 提交 | 内容 |
|---|---|---|
| 0.2.30 | `9094c08a` | **写通道根治**：crud 全量改 `minimalRest`（POST/PATCH/DELETE 无 Prefer/扩展头）+ GET 回读校验（cloudWriteRow/cloudDeleteRow）；离线入队返回 `_queued` 标记，创建表单不再谎报「已创建」；errText 修 `[object Object]` 序列化；离线删除补 toast |
| 0.2.29 | `329da826` | 取号兜底 URL 补 `/rest/v1`（拿到 LS0075）；失败提示改回顶部小 toast |
| 0.2.28 | `44bf601d` | 警告 toast 可关闭/4s/去重；取号终极兜底最小头直连 |
| 0.2.27 | `a22d8685` | 撤销全局常驻横幅（0.2.26 布局事故），收敛到更多页一行 |
| 0.2.26 | `c586524a` | 待同步队列常驻横幅（后被撤销） |
| 0.2.23 | `2114d325` | 网络自检探针（GET/POST 通道） |
| 0.2.22 | `e458d548` | 取号重试×3+上报；全量同步合并保护 pending；对账保护集 |
| 0.2.21 | `44be11f1` | 补 0.2.20 漏发的静默写入诊断 |
| 0.2.20 | `4fbb349f` | IndexedDB 写失败抛错+上报；云端成功与本地写透解耦 |
| 0.2.19 | `36264722` | 删除/更新带 count 校验（修 RLS 静默过滤假成功） |

关键文件（均在 `mobile-web/src/`，**`src/api/web/` 下是 PC 端同步副本——注意：PC Web 走 supabase-js
写通道（浏览器正常），与 mobile-web 的 minimalRest 实现已分叉；改动时注意两侧语义差异**）：

- `api/crud.ts` — 写通道（minimalRest）/对账保护/取号/警告 toast/诊断上报
- `api/supabaseClient.ts` — 客户端、minimalRest、errText、网络自检、sessionSnapshot
- `api/sync.ts` — 先补推后拉取、pending 行保护、全量合并、对账
- `api/cache.ts` — IndexedDB 持库
- `views/ScrewSpecForm.vue` / `PunchForm.vue` / `DieForm.vue` — 创建成功提示（_queued 判断）
- `App.vue` / `views/More.vue` — 待同步横幅/数据页行

## 6. 给接手者：验证与收尾清单

1. **让用户在 App（0.2.30）新建一条** → 查诊断 SQL：
   - 无 `network-failed queued` 新条目，且云端能查到该行 → 问题闭环，收工；
   - 若仍失败：看新诊断的 err（现在是真实文本而非 `[object Object]`）→ 依据错误继续。
2. **删除/编辑验证**：改一条 + 删一条测试行，其他端同步后应一致；「数据」页待同步行数应为 0。
3. **历史遗留**：手机队列中 0.2.29 遗留的 `LS0075` 等 OL-/正式 ID 行会在 0.2.30 下一次同步自动补推；
   测试行可直接删。
4. **UI 事故复核**：0.2.27+ 无全屏横幅；若用户仍报全屏无法取消弹窗，请先确认其运行的
   bundle 版本（更多→关于显示 vX），再记录触发页面。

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
