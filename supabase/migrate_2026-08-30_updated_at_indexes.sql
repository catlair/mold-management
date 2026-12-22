-- 2026-08-30 review P2：给所有参与增量同步（updated_at 水位拉取）的表补 updated_at 索引。
-- 此前只有 7 张 *_info 表有该索引，20+ 张流水/关联/汇总表每次增量拉取都全表扫描。
-- 执行方式：Supabase Dashboard → SQL Editor（与既有 migrate_*.sql 相同）。

create index if not exists idx_punch_in_updated_at on public.punch_in (updated_at);
create index if not exists idx_punch_out_updated_at on public.punch_out (updated_at);
create index if not exists idx_punch_screw_rel_updated_at on public.punch_screw_rel (updated_at);
create index if not exists idx_punch_stock_updated_at on public.punch_stock (updated_at);
create index if not exists idx_die_in_updated_at on public.die_in (updated_at);
create index if not exists idx_die_out_updated_at on public.die_out (updated_at);
create index if not exists idx_die_screw_rel_updated_at on public.die_screw_rel (updated_at);
create index if not exists idx_die_stock_updated_at on public.die_stock (updated_at);
create index if not exists idx_belt_in_updated_at on public.belt_in (updated_at);
create index if not exists idx_belt_usage_updated_at on public.belt_usage (updated_at);
create index if not exists idx_belt_stock_updated_at on public.belt_stock (updated_at);
create index if not exists idx_main_mold_in_updated_at on public.main_mold_in (updated_at);
create index if not exists idx_main_mold_usage_updated_at on public.main_mold_usage (updated_at);
create index if not exists idx_main_mold_wire_rel_updated_at on public.main_mold_wire_rel (updated_at);
create index if not exists idx_main_mold_stock_updated_at on public.main_mold_stock (updated_at);
create index if not exists idx_scissor_in_updated_at on public.scissor_in (updated_at);
create index if not exists idx_scissor_usage_updated_at on public.scissor_usage (updated_at);
create index if not exists idx_scissor_wire_rel_updated_at on public.scissor_wire_rel (updated_at);
create index if not exists idx_scissor_stock_updated_at on public.scissor_stock (updated_at);
create index if not exists idx_upper_punch_in_updated_at on public.upper_punch_in (updated_at);
create index if not exists idx_upper_punch_usage_updated_at on public.upper_punch_usage (updated_at);
create index if not exists idx_upper_punch_wire_rel_updated_at on public.upper_punch_wire_rel (updated_at);
create index if not exists idx_upper_punch_stock_updated_at on public.upper_punch_stock (updated_at);
create index if not exists idx_recent_orders_updated_at on public.recent_orders (updated_at);
create index if not exists idx_attachments_meta_updated_at on public.attachments_meta (updated_at);
create index if not exists idx_attachments_meta_screw_spec on public.attachments_meta ("screwSpecId");
