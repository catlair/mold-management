// Web 版数据层统一入口：浏览器环境（isTauri=false）下由 src/api/index.ts 桥接使用。
// 所有函数直连 Supabase 云端真源，与移动端 Flutter PWA 等价。
export * from './supabaseClient'
export * from './crud'
export * from './stock'
export * from './excel'
export * from './attachments'
export * from './agent'
export * from './backup'
export * from './autoBackup'
export * from './sync'
