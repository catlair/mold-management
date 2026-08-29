-- 最近订单表（移动 Web 端「最近订单」功能）
-- 用途：记录某螺丝规格的订单（提交日期 / 交货日期 / 下单数量），
--       首页「最近订单」区块与订单列表页展示，点击跳转对应螺丝规格详情。
-- 约定：与既有业务表一致——camelCase 列名、updated_at 触发器（增量同步水位）、
--       id 由 next_id RPC 分配（seq=recent_order，前缀 DO，RPC 首次调用自动建序列行）。
-- 幂等：可重复执行
-- 执行方式：Supabase Dashboard → SQL Editor 粘贴运行；或用 .dev 的 SUPABASE_ACCESS_TOKEN 走
--           管理 API /v1/projects/{ref}/database/query（同 scripts/backup_supabase.py 的 call()）

create table if not exists public.recent_orders (
    "id"           text primary key,
    "screwSpecId"  text not null,
    "submitDate"   text,
    "deliveryDate" text,
    "quantity"     text,
    "updated_at"   timestamptz not null default now()
);

comment on table public.recent_orders is '最近订单：螺丝规格的提交/交货日期与下单数量（移动 Web 端）';

-- updated_at 触发器（增量同步水位依赖，与 migrate_incremental_sync.sql 同一函数）
drop trigger if exists trg_recent_orders_updated on public.recent_orders;
create trigger trg_recent_orders_updated before update on public.recent_orders
  for each row execute function public.set_updated_at();

-- RLS：与 rls_security.sql 的业务表策略一致（authenticated + is_internal_user 全表读写）
alter table public.recent_orders enable row level security;
drop policy if exists "pwa_authenticated_all" on public.recent_orders;
create policy "pwa_authenticated_all" on public.recent_orders
  for all to authenticated
  using (public.is_internal_user())
  with check (public.is_internal_user());
