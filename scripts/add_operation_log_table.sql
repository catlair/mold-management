-- ============================================================================
-- operation_log 云端表：跨端统一操作日志（PC桌面/浏览器预览/移动PWA/移动APK）
-- 记录哪个用户、哪个平台、哪台设备触发的增删改/导入操作。
-- 设计：
--   * id 自增（bigserial），ts 为 Unix 秒（对齐桌面端本地 log.ts）
--   * user/platform/device 三字段：user 已登录端为账号名，无登录端为"匿名用户"；
--     platform 区分来源（桌面/浏览器/Web(PWA)/Android/iOS）；
--     device 为设备唯一标识（桌面用机器 uuid，浏览器 localStorage，移动端持久化 uuid）
--   * 写入：anon（无登录端）与 authenticated（登录端）均可 INSERT
--   * 读取：PC 桌面用 service_role（旁路 RLS）读取；移动端查看（后续）authenticated 可 SELECT
-- ============================================================================

create table if not exists public.operation_log (
    "id"          bigserial primary key,
    "ts"          bigint not null default (extract(epoch from now()))::bigint,
    "tableName"   text not null,
    "operation"   text not null,           -- add / update / delete / import
    "recordId"    text,
    "summary"     text not null,
    "user"        text not null default '匿名用户',
    "platform"    text not null default '未知',
    "device"      text,
    "created_at"  timestamptz not null default now()
);

create index if not exists idx_operation_log_ts        on public.operation_log("ts");
create index if not exists idx_operation_log_platform  on public.operation_log("platform");
create index if not exists idx_operation_log_user      on public.operation_log("user");

alter table public.operation_log enable row level security;

-- 所有端均可写入日志（含匿名端：桌面/浏览器/APK）
drop policy if exists "operation_log_anon_insert" on public.operation_log;
create policy "operation_log_anon_insert"
    on public.operation_log for insert
    to anon, authenticated
    with check (true);

-- 登录用户可读取日志（PWA 端查看用）
drop policy if exists "operation_log_auth_select" on public.operation_log;
create policy "operation_log_auth_select"
    on public.operation_log for select
    to authenticated
    using (true);

-- PC 桌面端可读取日志：桌面端用 publishable key（anon 角色）直连 PostgREST，
-- 若只放行 authenticated，anon 查询会返回 200 + 空数组（RLS 行级过滤），
-- 导致 PC 端日志页「云端为空、本地被忽略」显示空白。操作日志不含业务明细，
-- 开放 anon 读取以支持 PC 端「云端统一视图」（写入仍按上面 anon_insert 放行）。
drop policy if exists "operation_log_anon_select" on public.operation_log;
create policy "operation_log_anon_select"
    on public.operation_log for select
    to anon
    using (true);
