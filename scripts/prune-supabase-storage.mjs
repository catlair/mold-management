#!/usr/bin/env node
/**
 * 回收 Supabase Storage `mold-updates` 桶里的历史发布产物。
 * ---------------------------------------------------------------------------
 * 背景：四个发布脚本（publish-update / publish-mobile-tauri / publish-hot-update /
 * publish-pc-hot-update）只上传、不回收，历次安装包 / APK / 热更 bundle 永久堆积。
 * 2026-09-15 实测该桶堆到 65 个对象 505MB（附件桶才 17MB），触发 Supabase 空间告警。
 *
 * 保留策略（默认，可用参数覆盖）：
 *   - 桌面安装包       保留最新 2 个
 *   - 安卓 APK         保留最新 2 个
 *   - 移动热更 bundle  保留最新 1 个
 *   - PC 热更 bundle   保留最新 1 个
 *   - 清单类（*.json / *.minisig）全部保留
 *   - **强制保护**：三个线上清单（update.json / tauri-mobile.json /
 *     tauri-hot-update/manifest.json）当前引用的对象 —— 无论数量策略怎么算都不删。
 *
 * 用法：
 *   node scripts/prune-supabase-storage.mjs --dry-run        # 只列出将删清单（推荐先跑）
 *   node scripts/prune-supabase-storage.mjs                  # 执行回收
 *   node scripts/prune-supabase-storage.mjs --keep-setup 3 --keep-apk 2 --keep-hot 1
 * ---------------------------------------------------------------------------
 */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const BUCKET = 'mold-updates'
const BATCH = 10
const UPDATE_BASE = 'https://cy.thefish.icu/updates'

// ---------------------------------------------------------------- 参数与凭据

function parseArgs(argv) {
  const opts = { dryRun: false, keepSetup: 2, keepApk: 2, keepHot: 1, keepPcHot: 1 }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--dry-run') opts.dryRun = true
    else if (a === '--keep-setup') opts.keepSetup = Number(argv[++i])
    else if (a === '--keep-apk') opts.keepApk = Number(argv[++i])
    else if (a === '--keep-hot') opts.keepHot = Number(argv[++i])
    else if (a === '--keep-pc-hot') opts.keepPcHot = Number(argv[++i])
  }
  return opts
}

function readDev(key) {
  try {
    const text = readFileSync(join(ROOT, '.dev'), 'utf8')
    for (const line of text.split(/\r?\n/)) {
      const t = line.trim()
      if (t.startsWith(key + '=')) return t.slice(key.length + 1).trim()
    }
  } catch {
    /* 落到下面统一报错 */
  }
  return ''
}

// ---------------------------------------------------------------- 网络封装

async function sql(query, { url, token }) {
  const res = await fetch(`${url}/database/query`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ query }),
  })
  const text = await res.text()
  if (!res.ok) throw new Error(`SQL 失败 HTTP ${res.status}: ${text.slice(0, 300)}`)
  return text ? JSON.parse(text) : []
}

/** 从线上清单里解析出"当前正在被引用"的对象名，这些绝不删。 */
async function fetchProtectedObjects() {
  const protect = new Set()
  const addFromUrl = (u) => {
    if (!u) return
    const marker = '/updates/'
    const i = u.indexOf(marker)
    if (i >= 0) protect.add(u.slice(i + marker.length))
  }
  const tryJson = async (path) => {
    try {
      const res = await fetch(`${UPDATE_BASE}/${path}`, { headers: { 'User-Agent': 'curl/8.4.0' } })
      if (!res.ok) return null
      return await res.json()
    } catch {
      return null
    }
  }
  const desktop = await tryJson('update.json')
  for (const p of Object.values(desktop?.platforms ?? {})) addFromUrl(p?.url)
  const mobile = await tryJson('tauri-mobile.json')
  addFromUrl(mobile?.apkUrl)
  const hot = await tryJson('tauri-hot-update/manifest.json')
  addFromUrl(hot?.archive?.url)
  return protect
}

async function deleteObjects(names, { url, key }) {
  let ok = 0
  const failed = []
  for (let i = 0; i < names.length; i += BATCH) {
    const chunk = names.slice(i, i + BATCH)
    const res = await fetch(`${url}/storage/v1/object/${BUCKET}`, {
      method: 'DELETE',
      headers: {
        apikey: key,
        Authorization: `Bearer ${key}`,
        'Content-Type': 'application/json',
        'User-Agent': 'curl/8.4.0',
      },
      body: JSON.stringify({ prefixes: chunk }),
    })
    if (res.ok) {
      ok += chunk.length
      console.log(`  批次 ${i + 1}-${i + chunk.length} -> HTTP ${res.status}`)
    } else {
      const t = (await res.text()).slice(0, 300)
      console.log(`  批次 ${i + 1}-${i + chunk.length} -> FAIL HTTP ${res.status} : ${t}`)
      failed.push(...chunk)
    }
  }
  return { ok, failed }
}

// ---------------------------------------------------------------- 主流程

const opts = parseArgs(process.argv.slice(2))
const supabaseUrl = readDev('SUPABASE_URL').replace(/\/+$/, '')
const secretKey = readDev('SUPABASE_SECRET_KEY')
const accessToken = readDev('SUPABASE_ACCESS_TOKEN')
const projectRef = readDev('SUPABASE_PROJECT_REF') || (supabaseUrl.match(/https:\/\/([a-z0-9]+)\.supabase\.co/) ?? [])[1]

if (!supabaseUrl || !secretKey || !accessToken || !projectRef) {
  console.error('[prune] 缺少凭据：需要 .dev 里的 SUPABASE_URL / SUPABASE_SECRET_KEY / SUPABASE_ACCESS_TOKEN')
  process.exit(1)
}

const protect = await fetchProtectedObjects()
if (protect.size === 0) {
  console.warn('[prune] ⚠ 未能从线上清单解析出受保护对象（网络异常？）——为安全起见中止。')
  process.exit(1)
}

const protectList = [...protect].map((n) => `'${n.replace(/'/g, "''")}'`).join(', ')
const query = `
with keep as (
  select name from (
    select name, row_number() over (order by updated_at desc) rn
    from storage.objects where bucket_id='${BUCKET}' and name like 'mold-management-setup-%.exe'
  ) a where rn <= ${opts.keepSetup}
  union
  select name from (
    select name, row_number() over (order by updated_at desc) rn
    from storage.objects where bucket_id='${BUCKET}' and name like '%.apk'
  ) b where rn <= ${opts.keepApk}
  union
  select name from (
    select name, row_number() over (order by updated_at desc) rn
    from storage.objects where bucket_id='${BUCKET}' and name like 'tauri-hot-update/bundle-%'
  ) c where rn <= ${opts.keepHot}
  union
  select name from (
    select name, row_number() over (order by updated_at desc) rn
    from storage.objects where bucket_id='${BUCKET}' and name like 'pc-hot-update/bundle-%'
  ) d where rn <= ${opts.keepPcHot}
  union
  select name from storage.objects
   where bucket_id='${BUCKET}' and (name like '%.json' or name like '%.minisig')
  union
  select unnest(array[${protectList}])
)
select o.name from storage.objects o
 where o.bucket_id='${BUCKET}'
   and o.name not in (select name from keep)
 order by o.name
`

console.log('[prune] 保留策略：安装包 %d 个 / APK %d 个 / 移动热更 %d 个 / PC 热更 %d 个',
  opts.keepSetup, opts.keepApk, opts.keepHot, opts.keepPcHot)
console.log('[prune] 强制保护（线上清单引用）：')
for (const n of protect) console.log('   KEEP ' + n)

const rows = await sql(query, { url: `https://api.supabase.com/v1/projects/${projectRef}`, token: accessToken })
const names = rows.map((r) => r.name)

if (names.length === 0) {
  console.log('\n[prune] ✓ 无需回收，桶内已符合保留策略。')
  process.exit(0)
}

console.log(`\n[prune] 待回收 ${names.length} 个对象：`)
for (const n of names) console.log('   DEL  ' + n)

if (opts.dryRun) {
  console.log('\n[prune] --dry-run：未执行删除。去掉该参数即真正回收。')
  process.exit(0)
}

console.log('\n[prune] 执行删除...')
const { ok, failed } = await deleteObjects(names, { url: supabaseUrl, key: secretKey })
console.log(`\n[prune] 完成：成功 ${ok} 个，失败 ${failed.length} 个`)
if (failed.length) {
  console.log('失败清单：')
  for (const n of failed) console.log('   ' + n)
  process.exit(1)
}
