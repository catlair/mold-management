-- box_label_preset 读取兼容列（2026-09-16）
--
-- 背景（线上事故）：
--   客户端读本表时用了 `order=createdAt.asc`，而本表的时间列实际是 snake_case 的
--   `created_at`（见 migrate_2026-09-04_box_label_preset.sql）。PostgREST 直接返回
--   400 —— `column box_label_preset.createdAt does not exist` ——
--   于是模板列表**从来没有成功从云端读到过**；前端 catch 里又什么都不做，
--   静默回退到内置 JSON（只有 1 条），用户看到的现象就是
--   「保存云端后一刷新就没了」。
--
--   注意区分：agent_chat_messages 的时间列确实叫 "createdAt"（带引号的 camelCase），
--   本表叫 created_at。两张表不同名，别照抄。
--
-- 代码侧已修正为按 `created_at` 排序：
--   - src-tauri/src/supabase.rs  fetch_box_label_presets
--   - src/views/BoxLabel.vue     loadPresets
--
-- 本迁移补一个只读生成列别名，让**已经发布出去、无法立即升级**的旧客户端
-- （桌面 0.2.43 / 任意缓存版本）也能马上恢复正常读取，不必等重新编译安装包。
--
-- 清理时机：所有客户端都升级到含上述修复的版本后，直接执行
--   drop column if exists public.box_label_preset."createdAt";
-- 新代码不会用到这一列。
--
-- 执行备注：Supabase Management API（POST /v1/projects/{ref}/database/query）
-- 一次只吃**单条**语句，带注释/多语句会 400。逐条执行：
--   1) alter table ...
--   2) comment on column ...
--   3) notify pgrst, 'reload schema'
-- 2026-09-16 已按上述顺序在云端执行完毕。

alter table public.box_label_preset
  add column if not exists "createdAt" timestamptz
  generated always as (created_at) stored;

comment on column public.box_label_preset."createdAt" is
  '只读兼容列：旧客户端按 createdAt 排序查询的兼容别名，等价于 created_at。新代码不再使用，全量升级后可删除。';

-- 让 PostgREST 立刻重载 schema 缓存，否则新增列在其缓存里不可见，旧客户端仍会 400
notify pgrst, 'reload schema';
