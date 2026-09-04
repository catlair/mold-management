-- 包装箱标签产品模板表（2026-09-04）：
-- 模板从本地 JSON 迁移到云端，四端共享；新增 QAD 编码与打印类型字段。
-- 打印类型：qrcode = 二维码标签（当前唯一类型）；预留扩展（如合格证等版式）。

create table if not exists public.box_label_preset (
  id text primary key default gen_random_uuid()::text,
  "nameSpec" text not null default '',
  "repoNo" text not null default '',
  "qadCode" text not null default '',
  "batchNo" text not null default '',
  "minPackQty" bigint not null default 0,
  "innerPackQty" bigint not null default 0,
  "innerPackUnit" text not null default '袋',
  "packQty" bigint not null default 0,
  company text not null default '',
  "printType" text not null default 'qrcode',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.box_label_preset enable row level security;

-- 模板为非敏感产品信息：匿名可读（未登录页面也能加载），写操作仅限内部登录用户
drop policy if exists "box_label_preset_read_all" on public.box_label_preset;
create policy "box_label_preset_read_all" on public.box_label_preset
  for select to anon, authenticated using (true);

drop policy if exists "box_label_preset_authenticated_all" on public.box_label_preset;
create policy "box_label_preset_authenticated_all" on public.box_label_preset
  for all to authenticated
  using (public.is_internal_user()) with check (public.is_internal_user());

-- 迁移现有模板（CHCQP00264 十字槽自攻螺钉 st4.2X13 白色）；QAD 编码待补填
insert into public.box_label_preset
  ("nameSpec", "repoNo", "qadCode", "batchNo", "minPackQty", "innerPackQty", "innerPackUnit", "packQty", company, "printType")
select
  '十字槽自攻螺钉Screw      st4.2X13(白色)', 'CHCQP00264', '', '20260702',
  2500, 4, '袋', 10000, '重庆超艺贸易有限公司', 'qrcode'
where not exists (
  select 1 from public.box_label_preset where "repoNo" = 'CHCQP00264'
);
