-- 2026-09-06 移动端图片内容寻址缓存策略：attachments_meta 增加 sha256 列。
-- 所有上传的二进制先算 SHA-256，对象键 = sha256/<hex>（内容寻址，天然去重，
-- 对象键不可变 → CF 边缘缓存与端上 Cache Storage 永不过期）。
-- 元数据记录 sha256：删除时按 relativePath 引用计数判断对象是否仍被引用；
-- 索引支撑「按对象键查引用」与「按 hash 查附件」两类查询。

alter table public.attachments_meta add column if not exists "sha256" text;
create index if not exists idx_attachments_meta_sha256 on public.attachments_meta ("sha256");
