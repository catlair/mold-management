-- ============================================================================
-- mold-management · Supabase Postgres Schema
-- 真源 = 云端 Postgres（英文表名），本地 SQLite 为副本，多端最终一致。
--
-- 设计要点：
--   * 表名全部英文（如 screw_spec / punch_info），与桌面端 SHEETS 一一映射
--   * 列名与本地 SQLite 完全一致（camelCase，如 screwSpecId / currentStock），
--     迁移零列重命名，仅换表名。Postgres 中 camelCase 列用双引号引用。
--   * 每表带 updated_at timestamptz，用于 last-write-wins 冲突解决
--   * id 保留前缀语义（LS/CT/...），序号通过 id_sequences 全局唯一分配，
--     保证桌面端/移动端并发新增不冲突
--
-- 在 Supabase SQL Editor 中执行本文件即可建库。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 全局唯一 ID 分配
-- ---------------------------------------------------------------------------
create table if not exists public.id_sequences (
    seq_name text primary key,   -- 业务序列名，如 'screw' / 'punch'
    prefix   text not null,      -- ID 前缀，如 'LS' / 'CT'
    next_num bigint not null default 1
);

-- 获取下一个全局唯一 ID（原子操作，跨端唯一）
-- 自愈版：每次分配前对齐业务表已用最大 id，避免本地回退生成过更大 id 后
-- 云端序列落后、新建记录分配到已存在旧号（导致 upsert 覆盖/删除数据丢失）。
create or replace function public.next_id(p_seq text, p_prefix text default 'LS')
returns text
language plpgsql
security definer
as $$
declare
    n bigint;
    seq_val bigint;
    table_name text;
    max_used bigint;
    target bigint;
    like_pat text;
    qry text;
begin
    -- 序列名 -> 业务表名（主信息表及其明细；无映射则仅走序列）
    table_name := case p_seq
        when 'screw_spec' then 'screw_spec'
        when 'punch'      then 'punch_info'
        when 'punch_in'   then 'punch_in'
        when 'punch_out'  then 'punch_out'
        when 'punch_screw_rel' then 'punch_screw_rel'
        when 'die'        then 'die_info'
        when 'die_in'     then 'die_in'
        when 'die_out'    then 'die_out'
        when 'die_screw_rel'  then 'die_screw_rel'
        when 'belt'       then 'belt_info'
        when 'belt_in'    then 'belt_in'
        when 'belt_usage' then 'belt_usage'
        when 'main_mold'  then 'main_mold_info'
        when 'main_mold_in' then 'main_mold_in'
        when 'main_mold_usage' then 'main_mold_usage'
        when 'scissor'    then 'scissor_info'
        when 'scissor_in' then 'scissor_in'
        when 'scissor_usage' then 'scissor_usage'
        when 'upper_punch' then 'upper_punch_info'
        when 'upper_punch_in' then 'upper_punch_in'
        when 'upper_punch_usage' then 'upper_punch_usage'
        when 'main_mold_wire_rel' then 'main_mold_wire_rel'
        when 'scissor_wire_rel' then 'scissor_wire_rel'
        when 'upper_punch_wire_rel' then 'upper_punch_wire_rel'
        else NULL
    end;

    insert into public.id_sequences (seq_name, prefix, next_num)
    values (p_seq, p_prefix, 1)
    on conflict (seq_name) do update set prefix = excluded.prefix;

    -- 行锁：并发分配请求串行化，避免两次 update 之间的竞态导致重复 ID。
    perform 1 from public.id_sequences where seq_name = p_seq for update;

    select next_num into seq_val from public.id_sequences where seq_name = p_seq;
    target := coalesce(seq_val, 1);

    -- 对齐业务表最大 id（自愈：本地回退生成过更大 id 后云端序列落后时，避免分配到已存在的旧号）
    if table_name is not null then
        like_pat := p_prefix || '%';
        qry := 'select coalesce(max((substring(id from ' || (length(p_prefix) + 1) || ') )::bigint), 0) from public.'
               || quote_ident(table_name)
               || ' where id like ' || quote_literal(like_pat);
        execute qry into max_used;
        if max_used is not null and target <= max_used then
            target := max_used + 1;
        end if;
    end if;

    -- 单次原子自增（基于锁内已确定的 target），'for update' 已保证并发安全。
    update public.id_sequences
       set next_num = target + 1
     where seq_name = p_seq
    returning target into n;

    return p_prefix || lpad(n::text, 4, '0');
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. 螺丝规格表
-- ---------------------------------------------------------------------------
create table if not exists public.screw_spec (
    "id"              text primary key,
    "customer"        text,
    "externalId"      text,
    "customerInventoryCode" text,
    "name"            text,
    "headType"        text,
    "punch"           text,
    "threadType"      text,
    "die"             text,
    "headSize"        text,
    "headHeight"      text,
    "length"          text,
    "threadDiameter"  text,
    "shankLength"     text,
    "wireMaterial"    text,
    "plating"         text,
    "remark"          text,
    "updated_at"      timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 3. 冲头组
-- ---------------------------------------------------------------------------
create table if not exists public.punch_info (
    "id"           text primary key,
    "name"         text,
    "spec"         text,
    "material"     text,
    "safetyStock"  text,
    "remark"       text,
    "updated_at"   timestamptz not null default now()
);

create table if not exists public.punch_in (
    "id"         text primary key,
    "punchId"    text,
    "quantity"   text,
    "orderDate"  text,
    "status"     text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.punch_out (
    "id"         text primary key,
    "punchId"    text,
    "user"       text,
    "quantity"   text,
    "useDate"    text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.punch_screw_rel (
    "id"            text primary key,
    "punchId"       text,
    "screwSpecId"   text,
    "remark"        text,
    "isPrimary"     boolean not null default false,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.punch_stock (
    "punchId"       text primary key,
    "name"          text,
    "currentStock"  text,
    "safetyStock"   text,
    "status"        text,
    "updated_at"    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 4. 牙板组
-- ---------------------------------------------------------------------------
create table if not exists public.die_info (
    "id"            text primary key,
    "name"          text,
    "machineType"   text,
    "wireDiameter"  text,
    "safetyStock"   text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.die_in (
    "id"         text primary key,
    "dieId"      text,
    "quantity"   text,
    "orderDate"  text,
    "status"     text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.die_out (
    "id"         text primary key,
    "dieId"      text,
    "user"       text,
    "quantity"   text,
    "useDate"    text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.die_screw_rel (
    "id"            text primary key,
    "dieId"         text,
    "screwSpecId"   text,
    "remark"        text,
    "isPrimary"     boolean not null default false,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.die_stock (
    "dieId"         text primary key,
    "name"          text,
    "currentStock"  text,
    "safetyStock"   text,
    "status"        text,
    "updated_at"    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 5. 皮带组
-- ---------------------------------------------------------------------------
create table if not exists public.belt_info (
    "id"           text primary key,
    "name"         text,
    "machine"      text,
    "safetyStock"  text,
    "remark"       text,
    "updated_at"   timestamptz not null default now()
);

create table if not exists public.belt_in (
    "id"         text primary key,
    "beltId"     text,
    "quantity"   text,
    "orderDate"  text,
    "status"     text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.belt_usage (
    "id"         text primary key,
    "beltId"     text,
    "user"       text,
    "quantity"   text,
    "useDate"    text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.belt_stock (
    "beltId"        text primary key,
    "name"          text,
    "currentStock"  text,
    "safetyStock"   text,
    "status"        text,
    "updated_at"    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 6. 主模具组
-- ---------------------------------------------------------------------------
create table if not exists public.main_mold_info (
    "id"            text primary key,
    "name"          text,
    "holeDiameter"  text,
    "wireMaterial"  text,
    "safetyStock"   text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.main_mold_in (
    "id"           text primary key,
    "mainMoldId"   text,
    "quantity"     text,
    "orderDate"    text,
    "status"       text,
    "remark"       text,
    "updated_at"   timestamptz not null default now()
);

create table if not exists public.main_mold_usage (
    "id"           text primary key,
    "mainMoldId"   text,
    "user"         text,
    "quantity"     text,
    "useDate"      text,
    "remark"       text,
    "updated_at"   timestamptz not null default now()
);

create table if not exists public.main_mold_wire_rel (
    "id"            text primary key,
    "mainMoldId"    text,
    "wireMaterial"  text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.main_mold_stock (
    "mainMoldId"    text primary key,
    "name"          text,
    "currentStock"  text,
    "safetyStock"   text,
    "status"        text,
    "updated_at"    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 7. 剪刀组
-- ---------------------------------------------------------------------------
create table if not exists public.scissor_info (
    "id"            text primary key,
    "name"          text,
    "diameter"      text,
    "wireMaterial"  text,
    "safetyStock"   text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.scissor_in (
    "id"         text primary key,
    "scissorId"  text,
    "quantity"   text,
    "orderDate"  text,
    "status"     text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.scissor_usage (
    "id"         text primary key,
    "scissorId"  text,
    "user"       text,
    "quantity"   text,
    "useDate"    text,
    "remark"     text,
    "updated_at" timestamptz not null default now()
);

create table if not exists public.scissor_wire_rel (
    "id"            text primary key,
    "scissorId"     text,
    "wireMaterial"  text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.scissor_stock (
    "scissorId"     text primary key,
    "name"          text,
    "currentStock"  text,
    "safetyStock"   text,
    "status"        text,
    "updated_at"    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 8. 上冲组
-- ---------------------------------------------------------------------------
create table if not exists public.upper_punch_info (
    "id"            text primary key,
    "name"          text,
    "diameter"      text,
    "wireMaterial"  text,
    "safetyStock"   text,
    "remark"        text,
    "updated_at"    timestamptz not null default now()
);

create table if not exists public.upper_punch_in (
    "id"             text primary key,
    "upperPunchId"   text,
    "quantity"       text,
    "orderDate"      text,
    "status"         text,
    "remark"         text,
    "updated_at"     timestamptz not null default now()
);

create table if not exists public.upper_punch_usage (
    "id"             text primary key,
    "upperPunchId"   text,
    "user"           text,
    "quantity"       text,
    "useDate"        text,
    "remark"         text,
    "updated_at"     timestamptz not null default now()
);

create table if not exists public.upper_punch_wire_rel (
    "id"             text primary key,
    "upperPunchId"   text,
    "wireMaterial"   text,
    "remark"         text,
    "updated_at"     timestamptz not null default now()
);

create table if not exists public.upper_punch_stock (
    "upperPunchId"   text primary key,
    "name"           text,
    "currentStock"   text,
    "safetyStock"    text,
    "status"         text,
    "updated_at"     timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 8.b AI 助手会话表（完整聊天记录，跨设备共享 + 重启恢复）
-- sessionId 用于多会话：PC/移动端各自维护会话列表（本地），
-- 消息按 sessionId 存云端，同一会话（sessionId 相同）两端可见。
-- ---------------------------------------------------------------------------
create table if not exists public.agent_chat_messages (
    "id"          text primary key,
    "sessionId"   text not null default 'default', -- 会话 ID（对应 PC 端会话 id / 移动端会话 id）
    "role"        text not null,          -- user | assistant
    "content"     text not null,          -- 消息正文
    "reasoning"   text,                   -- 思考过程（assistant 可空）
    "createdAt"   text,                   -- 客户端本地时间（ISO 8601），用于排序
    "updated_at"  timestamptz not null default now()
);
create index if not exists idx_agent_chat_session_created on public.agent_chat_messages("sessionId", "createdAt");
create index if not exists idx_agent_chat_created on public.agent_chat_messages("createdAt");
alter table public.agent_chat_messages enable row level security;

-- ---------------------------------------------------------------------------
-- 8.c AI 知识库表（主人确认沉淀的业务知识，云端真源，PC/移动端共用）
-- entry 为主键（一条知识一句话）；其他端可读写同一份，AI 上下文注入。
-- ---------------------------------------------------------------------------
create table if not exists public.agent_knowledge (
    "entry"       text primary key,     -- 知识条目（原文）
    "updated_at"  timestamptz not null default now()
);
alter table public.agent_knowledge enable row level security;

-- ---------------------------------------------------------------------------
-- 8.d AI 跨会话记忆表（最近问答摘要，云端真源，PC/移动端共用）
-- entry 含时间戳前缀（"[时间] 问:… | 答:…"），按 updated_at 倒序取最近。
-- ---------------------------------------------------------------------------
create table if not exists public.agent_memory (
    "entry"       text primary key,     -- 记忆条目（含时间戳前缀）
    "updated_at"  timestamptz not null default now()
);
alter table public.agent_memory enable row level security;

-- ---------------------------------------------------------------------------
-- 9. 索引（提升查询与增量同步性能）
-- ---------------------------------------------------------------------------
create index if not exists idx_screw_spec_name  on public.screw_spec("name");
create index if not exists idx_punch_in_punch   on public.punch_in("punchId");
create index if not exists idx_punch_out_punch  on public.punch_out("punchId");
create index if not exists idx_punch_rel_punch  on public.punch_screw_rel("punchId");
create index if not exists idx_punch_rel_screw  on public.punch_screw_rel("screwSpecId");
create index if not exists idx_die_in_die       on public.die_in("dieId");
create index if not exists idx_die_out_die      on public.die_out("dieId");
create index if not exists idx_die_rel_die      on public.die_screw_rel("dieId");
create index if not exists idx_die_rel_screw    on public.die_screw_rel("screwSpecId");
create index if not exists idx_belt_in_belt     on public.belt_in("beltId");
create index if not exists idx_main_mold_in     on public.main_mold_in("mainMoldId");
create index if not exists idx_scissor_in_scis  on public.scissor_in("scissorId");
create index if not exists idx_upper_punch_in   on public.upper_punch_in("upperPunchId");
-- 所有表按 updated_at 建索引，供增量拉取
create index if not exists idx_screw_updated    on public.screw_spec("updated_at");
create index if not exists idx_punch_info_upd   on public.punch_info("updated_at");
create index if not exists idx_die_info_upd     on public.die_info("updated_at");
create index if not exists idx_belt_info_upd    on public.belt_info("updated_at");
create index if not exists idx_main_mold_upd    on public.main_mold_info("updated_at");
create index if not exists idx_scissor_upd      on public.scissor_info("updated_at");
create index if not exists idx_upper_punch_upd  on public.upper_punch_info("updated_at");

-- ---------------------------------------------------------------------------
-- 10. RLS：内部同步使用 service_role key（旁路 RLS）。
--     后续若开放匿名客户端访问，可在此基础上细化按用户隔离策略。
-- ---------------------------------------------------------------------------
alter table public.id_sequences         enable row level security;
alter table public.screw_spec           enable row level security;
alter table public.punch_info           enable row level security;
alter table public.punch_in             enable row level security;
alter table public.punch_out            enable row level security;
alter table public.punch_screw_rel      enable row level security;
alter table public.punch_stock          enable row level security;
alter table public.die_info             enable row level security;
alter table public.die_in               enable row level security;
alter table public.die_out              enable row level security;
alter table public.die_screw_rel        enable row level security;
alter table public.die_stock            enable row level security;
alter table public.belt_info            enable row level security;
alter table public.belt_in              enable row level security;
alter table public.belt_usage           enable row level security;
alter table public.belt_stock           enable row level security;
alter table public.main_mold_info       enable row level security;
alter table public.main_mold_in         enable row level security;
alter table public.main_mold_usage      enable row level security;
alter table public.main_mold_wire_rel   enable row level security;
alter table public.main_mold_stock      enable row level security;
alter table public.scissor_info         enable row level security;
alter table public.scissor_in           enable row level security;
alter table public.scissor_usage        enable row level security;
alter table public.scissor_wire_rel     enable row level security;
alter table public.scissor_stock        enable row level security;
alter table public.upper_punch_info     enable row level security;
alter table public.upper_punch_in       enable row level security;
alter table public.upper_punch_usage    enable row level security;
alter table public.upper_punch_wire_rel enable row level security;
alter table public.upper_punch_stock    enable row level security;

-- ---------------------------------------------------------------------------
-- 11. 附件元数据表（对应本地 attachments/index.json）
--     二进制存 Supabase Storage（bucket: mold-attachments），元数据存本表。
-- ---------------------------------------------------------------------------
create table if not exists public.attachments_meta (
    "id"             text primary key,
    "screwSpecId"    text not null,
    "displayName"    text,
    "fileName"       text,
    "mimeType"       text,
    "size"           bigint,
    "relativePath"   text,
    "annotations"    jsonb default '[]'::jsonb,
    "sortOrder"      integer default 0,
    "createdAt"      text,
    "thumb_path"     text,
    "updated_at"     timestamptz not null default now()
);
create index if not exists idx_att_meta_screw on public.attachments_meta("screwSpecId");

alter table public.attachments_meta enable row level security;

-- 附件 Storage bucket（对象存储，存图片/PDF 二进制）。
-- 私有桶（2026-08-28 migrate_attachment_private_and_derived.sql 已将线上桶转私有）：
-- 读取经 CF Worker /att 代理做登录校验，公开 URL 不可访问。此处与线上一致保持 private。
insert into storage.buckets (id, name, public)
values ('mold-attachments', 'mold-attachments', false)
on conflict (id) do update set public = false;

-- ---------------------------------------------------------------------------
-- 12. 操作日志表（桌面 Web 端 webLogOperation 写入；桌面端用本地 SQLite、移动端用本地日志，均不写云端）
--     注意：云端实际列为驼峰命名（tableName/recordId），与 Rust log.rs 云端推送键一致，
--     各端写入/读取均按驼峰；此处建表语句与云端保持一致，避免新部署漂移。
-- ---------------------------------------------------------------------------
create table if not exists public.operation_log (
    "id"         bigserial primary key,
    "ts"         bigint not null default (extract(epoch from now()))::bigint,
    "tableName"  text not null,
    "operation"  text not null,
    "recordId"   text,
    "summary"    text not null default '',
    "user"       text not null default '匿名用户',
    "platform"   text not null default '',
    "device"     text,
    "created_at" timestamptz not null default now()
);
alter table public.operation_log enable row level security;

-- 操作日志的 user/platform 由服务端触发器填充，防止客户端伪造（P0-1）。
-- user 一律取当前认证账号的「显示名」（auth.users.raw_user_meta_data->'display'，
-- 缺省回退邮箱本地部分）；未登录的 service_role 写入保留客户端提供的 user。
-- 需要读 auth.users，故 security definer；固定逻辑无用户输入，锁定 search_path。
create or replace function public.oplog_fill_actor()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
    disp text;
begin
    if auth.uid() is not null then
        select u.raw_user_meta_data->>'display' into disp
        from auth.users u where u.id = auth.uid();
        new."user" := coalesce(nullif(disp, ''), split_part(coalesce(auth.email(), ''), '@', 1), 'system');
        if coalesce(new."user", '') = '' then
            new."user" := 'system';
        end if;
    elsif coalesce(new."user", '') = '' then
        new."user" := '匿名用户';
    end if;
    if coalesce(new."platform", '') = '' then
        -- 客户端未提供平台时，按设备 ID 前缀推断
        if new."device" like 'webpwa-%' then
            new."platform" := 'Web(PWA)';
        elsif new."device" like 'web-%' then
            new."platform" := 'Web';
        elsif new."device" like 'tauri-%' then
            new."platform" := '桌面';
        elsif new."device" like 'apk-%' then
            new."platform" := 'Android';
        end if;
    end if;
    return new;
end;
$$;

-- 幂等：先清理本脚本曾创建的触发器再重建，保证本文件可在 SQL 编辑器中重复执行。
drop trigger if exists trig_operation_log_fill_actor on public.operation_log;
create trigger trig_operation_log_fill_actor
before insert on public.operation_log
for each row execute function public.oplog_fill_actor();

-- ---------------------------------------------------------------------------
-- 12. updated_at 自动更新触发器（同步正确性的基石）
-- ---------------------------------------------------------------------------
-- 所有带 updated_at 的业务表，UPDATE 时自动刷新 updated_at = now()。
-- 这样无论变更来自桌面端推送、移动端推送、还是直接 SQL，时间戳都准确，
-- 增量拉取（updated_at > 上次同步水位）才不会漏掉被编辑过的行。
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

-- 幂等：先清理本脚本曾创建的触发器，再对带 updated_at 的业务表统一重建。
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
    loop
        execute format(
            'create trigger trg_%s_updated before update on public.%I
             for each row execute function public.set_updated_at()',
            t, t
        );
    end loop;
end;
$$;
