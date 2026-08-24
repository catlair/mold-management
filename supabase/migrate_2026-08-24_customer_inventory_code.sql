-- 螺丝规格表新增「客户库存码」列
-- 用途：支持云端同步，四端（Tauri 桌面 / PC Web / Flutter PWA / APK）共用显示
-- 打印：PC 端打印时若填写客户库存码，则用它替代外部ID合并进「外部ID/备注」列
-- 幂等：可重复执行
-- 执行方式：Supabase Dashboard → SQL Editor 粘贴运行；或 supabase db execute

alter table if exists public.screw_spec
  add column if not exists "customerInventoryCode" text;

comment on column public.screw_spec."customerInventoryCode"
  is '客户库存码（客户方物料码），选填；打印时优先于外部ID合并进备注列';
