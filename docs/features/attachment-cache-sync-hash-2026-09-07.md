# 附件缓存对齐与哈希校验统一设计（全端）

> 状态：**待评审**（评审通过后再动手）。日期 2026-09-07。
> 范围：附件图片/PDF 及其缩略图（`attachments_meta` + Storage `mold-attachments`）。
> 目标端：桌面 Tauri（Rust）、桌面 Web、移动 Web PWA、移动 App（共享同一 `shared/` 前端）。
> 关联事故：`docs/incident-mobile-write-failed-fetch-2026-09-06.md`；现状事实出处见各节行号。

---

## 0. TL;DR

统一「**云端为唯一真源**」的附件镜像语义，四个动作在**每一端**成立：

1. **本地有且对 → 直接用**：缓存命中 + 内容哈希（sha256）一致，或（老数据无 hash 时）时间戳（updated_at）一致 → 不发网络请求；
2. **本地不对 → 替换**：sha256 不一致、或 updated_at 指示云端已变化 → 重新拉取替换；
3. **多的删除**：本地缓存对象不属于当前云端 meta 全集（含缩略图）→ 清理；
4. **打开 App/端后台尝试缓存**：启动后静默执行 reconcile（分批限流，不抢首屏），打开详情时对单个附件即时对齐。
5. **端差异化硬约束**（本条是全局优先级）：桌面 Tauri 目标「**完全无网也能流畅使用**」，附件层面向"离线镜像"；
   移动 App / Web 目标「**缓存避免加载过慢**」，面向"在线预热 + 命中零网络 + 断网对已缓存内容可用"。
   一致性判定（§3.3）全端相同，差异只在**物化范围/节流/断网表现**（见下节与 §3.4）。

增量拉 meta 用 **updated_at（时间）**做水位；二进制一致性用 **sha256（内容）**做最终裁决——两者各司其职，不互相替代。

---

## 端差异化（硬约束，先于算法细节）

| 端 | 首要目标 | 物化策略 | 断网（完全无网）表现 |
|---|---|---|---|
| **桌面 Tauri** | **离线优先**：断网也能流畅浏览全部已同步数据与附件 | 同步/启动后**后台补齐**：云端新增/可疑附件二进制尽量全部落到本地磁盘（默认开，可关/限速）；历史已缓存照旧 | 已本地化附件（含缩略图）**全部可打开**；云端有但从未下载过的附件显示「需联网」占位，绝不卡死/假死；编辑/删除等走已有离线队列（data 层本就是离线优先） |
| **移动 App**（Tauri WebView + shared 前端） | **缓存避免加载过慢**：打开快、重复浏览零网络 | 进入详情页后立即预取：缩略图→当前查看附件→该规格其余附件后台续传；启动后台只补「最近查看规格」缺失项；无需全量镜像（省流量/配额） | 已缓存缩略图/图片/PDF 离线可用；未缓存附件明确占位「需联网」，不阻塞列表 |
| **移动 Web / 桌面 Web**（PWA） | 同 App，且受 Cache Storage 配额约束 | 同 App 规则 + LRU 优先清理大文件/缩略图 | 同 App |

> 统一前提不变：**云端 meta 是唯一真源**；「命中判定」与「错换/多删」算法全端一致，只是"要不要补齐、补到什么程度"由上表决定。

---

## 1. 现状地图（各端附件缓存实况）

| 维度 | 桌面 Tauri（`src-tauri/src/attachments.rs`） | 移动 Web/App、桌面 Web（`shared/src/api/attachments.ts`） |
|---|---|---|
| 本地载体 | 磁盘 `attachments/` + `index.json` | Cache Storage `mold-att-v1`（键=`/att/<对象键>`） |
| 云端清单 | 全量拉 `attachments_meta` → `merge_cloud_meta` 并入本地 | 不落库，每次打开详情云端查询（`webListAttachments`） |
| 命中判断 | 本地文件**物理存在**即用（无 hash/时间校验，attachments.rs:541-558） | 缓存**存在**即用（attachments.ts:126-135,334-340），immutable 永不过期 |
| 更新合并 | `updated_at` 新者胜（attachments.rs:483-493）= 已有"时间比较" | 无本地合并，无时间比较 |
| 删传播 | `cloud_seen_ids` 差集 + `att-` 前缀兜底（attachments.rs:456-471） | 单删/级联删时 evict（attachments.ts:372-397） |
| 多删清理 | 删条目时删文件；**无目录级孤儿扫描** | **无**（缓存只增，靠用户"强制刷新"整体清空） |
| 二进制校验 | **无 sha256**（结构体无字段，attachments.rs:17-31） | 上传算 sha256（内容寻址），**读取不校验** |
| 上传写 hash | push 不含 sha256/thumb/derived（supabase.rs:1619-1633） | 写 sha256/thumb/derived（attachments.ts:210-233） |
| 后台预取 | 无（纯懒下载） | 无 |

## 2. 已识别的问题与坑（设计必须覆盖）

1. **对象键双轨**（2026-09-06 起内容寻址）：
   - 新：`sha256/<hex>`——键即内容指纹，**键相同则内容必相同**，可自校验、天然去重、缓存永不失效（attachments.ts:6-12,191-208）。
   - 旧：`{screwSpecId}/{attachmentId}`——无内容指纹；**该对象若被覆盖（desktop 旧上传用 upsert 同名路径），缓存里仍是旧 blob**，是"本地不对不替换"的主要源头。
2. **桌面 relativePath 语义不等于 Storage 对象键**：桌面上传二进制实际在 `{screwId}/{attId}`（supabase.rs:1445-1448），而 `index.json` 记录的 `relative_path` 是本地可读路径、同步时还可能整行覆盖云端 relativePath → Web 端按 relativePath 拼 `/att` URL 可能 404（attachments.rs:611-614 已点明）。**桌面必须改为"对象键=relativePath 或统一 sha256"并以其为准下载。**
3. **桌面下载固定按 `{screwId}/{attId}`**（attachments.rs:520-522）：Web 新建的 `sha256/<hex>` 对象桌面会 404。下载应以云端 meta 的对象键为准。
4. **meta 不落本地（shared 端）**：无法离线/后台对账，"错换/多删"缺数据基础 → 需新增本地 meta 镜像。
5. **sha256 列覆盖不全**：桌面上传不写、老对象为空串（migrate `attachments_meta.sha256` 已建列，但仅 Web 新上传回填）。老数据一致性只能退化为 updated_at 时间门。
6. **无 ETag/304 消费**：Worker `/att` 强制 `immutable` 边缘缓存、不回传条件请求（worker.js:110-134）。不依赖它——**一致性靠 meta.sha256 / updated_at**，ETag 只作为可选增强。
7. **`updated_at` 时间比较只覆盖"meta 级"合并，未覆盖"内容级"重拉**：desktop 更新 meta 不动本地文件（attachments.rs:430-432），旧键对象被覆盖时文件不更新 → 需要"云端 updated_at 变 → 触发二进制重验"。
8. **缩略图 thumbPath**：同样对象、同样需要校验与清理；引用计数删除时已覆盖（attachments.ts:376,394），但 Web `webThumbObjectUrl` 只是把 relativePath 换成 thumbPath 走同一缓存，无独立 rec。
9. **"强制刷新"整体清空 Cache Storage**（More.vue:128-135）会导致重下，reconcile 的 rec 记录也应随刷新重建。
10. **移动 App 无任何本地业务持久缓存以外的附件层**：前端 fetch CF 代理 + Cache Storage，无 Rust 命令介入（mobile-web/src-tauri/lib.rs:8-16）——改动集中在 `shared/`，Web/App/PC Web 一次生效。

---

## 3. 统一模型

### 3.1 云端真源（不变）

- `attachments_meta` 每行 = 一份附件的**权威声明**：`id, screwSpecId, relativePath(=Storage 对象键), thumbPath, sha256, size, updated_at, mimeType, ...`
- Storage `mold-attachments` 对象 = 不可变二进制（新写入一律内容寻址 `sha256/<hex>`）。

### 3.2 每端本地新增「缓存记录 rec」（对齐的账本）

```
AttachmentRec {
  metaId: string            // = attachments_meta.id
  screwSpecId: string
  objectKey: string         // 主对象键（relativePath）
  thumbKey: string          // 缩略图对象键（可空）
  sha256: string            // 本地缓存实际内容的哈希（空=未校验）
  metaUpdatedAt: string     // 上次据以落定 rec 的云端 meta.updated_at
  size: number
  lastUsedAt: number        // LRU 候选（容量策略可选）
}
```

- Web/移动：IndexedDB 增 store（沿用 `mold-management-cache` DB，新增 `attachment_meta` + `attachment_rec` 或合成一个 rec store，meta 全量镜像一并维护）。
- 桌面：`ScrewAttachment`/`index.json` 增字段（sha256/thumbPath），合并逻辑（§3.4）写入 rec 语义；磁盘文件不变。

### 3.3 校验决策表（一次拉取 vs 直接用）

设云端 meta 提供 `meta.sha256` 与 `meta.updated_at`；本地 rec 记录 `rec.sha256`（缓存实际内容 hash）与 `rec.metaUpdatedAt`。

| 场景 | 缓存命中 | rec 记录 | 判断依据 | 动作 |
|---|---|---|---|---|
| A. 内容寻址键 `sha256/<hex>` | 有 | 任意 | 键即指纹；只需确认对象存在 | **直接用**，仅回写 rec.metaUpdatedAt |
| B. 旧键 + 双方都有 sha256 | 有 | `rec.sha256 == meta.sha256` | 内容 hash | **直接用** |
| C. 旧键 + 双方 hash 不一致 | 有 | 不同 | 对象被覆盖过 | **重拉替换**，回写新 hash |
| D. 旧键 + rec 无 hash、meta 有 hash | 有 | — | 未校验过 | 读缓存 blob 算 `sha256Hex`：与 meta 相同→回写 rec 后用；不同→按 C |
| E. 旧键 + meta.sha256 为空（老数据） | 有 | `meta.updated_at == rec.metaUpdatedAt` | **时间门** | 时间相同→直接用；更新→重拉替换并回写 |
| F. 无缓存 | — | — | — | 下载物化；落缓存时算 sha256（有值可交叉验证 meta），写 rec |
| G. thumb | — | — | 与主对象同规则（用 thumbKey 独立走 A~F） | — |

> 时间比较与 hash 比较的职责切分：`updated_at` 是"云端声明是否变了"的廉价哨兵（触发 D/E 的重验）；`sha256` 是内容最终裁决（决定是否真的传数据）。哈希相同但 updated_at 新 → 只更新时间，**不重新下载**。

### 3.4 统一 reconcile（对"某螺丝规格或全量"的 meta 集合）

```
reconcile(cloudMetas):
  1) 账本合并（元数据层）
     - upsert rec/meta：updated_at 新者胜（本地无记录 → 新增）
     - 删除传播：本端账本里有、cloudMetas 里没有且曾见于云端 → 删 rec + evict 缓存对象
  2) 校验（本地有且对 → 用；否则标记待物化）
     - 按 §3.3 决策表逐条判定，产生 actions: [USE, REFETCH]
  3) 物化（范围与节流按「端差异化」表执行）
     - 下载 → sha256Hex 校验（E 类跳过，只回写 updatedAt）→ Cache/磁盘写入 → rec 回写
     - 桌面：同步/启动后台逐条补齐全部"新增/可疑"到磁盘（离线镜像），不阻塞 UI；
     - App/PWA：仅物化「当前/最近规格」目标项（先缩略图后大文件），后台续传、不抢带宽
  4) 多删清理（对账收尾）
     - 本地缓存枚举（Cache Storage keys / 磁盘扫描）∪ thumb，
       减去 cloudMetas 全部对象键 + 本端未推送新建（outbox pending）→ 多余对象 evict/删除
```

- 幂等、可中断续跑：每批处理后持久化 rec；中断只丢进度不坏账。
- 触发点：①启动成功后空闲期（`requestIdleCallback`/setTimeout，等首屏与首次同步完成）；②同步 done 事件/网络恢复（online）；③打开详情页对当前规格的 meta 先即时 reconcile（保证"本地对则零网络"）；④"强制刷新清缓存"后自动重建 rec。
- 后台节流：并发 3、每批后让出；同会话不做无限循环（跑完即止，改由下次触发）。

---

## 4. 分端改造

### 4.1 共享层 `shared/`（移动 App / 移动 Web / 桌面 Web 一次生效）

- `shared/src/api/attachments.ts`：
  - 读路径收敛：`webAttachmentObjectUrl / webThumbObjectUrl / webDownloadAttachment` 先过 rec 决策（§3.3 A~G），命中即用；未命中走现有下载并写 rec。
  - 上传（内容寻址）后：写 rec（含 sha256、metaUpdatedAt）。
  - 删除/级联删除：删 rec + evict（现有引用计数保留）。
- 新增 `shared/src/api/attachmentCache.ts`：
  - IDB store（`attachment_rec`，建议与现有 cache.ts 同库不同 store）；离线可用。
  - 增量拉 meta：`updated_at` 水位拉 `attachments_meta`（全量列可选 `id,screwSpecId,relativePath,thumbPath,sha256,size,mimeType,updated_at`，量级百行内可整表拉）。
  - reconcile runner（§3.4），并发 3、空闲触发、进度/幂等。
  - `pruneLocalCache()` 多删清理（Cache Storage `keys()` 差集）。
- PC Web 复用：`src/api/index.ts` 浏览器分支已全部走 `@mold/shared`（:22-29,263-289），自动获得；仅在其"强制刷新"处理处补 rec 重建。

### 4.2 移动 App

- 无 Rust 命令参与（现状如此），全部由 4.1 覆盖；WebView 后台时依赖 JS 定时任务窗口，**进入前台触发一次 reconcile**即可（无需保活后台）。
- 注意 App 壳对 Cache Storage/配额同浏览器实现，`navigator.storage.estimate` 可查容量。

### 4.3 桌面 Tauri（Rust，`attachments.rs`/`supabase.rs`）

- `ScrewAttachment` + `index.json` 增加 `sha256`/`thumb_path`/`derived_from`（serde default 兼容旧索引）；`cloud_meta_to_attachment` 读全字段。
- **下载改按 meta 对象键**：`download_attachment` 以 `meta.relative_path`（=对象键）直下（替代硬编码 `{screwId}/{attId}`），修复 Web 内容寻址对象 404。
- **下载时实时 sha2 摘要**：`meta.sha256` 有值且不符 → 不落盘、报错/标记（下轮重试）；无值 → 落盘并回写 rec.sha256。
- **懒 resolve 加校验**：文件存在 ≠ 足够——按 §3.3 B~E 判断是否需要重下；后台/同步后对 rec 逐条 reconcile（下载放后台线程，避免再发生主线程阻塞类事故）。
- **离线优先的后台补齐**：每次同步/启动后，把云端「新增 + 本地可疑/缺失」的附件二进制逐条补齐到磁盘（后台、可开关/限速），使断网时已同步规格附件全部可用；未及补齐的条目打开时显示「需联网」占位并保持 UI 流畅（不得走主线程阻塞下载）。
- 断网语义：读取走本地磁盘，同步/删除/编辑走既有离线队列；附件层失败只影响单附件，不阻断数据浏览。
- **上传写 sha256**：push 前本地算 sha2，写入 meta（`push_attachment_meta` 扩列）。
- **多删物理清理**：merge 后扫描 `attachments/` 目录，清除既不在 index、也不属于当前 thumbPath 引用的孤儿文件。
- `merge_cloud_meta` 已有 updated_at 时间合并与 seen 删传播保留，仅在其上叠加 rec/hash 逻辑。

### 4.4 Worker / 服务端（可选、低优先）

- `/att` 保持 `immutable` 边缘缓存；**可选**：上游已带 ETag 时透传并支持 `If-None-Match`（进一步省流量，非必须，因为决策表已用 meta 判定）。
- **存量 sha256 回填**：`where sha256=''` 的老附件，对象键不变，跑一次性任务（本地脚本/Worker 后台）从 Storage 读对象算 sha256 回填列；回填完成前这些行走 §3.3 E 时间门。这是把"hash 覆盖所有端所有数据"补全的最后一块。

---

## 5. 兼容与迁移

- 旧缓存与旧 index.json **不失效**：首次升级只建 rec（无 rec 行 → 按 D/E 惰性校验，不触发全量重下）；被 D/E 判"可疑"的才重拉一次并固化 hash，之后稳定命中。
- 双轨对象键长期共存：**新上传一律 sha256**；老附件不重命名对象（避免大规模搬移），靠 rec.sha256 列弥补其内容指纹缺失；若未来要收敛，可后台把老对象复制到 `sha256/<hex>` 并更新 relativePath（引用计数删除旧对象），列为可选 P3。
- 桌面 relativePath 语义修正属于**前置修复**（§2.2/2.3），否则对账会以错误键拉取/清理，须与 4.3 一并实施。
- 强制刷新/卸载：清缓存时同时清 rec（或下次 reconcile 自动重建）；不产生错误删除（多删仅按当前云端全集，不会误伤未推送本地新建——后者有 outbox pending 保护集）。

## 6. 容量与隐私

- 以云端全集为界：缓存总量 ≈ 当前全部附件引用对象（含共享去重），删除规格/附件即腾出 → 无无限膨胀。
- 可选 LRU 兜底：`navigator.storage.estimate` 逼近配额时，按 `rec.lastUsedAt` 清最久未用缩略图/大 PDF（默认关闭）。
- 缓存均为私有桶经鉴权代理下载的登录用户数据，本地 Cache/磁盘不出设备；多删仅删本端缓存，不动云端。

## 7. 验收清单（评审后实现阶段使用）

1. Web（移动/PC）：上传两处相同图片 → Storage 仅一份、两附件 meta 引用同一 sha256 键；详情秒开（缓存命中零请求，Network 面板确认）。
2. 手动用脚本覆盖一个**旧键**对象的 Storage 内容（模拟桌面旧行为）→ 刷新 meta.updated_at → App/Web 再次打开应**替换为最新内容**（原 bug：永远显示旧缓存）。
3. 后台 reconcile：冷缓存打开 App → 空闲期自动按端策略缓存（App/Web：最近规格缩略图；桌面：补齐全部新增），期间 UI 不卡（无主线程长任务）。
4. 多删：删除某规格（含附件）→ 本地缓存中该规格全部对象（含 thumb）被清，Storage 对象在引用归零后删除。
5. 桌面：云上新上传的 sha256 附件可打开（不再 404）；本地手动改坏一个附件文件 → 打开被检测并重下；push 后云端 meta 带 sha256。
6. 老数据：`sha256=''` 行走时间门、回填任务后转入 hash 门；全程无"本地错却当对"。
7. **桌面断网验收**：完全断网（飞行/拔网线）启动桌面端 → 打开已同步规格，全部附件与缩略图流畅可看；未下载过的附件显示「需联网」占位，程序不卡、可正常浏览/编辑其余数据（离线队列可用）。
8. **App 提速/降级验收**：首次打开详情等待后，重复进入同一规格零网络秒开（Network 面板无附件请求）；断网打开已缓存规格可看图/PDF，未缓存附件有明确占位提示，列表与导航不阻塞。

## 8. 分阶段计划（评审确认后再排期）

| 阶段 | 内容 | 生效范围 |
|---|---|---|
| P0（前置修复） | 桌面下载按对象键 + index 增 sha256 字段 + push 写 sha256 | 桌面 Tauri |
| P1 | shared：rec store + 读路径决策 + 多删清理 + **App/PWA 预取（缩略图→当前→余项续传）** | 移动 Web/App、PC Web |
| P2 | 桌面：懒 resolve 校验 + **后台补齐（离线镜像，可开关/限速）** + 孤儿目录清理 + 断网占位 | 桌面 Tauri |
| P3 | 存量 sha256 回填任务（+可选对象键收敛） | 服务端/脚本 |

## 附：决策伪代码（reconcile 单规格）

```
for meta in cloudMetas:                       # 云上当前全集（按 updated_at 增量）
    rec = recs[meta.id]
    if !rec: recs[meta.id] = newRec(meta); queue(meta)     # 新增：物化
    elif meta.updated_at > rec.metaUpdatedAt:              # 时间变了 → 重验
        if contentAddressed(meta.relativePath): update only
        elif meta.sha256 and rec.sha256 == meta.sha256: update time only   # hash 裁决：不用重传
        else: queue(meta)                                  # 可疑/老数据：重拉一次
for local in enumerateCacheKeys():             # 多删
    if !cloudKeySet.contains(local) and !pendingLocalCreated.contains(local):
        evict(local)
```
