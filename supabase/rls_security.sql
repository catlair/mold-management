-- ============================================================================
-- PWA 安全加固：RLS 访问策略（仅影响 anon key 客户端）
-- ============================================================================
-- 背景：
--   * schema.sql 已对全部业务表 + agent 相关表开启 `enable row level security`，
--     但未创建任何 policy —— 意味着除 service_role key（APK/PC 端，旁路 RLS）
--     外的客户端（anon key，PWA 登录后）默认无法访问任何表。
--   * PWA 用 anon key + Supabase Auth（固定账号）访问数据，因此需要为
--     authenticated 角色创建全表读写 policy。
--
-- 安全模型：
--   * 内部员工共享数据集（非多租户隔离）：所有已认证固定账号可访问全部行。
--   * 不开启匿名登录（避免匿名用户带 authenticated 角色穿透 policy）。
--
-- 影响范围（已验证）：
--   * APK（secret key / service_role）与 PC 桌面端（service_key）：旁路 RLS，行为不变。
--   * next_id RPC 为 security definer（schema.sql:31），以函数所有者权限执行，
--     绕过 RLS，PWA 登录用户可正常发号，无需对 id_sequences 开放。
--     id_sequences 因此不创建 policy，保持 service_role 独占。
--   * attachments_meta：PWA 不访问，保持 service_role 独占（不开放）。
--
-- 幂等：先 drop 再 create，可重复执行。
-- ============================================================================

-- 内部账号判定：仅放行 @mold.local / @thefish.icu 域名的已认证账号（员工共享数据集模型）。
-- 取代原先的 using(true) 全放行，防止任意 Supabase 注册账号穿透 RLS 读写全部业务表。
-- 更彻底的安全还需在 Supabase Auth 关闭公开注册（disable signups）。
create or replace function public.is_internal_user()
returns boolean
language sql
stable
as $$
  select coalesce(auth.email(), '') similar to '%@(mold\.local|thefish\.icu)'
$$;

do $$
declare
    t text;
    tables text[] := array[
        -- 螺丝
        'screw_spec',
        -- 冲头
        'punch_info', 'punch_in', 'punch_out', 'punch_screw_rel', 'punch_stock',
        -- 牙板
        'die_info', 'die_in', 'die_out', 'die_screw_rel', 'die_stock',
        -- 皮带
        'belt_info', 'belt_in', 'belt_usage', 'belt_stock',
        -- 主模具
        'main_mold_info', 'main_mold_in', 'main_mold_usage', 'main_mold_wire_rel', 'main_mold_stock',
        -- 剪刀
        'scissor_info', 'scissor_in', 'scissor_usage', 'scissor_wire_rel', 'scissor_stock',
        -- 上冲
        'upper_punch_info', 'upper_punch_in', 'upper_punch_usage', 'upper_punch_wire_rel', 'upper_punch_stock',
        -- AI 助手（会话 / 知识库 / 记忆，PC/移动端共用）
        'agent_chat_messages', 'agent_knowledge', 'agent_memory'
    ];
begin
    foreach t in array tables loop
        execute format('drop policy if exists "pwa_authenticated_all" on public.%I', t);
        execute format(
            'create policy "pwa_authenticated_all" on public.%I '
            'for all to authenticated using (public.is_internal_user()) with check (public.is_internal_user())',
            t
        );
    end loop;
end $$;

-- operation_log（PC 桌面端/Web 端写操作日志用）：若该表已在云端创建，则补建收窄策略。
-- 用 exists 保护：表不存在时跳过，避免建 policy 报错阻塞其余策略。
do $$
begin
  if exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'operation_log'
  ) then
    drop policy if exists "pwa_authenticated_all" on public.operation_log;
    create policy "pwa_authenticated_all" on public.operation_log
      for all to authenticated
      using (public.is_internal_user()) with check (public.is_internal_user());
  end if;
end $$;

-- 提示信息（执行后核对用）
select 'RLS policy created' as status, count(*) as table_count
from pg_policies
where policyname = 'pwa_authenticated_all';

-- ============================================================================
-- 2026-08-22 增补：桌面端 authenticated 模式
-- ============================================================================
-- PC 桌面端从 service key（旁路 RLS）迁移到 publishable key + Auth 固定账号
-- （desktop-sync@thefish.icu，凭据存 .dev，编译期注入），与 PWA 同一
-- authenticated 模型。云端已执行并验证：
--
--   * storage.objects 补 UPDATE 策略 att_bucket_update（mold-attachments 桶）：
--     桌面端附件上传用 x-upsert 覆盖同名对象，需要 INSERT+SELECT+UPDATE，
--     此前缺 UPDATE 会导致覆盖上传被 RLS 静默拒绝。
--   * 其余 authenticated 策略沿用现状（pwa_authenticated_all / att_meta_all_auth /
--     att_bucket_select|upload|delete），id_sequences 保持 service_role 独占。
--
-- 验证记录（REST 实测）：登录 200；screw_spec SELECT 有数据；agent_knowledge
-- INSERT/DELETE 204；next_id RPC 200；storage upsert 覆盖 200；纯 anon（仅
-- apikey）读业务表返回空集，RLS 生效。
-- ============================================================================
