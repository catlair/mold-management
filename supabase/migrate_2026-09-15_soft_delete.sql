-- ============================================================================
-- mold-management · 软删除（tombstone）迁移 —— schema v3
-- 执行时机：在 Supabase SQL Editor 运行一次（可重复执行，幂等）。
-- 影响的客户端：PC 桌面端 / APK / PWA（全部）。执行后**无需**同步升级客户端。
--
-- 为什么必须改软删（历史事故根因）
-- ---------------------------------------------------------------------------
-- 物理删除会让「云端已删除」与「本地从未拉到」这两种状态在拉取结果里
-- **完全同形**——两端只能靠「本地有该 id、云端 id 集合里没有」来反推删除。
-- 一旦云端 id 列表不完整（分页中断、RLS 静默过滤、表名映射异常、网络截断），
-- 各端就会把大量真实数据当孤儿**误删，且不可逆**。
--
-- 更致命的是配套的增量水位：各端只拉 `updated_at >= 水位` 的行，水位一旦推进，
-- 本地缺失的历史行**永远不会再补回来**，而「本地缺行」又无法与「云端已删行」区分，
-- 于是既不能安全补齐、又不能安全删除。真实表现：同步提示成功 100+ 条，
-- 列表却只剩最近几天变动的几行。
--
-- 软删后状态变得可判定：
--   * 云端有行、deleted_at 为空      → 有效行，本地应存在（缺了就补齐）
--   * 云端有行、deleted_at 非空      → 已废弃，本地应删除（明确的删除信号）
--   * 云端无该行                     → 只可能是本地新增/待推送，**绝不是删除**
-- 因此「本地多出行」的误删路径被根除，「本地缺行」变得可安全修复。
--
-- 本迁移做三件事（一次遍历完成）
-- ---------------------------------------------------------------------------
--   1) 为全部业务表补 `deleted_at` / `deleted_by` 两列（幂等）。
--   2) 给每张业务表挂 BEFORE DELETE 触发器：任何客户端发出的物理 DELETE
--      都被自动改写为「标记废弃」（UPDATE deleted_at = now()，并返回 NULL 取消删除）。
--      → 旧版本客户端（0.2.8 桌面端、旧 APK、PWA）即使仍发 DELETE，也不会真删，
--        升级前后的数据都保得住。
--      → 该 UPDATE 会触发既有的 set_updated_at 触发器，updated_at 自动前进，
--        各端下一次增量拉取即可拿到这条「已废弃」标记。
--   3) 建 `idx_<表>_live` 部分索引，供各端 `deleted_at is null` 的计数/查询走索引。
--
-- ⚠ 表清单只有一份 `tabs` 数组，必须与全局同步表映射
--   （shared/src/api/crud.ts 的 `webTableEn`，共 31 张）保持一一对应。
--   历史教训：本文件曾把清单抄了三份，其中两份漏了 `recent_orders`，
--   导致该表只补了列没挂触发器——物理删除照旧生效，等于该表没被保护。
--
-- 附带收益：软删行的 id 恒在云端 id 集合内，各端历史上那条
-- 「拉全量 id → 删本地多余行」的对账逻辑随之变为安全（不会再误判）。
--
-- 关于存量已被物理删除的历史数据
-- ---------------------------------------------------------------------------
-- 本迁移无法追溯迁移之前已经真删掉的行（信息已不存在）。若本地仍有这些行的
-- 残留副本，它们会显示为「本地有、云端无」。新版本客户端不再据此删除，
-- 而是如实报告差异，由人工确认后处理。
--
-- 需要彻底清空某些废弃行时（谨慎）
-- ---------------------------------------------------------------------------
--   ALTER TABLE public.<表名> DISABLE TRIGGER trg_<表名>_soft_delete;
--   DELETE FROM public.<表名> WHERE deleted_at IS NOT NULL;
--   ALTER TABLE public.<表名> ENABLE TRIGGER trg_<表名>_soft_delete;
-- ============================================================================

-- ---------- 0. 软删函数：把物理 DELETE 改写为标记废弃 ----------
-- 用 ctid 定位当前行：业务表主键列名不统一（有 id 也有 punchId/dieId/…），
-- ctid 无需知道主键名即可精确命中 DELETE 目标行。
-- 返回 NULL = 取消原 DELETE。UPDATE 会再触发 trg_*_updated（刷新 updated_at）。
create or replace function public.soft_delete_row()
returns trigger
language plpgsql
as $$
begin
    execute format(
        'update public.%I set deleted_at = now(), deleted_by = $1 where ctid = $2',
        tg_table_name
    ) using coalesce(current_user, 'unknown'), old.ctid;
    return null;
end;
$$;

-- ---------- 1~3. 一次遍历完成：补列 → 挂触发器 → 建有效行索引 ----------
do $$
declare
    t text;
    -- 唯一清单：与 shared/src/api/crud.ts 的 webTableEn（31 张）严格对应
    tabs text[] := array[
        'screw_spec',
        'punch_info','punch_in','punch_out','punch_screw_rel','punch_stock',
        'die_info','die_in','die_out','die_screw_rel','die_stock',
        'belt_info','belt_in','belt_usage','belt_stock',
        'main_mold_info','main_mold_in','main_mold_usage','main_mold_wire_rel','main_mold_stock',
        'scissor_info','scissor_in','scissor_usage','scissor_wire_rel','scissor_stock',
        'upper_punch_info','upper_punch_in','upper_punch_usage','upper_punch_wire_rel','upper_punch_stock',
        'recent_orders'
    ];
begin
    foreach t in array tabs
    loop
        -- 表不存在则跳过（不阻断整批迁移）
        if not exists (
            select 1 from pg_class c
            join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' and c.relname = t
        ) then
            raise notice '跳过不存在的表: %', t;
            continue;
        end if;

        -- 1) 补列（幂等）
        execute format('alter table public.%I add column if not exists deleted_at timestamptz', t);
        execute format('alter table public.%I add column if not exists deleted_by text', t);

        -- 2) 软删触发器（幂等：先 drop 再 create）
        execute format('drop trigger if exists trg_%s_soft_delete on public.%I', t, t);
        execute format(
            'create trigger trg_%s_soft_delete before delete on public.%I
             for each row execute function public.soft_delete_row()',
            t, t
        );

        -- 3) 有效行部分索引（幂等）
        execute format(
            'create index if not exists idx_%s_live on public.%I (updated_at) where deleted_at is null',
            t, t
        );
    end loop;
end;
$$;

-- ---------- 4. 核对 ----------
-- 期望：软删触发器 = 31（= webTableEn 表数）
--       补列失败的表 = 0
select
    count(*) as soft_delete_triggers
from pg_trigger tr
join pg_class c on c.oid = tr.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and tr.tgname like 'trg_%_soft_delete'
  and not tr.tgisinternal;

-- 逐表明细：应全部 trg=1, cols=2
select
    c.relname as tbl,
    (select count(*) from pg_trigger tr
      where tr.tgrelid = c.oid and tr.tgname like 'trg_%_soft_delete' and not tr.tgisinternal) as sd_trg,
    (select count(*) from information_schema.columns col
      where col.table_schema = 'public' and col.table_name = c.relname
        and col.column_name in ('deleted_at','deleted_by')) as sd_cols
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
  and c.relname in (
      'screw_spec',
      'punch_info','punch_in','punch_out','punch_screw_rel','punch_stock',
      'die_info','die_in','die_out','die_screw_rel','die_stock',
      'belt_info','belt_in','belt_usage','belt_stock',
      'main_mold_info','main_mold_in','main_mold_usage','main_mold_wire_rel','main_mold_stock',
      'scissor_info','scissor_in','scissor_usage','scissor_wire_rel','scissor_stock',
      'upper_punch_info','upper_punch_in','upper_punch_usage','upper_punch_wire_rel','upper_punch_stock',
      'recent_orders'
  )
order by c.relname;
