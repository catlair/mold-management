-- 附件重构 2026-08-29：
--   1) mold-attachments 桶改私有：不再允许未签名公开 URL 访问，
--      各 Web 端统一经 CF Worker /att/* 代理（校验登录 JWT + 边缘缓存）读取；
--      authenticated 的 storage.objects SELECT/INSERT/UPDATE/DELETE 策略
--      （att_bucket_select|upload|delete|update）保持不变，上传/删除不受影响。
--   2) attachments_meta 增加可空列 derived_from：图片编辑保存为新附件（新唯一 id），
--      该列指向原图附件 id，原图永不覆盖；可空列对桌面/Flutter 端零破坏
--      （它们的 insert 不带该列，走默认空串；PostgREST upsert 未提及的列不覆盖）。
update storage.buckets set public = false where id = 'mold-attachments';

alter table public.attachments_meta add column if not exists derived_from text not null default '';
