// 移动端 Web 数据层统一入口：纯浏览器环境直连 Supabase 云端真源。
// 从 PC 端 src/api/web 复制移植，函数签名保持不变（双轨同步维护约定见 MEMORY.md）。
export * from './supabaseClient'
export * from './crud'
export * from './stock'
export * from './excel'
export * from './attachments'
export * from './agent'
export * from './backup'
export * from './autoBackup'
