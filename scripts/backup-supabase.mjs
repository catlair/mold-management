#!/usr/bin/env node
// 云端数据快照备份（Node 版，替代 backup_supabase.py——本机已无可用 Python）。
//
// 备份内容（全部来自 Supabase 云端，双端/四端真源）：
//   1. 全部业务表 + attachments_meta（JSON 快照，Management API SQL 导出）
//   2. mold-attachments 私有桶全部附件文件（经 service_role 走 Storage REST）
// 存放：data/backups/supabase/<时间戳>/，保留最近 --keep 份（默认 30）
// 外发：整份快照按相对路径 PUT 到 WebDAV（.dev 的 WEBDAV_*），保留最近 7 份
//
// 用法：
//   node scripts/backup-supabase.mjs                 # 全量备份（表+附件）+ WebDAV 外发
//   node scripts/backup-supabase.mjs --no-storage    # 只备表（快）
//   node scripts/backup-supabase.mjs --no-webdav     # 不外发
//   node scripts/backup-supabase.mjs --restore data/backups/supabase/<目录> [--yes]
//                                                    # 从快照恢复云端业务表（谨慎！附件文件不自动恢复）
import fs from 'node:fs'
import path from 'node:path'
import crypto from 'node:crypto'
import { fileURLToPath } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const BACKUP_ROOT = path.join(ROOT, 'data', 'backups', 'supabase')

// ---- .dev 配置 ----
const dev = {}
const devText = fs.existsSync(path.join(ROOT, '.dev'))
  ? fs.readFileSync(path.join(ROOT, '.dev'), 'utf8')
  : ''
for (const line of devText.split(/\r?\n/)) {
  const m = line.match(/^\s*([A-Z_]+)=(.*)\s*$/)
  if (m) dev[m[1]] = m[2].trim()
}
const TOKEN = process.env.SUPABASE_ACCESS_TOKEN || dev.SUPABASE_ACCESS_TOKEN || ''
const SUPABASE_URL = (dev.SUPABASE_URL || '').replace(/\/+$/, '')
const REF = (SUPABASE_URL.match(/https:\/\/([^.]+)\.supabase\.co/) || [])[1]
if (!TOKEN || !REF) {
  console.error('缺少 SUPABASE_ACCESS_TOKEN / SUPABASE_URL（环境变量或 .dev）')
  process.exit(1)
}
const API = 'https://api.supabase.com'

// 需备份的业务表（与 backup_supabase.py 保持一致 + attachments_meta）
const BUSINESS_TABLES = [
  'screw_spec', 'punch_info', 'punch_in', 'punch_out', 'punch_screw_rel', 'punch_stock',
  'die_info', 'die_in', 'die_out', 'die_screw_rel', 'die_stock',
  'belt_info', 'belt_in', 'belt_usage', 'belt_stock',
  'main_mold_info', 'main_mold_in', 'main_mold_usage', 'main_mold_wire_rel', 'main_mold_stock',
  'scissor_info', 'scissor_in', 'scissor_usage', 'scissor_wire_rel', 'scissor_stock',
  'upper_punch_info', 'upper_punch_in', 'upper_punch_usage', 'upper_punch_wire_rel', 'upper_punch_stock',
  'agent_chat_messages', 'agent_knowledge', 'agent_memory',
  'recent_orders', 'attachments_meta',
]

async function call(sql) {
  const r = await fetch(`${API}/v1/projects/${REF}/database/query`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${TOKEN}`,
      'Content-Type': 'application/json',
      'User-Agent': 'Mozilla/5.0',
    },
    body: JSON.stringify({ query: sql }),
  })
  if (!r.ok) {
    throw new Error(`SQL ERROR ${r.status}: ${(await r.text()).slice(0, 500)}`)
  }
  return r.json()
}

// legacy service_role JWT（新格式 sb_secret_ 不能作 Storage Bearer，见 publish-update.ps1 同款处理）
let svcKey = ''
async function ensureServiceKey() {
  if (svcKey) return svcKey
  const r = await fetch(`${API}/v1/projects/${REF}/api-keys`, {
    headers: { Authorization: `Bearer ${TOKEN}` },
  })
  const keys = await r.json()
  svcKey = keys.find((k) => k.type === 'legacy' && k.name === 'service_role')?.api_key || ''
  if (!svcKey) throw new Error('未找到 legacy service_role key')
  return svcKey
}

async function sqlSelectPage(table) {
  const all = []
  const PAGE = 1000
  for (let offset = 0; offset < 200000; offset += PAGE) {
    const rows = await call(
      `SELECT * FROM public.${quoteIdent(table)} ORDER BY 1 OFFSET ${offset} LIMIT ${PAGE}`,
    )
    all.push(...rows)
    if (rows.length < PAGE) break
  }
  return all
}

function quoteIdent(name) {
  return '"' + String(name).replace(/"/g, '""') + '"'
}

function sha256(text) {
  return crypto.createHash('sha256').update(text, 'utf8').digest('hex')
}

// ---- Storage 附件备份 ----
async function backupStorage(outDir) {
  const key = await ensureServiceKey()
  const base = `${SUPABASE_URL}/storage/v1`
  const headers = { Authorization: `Bearer ${key}` }
  // 递归 BFS 列出全部对象（桶按 {screwSpecId}/{attachmentId} 子目录组织，顶层列出的是目录前缀）
  const objects = []
  const queue = ['']
  while (queue.length) {
    const prefix = queue.shift()
    for (let offset = 0; offset < 100000; offset += 1000) {
      const r = await fetch(`${base}/object/list/mold-attachments`, {
        method: 'POST',
        headers: { ...headers, 'Content-Type': 'application/json' },
        body: JSON.stringify({ prefix, limit: 1000, offset, sortBy: { column: 'name', order: 'asc' } }),
      })
      if (!r.ok) throw new Error(`列出附件对象失败 HTTP ${r.status}: ${(await r.text()).slice(0, 200)}`)
      const page = await r.json()
      for (const obj of page) {
        if (obj.id === null) queue.push(obj.name + '/')
        // 注意：带 prefix 查询时返回的 name 不含 prefix，完整路径 = prefix + name
        else objects.push({ path: prefix + obj.name })
      }
      if (page.length < 1000) break
    }
  }
  const attDir = path.join(outDir, 'attachments')
  fs.mkdirSync(attDir, { recursive: true })
  let ok = 0
  const failed = []
  for (const obj of objects) {
    const name = obj.path
    if (!name) continue
    try {
      const r = await fetch(
        `${base}/object/authenticated/mold-attachments/${name.split('/').map(encodeURIComponent).join('/')}`,
        { headers },
      )
      if (r.ok) {
        // 本地保存时把 / 换成 __，保持单层目录（恢复时替换回来）
        fs.writeFileSync(path.join(attDir, name.replaceAll('/', '__')), Buffer.from(await r.arrayBuffer()))
        ok++
      } else {
        failed.push(`${name}: HTTP ${r.status}`)
      }
    } catch (e) {
      failed.push(`${name}: ${e.message}`)
    }
  }
  return { total: objects.length, ok, failed }
}

function webdavClient() {
  const url = (dev.WEBDAV_URL || '').replace(/\/+$/, '')
  const base = url + (dev.WEBDAV_REMOTE_PATH || '').replace(/\/+$/, '')
  const auth = 'Basic ' + Buffer.from(`${dev.WEBDAV_USERNAME}:${dev.WEBDAV_PASSWORD}`).toString('base64')
  const base64 = (s) => Buffer.from(s).toString('base64')
  return {
    async put(relPath, buf) {
      // 逐级建目录（已存在时 MKCOL 报 405，忽略）
      const parts = relPath.split('/')
      for (let i = 1; i < parts.length; i++) {
        const dir = base + '/' + parts.slice(0, i).map(encodeURIComponent).join('/')
        await fetch(dir, { method: 'MKCOL', headers: { Authorization: auth } }).catch(() => {})
      }
      const target = base + '/' + parts.map(encodeURIComponent).join('/')
      const r = await fetch(target, {
        method: 'PUT',
        headers: { Authorization: auth, 'Content-Type': 'application/octet-stream' },
        body: buf,
      })
      if (!r.ok && r.status !== 201 && r.status !== 204) {
        throw new Error(`WebDAV PUT ${relPath} HTTP ${r.status}`)
      }
    },
    async list(relDir) {
      const r = await fetch(base + '/' + relDir + '/', {
        method: 'PROPFIND',
        headers: { Authorization: auth, Depth: '1' },
      }).catch(() => null)
      if (!r || !r.ok) return []
      const xml = await r.text()
      // 从 multistat 提取紧邻目录本身之下的子目录名
      const out = []
      const re = /<D?:?href>([^<]+)<\/D?:?href>/gi
      let m
      const prefixEnc = base64(encodeURIComponent(''))
      while ((m = re.exec(xml))) {
        const href = decodeURIComponent(m[1])
        const seg = href.replace(/\/+$/, '').split('/').pop()
        if (seg && seg !== relDir) out.push(seg)
      }
      return out
    },
    async delete(relPath) {
      await fetch(base + '/' + relPath.split('/').map(encodeURIComponent).join('/'), {
        method: 'DELETE',
        headers: { Authorization: auth },
      }).catch(() => {})
    },
  }
}

function walkFiles(dir, prefix = '') {
  const out = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? `${prefix}/${entry.name}` : entry.name
    if (entry.isDirectory()) out.push(...walkFiles(path.join(dir, entry.name), rel))
    else out.push([rel, path.join(dir, entry.name)])
  }
  return out
}

async function uploadToWebdav(stamp, outDir, keepRemote = 7) {
  try {
    const wd = webdavClient()
    const files = walkFiles(outDir, stamp)
    let done = 0
    for (const [rel, abs] of files) {
      await wd.put(rel, fs.readFileSync(abs))
      done++
    }
    console.log(`  WebDAV 外发完成：${done} 个文件`)
    // 清理远端旧快照（保留最近 keepRemote 份）
    const remoteDirs = (await wd.list('')).filter((d) => /^\d{8}_\d{6}$/.test(d)).sort()
    for (const old of remoteDirs.slice(0, Math.max(0, remoteDirs.length - keepRemote))) {
      // WebDAV 递归删目录无统一方法，逐文件删后删目录（尽力而为）
      const subs = walkFiles(outDir, old).length // 未知远端结构，仅删目录本体
      void subs
      await wd.delete(old + '/')
    }
  } catch (e) {
    console.warn(`  WebDAV 外发失败（本地快照不受影响）: ${e.message}`)
  }
}

async function backupAll({ withStorage = true, withWebdav = true, keep = 30 } = {}) {
  const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 15)
  const outDir = path.join(BACKUP_ROOT, stamp)
  fs.mkdirSync(outDir, { recursive: true })
  const manifest = { created_at: stamp, ref: REF, tables: {}, total_rows: 0, sha256: {}, columns: {} }
  for (const table of BUSINESS_TABLES) {
    const rows = await sqlSelectPage(table)
    const text = JSON.stringify(rows)
    fs.writeFileSync(path.join(outDir, `${table}.json`), text)
    manifest.tables[table] = rows.length
    manifest.total_rows += rows.length
    manifest.sha256[table] = sha256(text)
    const cols = []
    for (const row of rows) for (const k of Object.keys(row)) if (!cols.includes(k)) cols.push(k)
    manifest.columns[table] = cols
    console.log(`  ${table.padEnd(26)} ${String(rows.length).padStart(6)} 行`)
  }
  if (withStorage) {
    try {
      const s = await backupStorage(outDir)
      manifest.attachments = { total: s.total, ok: s.ok, failed: s.failed }
      console.log(`  附件文件：${s.ok}/${s.total}${s.failed.length ? `（失败 ${s.failed.length}）` : ''}`)
      if (s.failed.length) manifest.attachments.failed_items = s.failed.slice(0, 50)
    } catch (e) {
      console.warn(`  附件备份失败（表快照不受影响）: ${e.message}`)
      manifest.attachments = { error: e.message }
    }
  }
  fs.writeFileSync(path.join(outDir, 'manifest.json'), JSON.stringify(manifest, null, 2))
  console.log(`已备份: ${outDir}（${Object.keys(manifest.tables).length} 表 ${manifest.total_rows} 行）`)

  // 本地保留 keep 份
  const dirs = fs
    .readdirSync(BACKUP_ROOT)
    .filter((d) => /^\d{8}_\d{6}$/.test(d) && d !== stamp)
    .sort()
  for (const old of dirs.slice(0, Math.max(0, dirs.length - (keep - 1)))) {
    fs.rmSync(path.join(BACKUP_ROOT, old), { recursive: true, force: true })
    console.log(`清理本地旧快照: ${old}`)
  }
  if (withWebdav) await uploadToWebdav(stamp, outDir)
}

// ---- 恢复（业务表；附件文件不自动恢复，人工拷回 Storage 或重传） ----
function quoteLiteral(v) {
  if (v === null || v === undefined) return 'NULL'
  if (typeof v === 'boolean') return v ? 'TRUE' : 'FALSE'
  if (typeof v === 'number') return String(v)
  const text = typeof v === 'string' ? v : JSON.stringify(v)
  return `'${text.replace(/'/g, "''")}'`
}

async function restore(snapshotDir, assumeYes = false) {
  const manifest = JSON.parse(fs.readFileSync(path.join(snapshotDir, 'manifest.json'), 'utf8'))
  const blocks = []
  let total = 0
  for (const table of BUSINESS_TABLES) {
    const file = path.join(snapshotDir, `${table}.json`)
    if (!fs.existsSync(file)) continue
    const rows = JSON.parse(fs.readFileSync(file, 'utf8'))
    const actual = sha256(JSON.stringify(rows))
    const expect = manifest.sha256?.[table]
    if (expect && expect !== actual) {
      throw new Error(`${table}: SHA256 校验失败，快照可能损坏`)
    }
    total += rows.length
    if (!rows.length) {
      blocks.push(`DELETE FROM public.${quoteIdent(table)};`)
      continue
    }
    const cols = []
    for (const row of rows) for (const k of Object.keys(row)) if (!cols.includes(k)) cols.push(k)
    const vals = rows.map((row) => '(' + cols.map((c) => quoteLiteral(row[c] ?? null)).join(',') + ')')
    blocks.push(
      `DELETE FROM public.${quoteIdent(table)}; INSERT INTO public.${quoteIdent(table)} (${cols
        .map(quoteIdent)
        .join(',')}) VALUES ${vals.join(',')};`,
    )
  }
  console.log(`恢复 ${path.basename(snapshotDir)}：${blocks.length} 表 ${total} 行`)
  if (!assumeYes) {
    process.stdout.write('确认覆盖云端全部业务表？输入 YES 继续: ')
    const answer = await new Promise((res) => process.stdin.once('data', (d) => res(d.toString().trim())))
    if (answer !== 'YES') return console.log('已取消')
  }
  const sql = `DO $$\nBEGIN\n${blocks.join('\n')}\nEXCEPTION WHEN OTHERS THEN RAISE; END $$;`
  await call(sql)
  console.log('恢复完成（事务已提交）。附件文件请从快照 attachments/ 目录人工恢复到 Storage。')
}

// ---- main ----
const args = process.argv.slice(2)
if (args[0] === '--restore') {
  const target = args.find((a, i) => i > 0 && !a.startsWith('--'))
  if (!target) {
    console.error('用法: node scripts/backup-supabase.mjs --restore <快照目录> [--yes]')
    process.exit(1)
  }
  restore(target, args.includes('--yes')).catch((e) => {
    console.error('恢复失败（事务已回滚）:', e.message)
    process.exit(1)
  })
} else {
  backupAll({
    withStorage: !args.includes('--no-storage'),
    withWebdav: !args.includes('--no-webdav'),
    keep: args.includes('--keep') ? Number(args[args.indexOf('--keep') + 1]) || 30 : 30,
  }).catch((e) => {
    console.error('备份失败:', e.message)
    process.exit(1)
  })
}
