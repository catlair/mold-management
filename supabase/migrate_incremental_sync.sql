-- ============================================================================
-- mold-management · 增量同步迁移（schema v2）
-- 执行时机：schema v1 -> v2 升级时在 Supabase SQL Editor 运行一次。
--
-- 背景：v1 中业务表只有 updated_at default now()（INSERT 时自动填），
--       UPDATE 不刷新（无触发器），导致增量拉取（updated_at > 水位）会漏掉
--       被编辑过的行。本迁移：
--   1) 创建 set_updated_at() 触发器函数
--   2) 为所有带 updated_at 的业务表建 BEFORE UPDATE 触发器
--   3) 把存量行的 updated_at 重置为 now()，让水位从「现在」开始，
--      避免历史偏旧时间戳造成增量漏行
-- 可重复执行（幂等）。
-- ============================================================================

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

-- 清理旧触发器后统一重建（幂等）
do $$
declare
    t text;
begin
    for t in
        select c.relname
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        where n.nspname = 'public' and c.relkind = 'r'
          and exists (
              select 1 from pg_trigger tr
              where tr.tgrelid = c.oid and tr.tgname = 'trg_' || c.relname || '_updated'
          )
    loop
        execute format('drop trigger if exists %I on public.%I',
            'trg_' || t || '_updated', t);
    end loop;
end;
$$;

do $$
declare
    t text;
begin
    for t in
        select c.relname
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        join pg_attribute a on a.attrelid = c.oid
        where n.nspname = 'public'
          and c.relkind = 'r'
          and a.attname = 'updated_at'
          and not a.attisdropped
          and c.relname in (
              'screw_spec','punch_info','punch_in','punch_out','punch_screw_rel','punch_stock',
              'die_info','die_in','die_out','die_screw_rel','die_stock',
              'belt_info','belt_in','belt_usage','belt_stock',
              'main_mold_info','main_mold_in','main_mold_usage','main_mold_wire_rel','main_mold_stock',
              'scissor_info','scissor_in','scissor_usage','scissor_wire_rel','scissor_stock',
              'upper_punch_info','upper_punch_in','upper_punch_usage','upper_punch_wire_rel','upper_punch_stock',
              'agent_chat_messages','agent_knowledge','agent_memory','attachments_meta'
          )
    loop
        execute format(
            'create trigger trg_%s_updated before update on public.%I
             for each row execute function public.set_updated_at()',
            t, t
        );
    end loop;
end;
$$;

-- 存量行 updated_at 重置为 now()：让水位从「现在」开始，历史偏旧时间戳不再影响增量。
do $$
declare
    t text;
begin
    for t in
        select c.relname
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        join pg_attribute a on a.attrelid = c.oid
        where n.nspname = 'public'
          and c.relkind = 'r'
          and a.attname = 'updated_at'
          and not a.attisdropped
          and c.relname in (
              'screw_spec','punch_info','punch_in','punch_out','punch_screw_rel','punch_stock',
              'die_info','die_in','die_out','die_screw_rel','die_stock',
              'belt_info','belt_in','belt_usage','belt_stock',
              'main_mold_info','main_mold_in','main_mold_usage','main_mold_wire_rel','main_mold_stock',
              'scissor_info','scissor_in','scissor_usage','scissor_wire_rel','scissor_stock',
              'upper_punch_info','upper_punch_in','upper_punch_usage','upper_punch_wire_rel','upper_punch_stock',
              'agent_chat_messages','agent_knowledge','agent_memory','attachments_meta'
          )
    loop
        execute format('update public.%I set updated_at = now()', t);
    end loop;
end;
$$;
