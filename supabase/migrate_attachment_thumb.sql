-- 12. 附件 PDF 缩略图路径（首页预渲染，上传时生成）
--     缩略图二进制存 Supabase Storage（同 bucket: mold-attachments），
--     路径为 {screwSpecId}/{attachmentId}.thumb.png；
--     本列仅保存相对路径，列表页直接 getPublicUrl 加载，免去实时解析。
alter table public.attachments_meta
    add column if not exists "thumb_path" text;

comment on column public.attachments_meta."thumb_path" is
    'PDF 首页缩略图相对路径（同 bucket 下的 {screwSpecId}/{attachmentId}.thumb.png），为空表示无缩略图';
