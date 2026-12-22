#!/usr/bin/env node
/**
 * 版本号序列规则验证（离线，不碰真实仓库里的版本号）
 * ---------------------------------------------------------------------------
 * 在临时目录里搭一棵最小化的四端定义点副本，用真实脚本跑「发布」动作，逐条验证
 * 2026-09-17 定稿的规则：
 *
 *   1) 发布移动端（桌面 0.3.99 / 移动 0.3.98）→ 移动 0.3.100，桌面仍 0.3.99
 *   2) 接着发布桌面端 → 桌面 0.3.101，移动仍 0.3.100
 *   3) 只发布桌面端（桌面 0.3.99 / 移动 0.3.98）→ 桌面 0.3.100，移动仍 0.3.98
 *   4) 两端同时发布（都 0.3.99）→ 两端都是 0.3.100（共用一个新号）
 *   5) 发布前硬校验：要发布的那一端不是全局最新号时必须拦下（exit 1）
 *   6) 显式 --set 一个已用过的号必须被拒（除非 --force）
 *   7) 各端组内定义点同步：Cargo.lock 里**别人的**条目、Cargo.toml 的依赖版本绝不能被改动
 *
 * 运行：npm run verify:version
 * ---------------------------------------------------------------------------
 */
import { execFileSync } from 'node:child_process'
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, cpSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { dirname } from 'node:path'

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..')
const SCRIPT_SRC = join(REPO, 'scripts', 'sync-version.mjs')

let pass = 0
const failures = []
function check(name, cond, extra = '') {
  if (cond) {
    pass++
    console.log(`  ✅ ${name}`)
  } else {
    failures.push(`${name}${extra ? ` —— ${extra}` : ''}`)
    console.log(`  ❌ ${name}${extra ? ` —— ${extra}` : ''}`)
  }
}

/** 生成一棵最小四端定义点的副本树，desktop / mobile 各给一个版本号 */
function makeTree(desktop, mobile) {
  const root = mkdtempSync(join(tmpdir(), 'ver-seq-'))
  const w = (p, text) => {
    mkdirSync(dirname(join(root, p)), { recursive: true })
    writeFileSync(join(root, p), text, 'utf8')
  }

  w('package.json', `{\n  "name": "mold-management",\n  "private": true,\n  "version": "${desktop}",\n  "type": "module"\n}\n`)
  w('src-tauri/tauri.conf.json', `{\n  "$schema": "x",\n  "productName": "mold",\n  "version": "${desktop}",\n  "identifier": "com.mold"\n}\n`)
  w(
    'src-tauri/Cargo.toml',
    `[package]\nname = "mold-management"\nversion = "${desktop}"\nedition = "2021"\n\n[dependencies]\nserde = { version = "1.0.210" }\n`,
  )
  w(
    'src-tauri/Cargo.lock',
    `version = 3\n\n[[package]]\nname = "serde"\nversion = "1.0.210"\n\n[[package]]\nname = "mold-management"\nversion = "${desktop}"\ndependencies = [\n "serde",\n]\n`,
  )
  w('src/utils/version.ts', `export const FALLBACK_VERSION = '${desktop}'\n`)

  w('mobile-web/package.json', `{\n  "name": "mold-mobile-web",\n  "private": true,\n  "version": "${mobile}",\n  "type": "module"\n}\n`)
  w('mobile-web/src-tauri/tauri.conf.json', `{\n  "$schema": "x",\n  "productName": "mold-mobile",\n  "version": "${mobile}",\n  "identifier": "com.mold.mobile"\n}\n`)
  w(
    'mobile-web/src-tauri/Cargo.toml',
    `[package]\nname = "mold-mobile"\nversion = "${mobile}"\nedition = "2021"\n\n[dependencies]\nserde = { version = "1.0.210" }\n`,
  )
  w(
    'mobile-web/src-tauri/Cargo.lock',
    `version = 3\n\n[[package]]\nname = "serde"\nversion = "1.0.210"\n\n[[package]]\nname = "mold-mobile"\nversion = "${mobile}"\ndependencies = [\n "serde",\n]\n`,
  )
  w(
    'mobile-web/src-tauri/gen/android/app/tauri.properties',
    `tauri.android.versionName=${mobile}\ntauri.android.versionCode=${androidCode(mobile)}\n`,
  )

  // 真实脚本原样拷进去，ROOT 由脚本自身位置推导
  mkdirSync(join(root, 'scripts'), { recursive: true })
  cpSync(SCRIPT_SRC, join(root, 'scripts', 'sync-version.mjs'))

  return root
}

function androidCode(v) {
  const [, minor, patch] = v.split('.').map(Number)
  return minor * 1000 + patch
}

/** 运行副本里的脚本，返回 { code, out } */
function run(root, args) {
  try {
    const out = execFileSync(process.execPath, [join(root, 'scripts', 'sync-version.mjs'), ...args], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    return { code: 0, out }
  } catch (e) {
    return { code: e.status ?? -1, out: `${e.stdout ?? ''}${e.stderr ?? ''}` }
  }
}

const ver = (root, rel) => {
  const t = readFileSync(join(root, rel), 'utf8')
  if (rel.endsWith('tauri.properties')) return /versionName=(\S+)/.exec(t)?.[1]
  if (rel.endsWith('Cargo.toml')) return /^\[package\][\s\S]*?^version = "([^"]+)"/m.exec(t)?.[1]
  if (rel.endsWith('Cargo.lock')) return /\[\[package\]\]\r?\nname = "(mold-management|mold-mobile)"\r?\nversion = "([^"]+)"/.exec(t)?.[2]
  if (rel.endsWith('.ts')) return /FALLBACK_VERSION = '([^']+)'/.exec(t)?.[1]
  return /"version"\s*:\s*"([^"]+)"/.exec(t)?.[1]
}

const DESKTOP_POINTS = ['package.json', 'src-tauri/tauri.conf.json', 'src-tauri/Cargo.toml', 'src-tauri/Cargo.lock', 'src/utils/version.ts']
const MOBILE_POINTS = [
  'mobile-web/package.json',
  'mobile-web/src-tauri/tauri.conf.json',
  'mobile-web/src-tauri/Cargo.toml',
  'mobile-web/src-tauri/Cargo.lock',
  'mobile-web/src-tauri/gen/android/app/tauri.properties',
]

/** 断言「某一端全部定义点 = 期望号，且另一端 = 另一期望号」 */
function expectEnds(label, root, desktopVer, mobileVer) {
  for (const p of DESKTOP_POINTS) check(`${label} · 桌面端 ${p} = ${desktopVer}`, ver(root, p) === desktopVer, `实际 ${ver(root, p)}`)
  for (const p of MOBILE_POINTS) check(`${label} · 移动端 ${p} = ${mobileVer}`, ver(root, p) === mobileVer, `实际 ${ver(root, p)}`)
}

const trees = []
function scenario(name, desktop, mobile, fn) {
  console.log(`\n── 场景：${name}（桌面 ${desktop} / 移动 ${mobile}）`)
  const root = makeTree(desktop, mobile)
  trees.push(root)
  fn(root)
}

try {
  scenario('发布移动端（全局最新 + 1）', '0.3.99', '0.3.98', (root) => {
    const r = run(root, ['--bump', '--group', 'mobile'])
    check('bump 退出码 0', r.code === 0, `code=${r.code}\n${r.out}`)
    expectEnds('发布移动端后', root, '0.3.99', '0.3.100')
    check('Android versionCode 同步为 3100', /versionCode=3100/.test(readFileSync(join(root, 'mobile-web/src-tauri/gen/android/app/tauri.properties'), 'utf8')))

    scenario('随后发布桌面端（继续 +1，不回头）', '0.3.99', '0.3.98', (r2) => {
      run(r2, ['--bump', '--group', 'mobile']) // 移动 0.3.100
      const r3 = run(r2, ['--bump', '--group', 'desktop'])
      check('bump 退出码 0', r3.code === 0, `code=${r3.code}\n${r3.out}`)
      expectEnds('发布桌面端后', r2, '0.3.101', '0.3.100')
      check('check 通过（两端各自自洽）', run(r2, ['--check']).code === 0)
      check(
        'require-latest 移动端被拒（它已不是全局最新）',
        run(r2, ['--require-latest', '--group', 'mobile']).code === 1,
      )
      check('require-latest 桌面端通过', run(r2, ['--require-latest', '--group', 'desktop']).code === 0)
      // 桌面已是 0.3.101，把它 --set 回落成已用过的 0.3.100 → 必须被拒（防撞号）
      check('--set 回落到已用过的 0.3.100 被拒', run(r2, ['--set', '0.3.100', '--group', 'desktop']).code === 1)
      check(
        '--set 与现值相同的幂等调用放行',
        run(r2, ['--set', '0.3.100', '--group', 'mobile']).code === 0,
      )
      check('--set 回退加 --force 放行', run(r2, ['--set', '0.3.90', '--group', 'mobile', '--force']).code === 0)
    })
  })

  scenario('只发布桌面端，另一端保持原号', '0.3.99', '0.3.98', (root) => {
    const r = run(root, ['--bump']) // 默认桌面组
    check('bump 退出码 0', r.code === 0, `code=${r.code}\n${r.out}`)
    expectEnds('发布桌面端后', root, '0.3.100', '0.3.98')
    check('require-latest 桌面端通过', run(root, ['--require-latest', '--group', 'desktop']).code === 0)
    check('require-latest 移动端被拒（号已被桌面用掉）', run(root, ['--require-latest', '--group', 'mobile']).code === 1)
  })

  scenario('两端同时发布，共用一个新号', '0.3.99', '0.3.99', (root) => {
    const r = run(root, ['--bump', '--group', 'all'])
    check('bump 退出码 0', r.code === 0, `code=${r.code}\n${r.out}`)
    expectEnds('同时发布后', root, '0.3.100', '0.3.100')
    check('check 通过', run(root, ['--check']).code === 0)
  })

  scenario('依赖版本绝不被误改', '0.2.44', '0.2.44', (root) => {
    run(root, ['--bump', '--group', 'desktop'])
    const ts = readFileSync(join(root, 'src-tauri/Cargo.toml'), 'utf8')
    const lock = readFileSync(join(root, 'src-tauri/Cargo.lock'), 'utf8')
    check('Cargo.toml 依赖 serde 版本未变', /serde = \{ version = "1\.0\.210" \}/.test(ts))
    check('Cargo.lock 里 serde 条目未变', /name = "serde"\r?\nversion = "1\.0\.210"/.test(lock))
    check('Cargo.lock 里本包条目已升为 0.2.45', /name = "mold-management"\r?\nversion = "0\.2\.45"/.test(lock))
  })

  scenario('手工把某端改花后 sync 修复（不改号）', '0.2.44', '0.2.44', (root) => {
    writeFileSync(join(root, 'src-tauri/Cargo.toml'), readFileSync(join(root, 'src-tauri/Cargo.toml'), 'utf8').replace('0.2.44', '0.2.40'))
    check('check 能查出组内漂移', run(root, ['--check']).code === 1)
    const r = run(root, [])
    check('sync 退出码 0', r.code === 0, `code=${r.code}\n${r.out}`)
    expectEnds('修复后', root, '0.2.44', '0.2.44')
    check('check 通过', run(root, ['--check']).code === 0)
  })
} finally {
  for (const t of trees) {
    try {
      rmSync(t, { recursive: true, force: true })
    } catch {
      /* 临时目录清不掉不影响结论 */
    }
  }
}

console.log(`\n[verify:version] ${pass} 项通过，${failures.length} 项失败`)
if (failures.length > 0) {
  for (const f of failures) console.log(`  · ${f}`)
  process.exit(1)
}
console.log('[verify:version] ✅ 版本号序列规则符合预期')
