# 事故记录：同步对无 `id` 列的库存汇总表报 42703（2026-09-03）

## 现象

Web / App 登录后从云端同步，6 张「库存汇总」表整表失败，其余表正常：

```
部分表同步失败（6/31）：冲头库存汇总: [punch_stock] 云端拉取失败: column punch_stock.id does not exist [42703]
（die_stock / belt_stock / main_mold_stock / scissor_stock / upper_punch_stock 同错）
```

错误在旧版被 UI 吞成「同步失败」4 个字，难以定位；0.2.11 起错误改为可复制对话框后才暴露真实报错。

## 根因

同步编排（`mobile-web/src/api/sync.ts`）假设「所有待同步表都有 `id` 列」，对每张表统一执行
`.order('id')` 分页、增量拉取 `.order('updated_at').order('id')`、对账 `.select('id')`。

但云端这 6 张库存汇总表（`schema.sql`）的主键是各自驼峰列、**没有 `id`**：

| 表 | 主键 |
|---|---|
| `punch_stock` | `"punchId"` text primary key |
| `die_stock` | `"dieId"` |
| `belt_stock` | `"beltId"` |
| `main_mold_stock` | `"mainMoldId"` |
| `scissor_stock` | `"scissorId"` |
| `upper_punch_stock` | `"upperPunchId"` |

PostgREST 解析到不存在的 `id` 列即报 `42703`，整张表同步失败且水位不推进。

## 引入时间线（git 证据）

| 日期 | 提交 | 发生了什么 |
|---|---|---|
| 2026-08-14 | `6a974fa2` / `fcaad42a` | Supabase 云端 schema 建立，库存汇总表以 `punchId` 等为主键，**无 `id` 列**；RLS 一并启用 |
| 2026-08-16 | `7181103a` | 增量同步迁移 `migrate_incremental_sync.sql`：只为同步表补 `updated_at` 触发器/索引，**只校验 `updated_at`、未校验是否有可排序主键/`id`**——不一致未被发现 |
| 2026-08-25 | `dd3a1fce` | 首次创建 `mobile-web/src/api/sync.ts`（Web 离线缓存+增量同步）。此阶段全量拉取不带 `id` 排序，无 id 表**可以正常同步** |
| 2026-08-28 | `8092f5c5` | Vue 移动端 Web 上线，`webTableEn` 把库存汇总表纳入同步清单 |
| **2026-09-02 22:39** | **`8a001db1`** | **引入点**：千行截断分页修复——为所有表加稳定排序 `.order('id')`/`.order('updated_at').order('id')` 与 `.select('id')` 对账，统一假设有 `id`。此后 6 张无 id 表在任何首轮/全量同步即报 42703 |
| 2026-09-03 | （本次会话） | Web/App 全量同步首次暴露；0.2.12 修复 |

结论：客户端 bug 于 **2026-09-02 的 `8a001db1`（分页修复）引入**；上游隐患来自 08-14 起的
「无 `id` 主键表」与 08-16「增量迁移只校验 `updated_at`」的组合，期间 30+ 天未被发现是因为
此前的拉取不带 `id` 排序 + 全量首拉恰好避开了问题路径。

## 修复（v0.2.12）

`sync.ts` 新增 `IDLESS_SORT_COL` 表清单（上表 6 张 → 各自主键列）：

- 恒全量拉取：按主键列分页（已实测 `order=punchId` 对 PostgREST 合法），`setTableRows` 整表替换；
- 不读/不写 `last_sync_at` 水位 → 永不落入「以 `id` 为锚」的增量与对账路径；
- 其余 25 张带 `id` 表行为不变。

同步错误上报同时改造为可复制对话框（`utils/syncError.ts`），避免再次出现「4 个字吞真相」。

发布面：Web `cy.thefish.icu`（wrangler deploy）；App OTA bundle `0.2.12`；
签名 APK `mold-management-tauri-arm64-0.2.12.apk`（同步地址已内建为 CF 代理，登录/同步不再直连 `supabase.co`）。

## 维护规则 / 后续建议

1. 新增任何进 `webTableEn`（对应移动端 `kTableEn`）的云端表，**必须带 `id` 主键 + `updated_at`**；
   否则一律补进 `sync.ts` 的 `IDLESS_SORT_COL` 并说明主键列。
2. `migrate_incremental_sync.sql` 类的增量迁移今后应同时校验主键（`id` 或业务主键）与 `updated_at` 两列。
3. 长期建议：同步引擎改为启动时探测各表主键（information_schema / PostgREST），消除硬编码 `id` 假设。
4. 该清单与移动端 Flutter 同步模型共用口径，Flutter 侧如有同名同步表需同步评估是否同病。
