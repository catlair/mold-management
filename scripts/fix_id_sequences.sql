-- ============================================================================
-- 云端 id_sequences 自愈对齐脚本
-- ----------------------------------------------------------------------------
-- 用途：把 id_sequences 的 next_num 对齐到各业务表已用最大序号 + 1，
--       确保 next_id RPC 分配的新 ID 永远不与已存在记录冲突。
-- 适用场景：
--   1) 从 backup_supabase.py 快照恢复云端业务表后，序列可能落后 → 先执行本脚本
--   2) 云端数据被手工插入/导入更大 id 后，序列落后 → 执行本脚本
--   3) 新建记录出现「覆盖已有记录 / 数量不增反减」问题时 → 执行本脚本
-- 注意：next_id 函数本身已实现自愈（分配时自动对齐），本脚本用于一次性整体修正。
-- ============================================================================

-- 通用对齐：对每个序列，取其对应业务表最大序号 + 1。
-- 序列名 → 业务表名、前缀 的映射与 supabase/schema.sql 中 next_id 一致。
do $$
declare
    rec record;
    max_used bigint;
    target bigint;
begin
    for rec in (
        select 'screw_spec' as seq, 'screw_spec' as tbl, 'LS' as prefix
        union all select 'punch', 'punch_info', 'CT'
        union all select 'punch_in', 'punch_in', 'CG'
        union all select 'punch_out', 'punch_out', 'CL'
        union all select 'punch_screw_rel', 'punch_screw_rel', 'GL'
        union all select 'die', 'die_info', 'YB'
        union all select 'die_in', 'die_in', 'YG'
        union all select 'die_out', 'die_out', 'YL'
        union all select 'die_screw_rel', 'die_screw_rel', 'YL'
        union all select 'belt', 'belt_info', 'PD'
        union all select 'belt_in', 'belt_in', 'PG'
        union all select 'belt_usage', 'belt_usage', 'PS'
        union all select 'main_mold', 'main_mold_info', 'ZM'
        union all select 'main_mold_in', 'main_mold_in', 'ZG'
        union all select 'main_mold_usage', 'main_mold_usage', 'ZS'
        union all select 'scissor', 'scissor_info', 'JD'
        union all select 'scissor_in', 'scissor_in', 'JG'
        union all select 'scissor_usage', 'scissor_usage', 'JS'
        union all select 'upper_punch', 'upper_punch_info', 'SC'
        union all select 'upper_punch_in', 'upper_punch_in', 'SG'
        union all select 'upper_punch_usage', 'upper_punch_usage', 'SS'
        union all select 'main_mold_wire_rel', 'main_mold_wire_rel', 'ZL'
        union all select 'scissor_wire_rel', 'scissor_wire_rel', 'JL'
        union all select 'upper_punch_wire_rel', 'upper_punch_wire_rel', 'SL'
    ) loop
        execute format(
            'select coalesce(max((substring(id from %s)::bigint)), 0) from public.%I where id like %L',
            length(rec.prefix) + 1, rec.tbl, rec.prefix || '%%'
        ) into max_used;
        target := coalesce(max_used, 0) + 1;
        insert into public.id_sequences (seq_name, prefix, next_num)
        values (rec.seq, rec.prefix, target)
        on conflict (seq_name) do update
            set prefix = excluded.prefix,
                next_num = greatest(id_sequences.next_num, excluded.next_num);
        raise notice '序列 % -> % (表 % 最大序号 %)', rec.seq, target, rec.tbl, coalesce(max_used, 0);
    end loop;
end $$;
