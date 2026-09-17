#!/usr/bin/env node
/**
 * 版本号同步器（分组 SSOT）
 * ---------------------------------------------------------------------------
 * 本项目为四端架构：
 *   1) 桌面端       Tauri 2 + Vue 3            src/ + src-tauri/
 *   2) 桌面 Web 端  Vue 3（pc.cy.thefish.icu）  src/（--mode web）
 *   3) 移动 App     Tauri 2 Android            mobile-web/（前端）+ mobile-web/src-tauri/（壳）
 *   4) 移动 Web 端  Vue 3 PWA（cy.thefish.icu） mobile-web/（--mode web）
 *
 * **分组独立版本号（2026-09-17 起的规则）**
 *   - desktop 组 = 桌面端 + 桌面 Web 端，权威源 = 根 `package.json`
 *   - mobile  组 = 移动 App + 移动 Web 端，权威源 = `mobile-web/package.json`
 *
 *   组内所有派生点由本脚本派生写入，**禁止手工编辑**；**组间不要求相等**。
 *
 *   为什么不再「四端恒等」：桌面端与移动端交付方式不同、节奏独立——桌面端改一个按钮
 *   就要重编译 exe 再走更新通道，移动端要打 APK 才能变更。为「凑齐版本号」把没改动的
 *   那一端一起升号（甚至一起打包）是没有意义的。**版本号语义 = 该端上一次实际交付的版本**；
 *   没有功能变化就不升号、不打包。
 *   （历史：桌面端 0.2.44 交付云端模板删除时，移动端无改动 → 移动端保持 0.2.43。）
 *
 * 用法：
 *   node scripts/sync-version.mjs                       # 两组各自按本组权威源同步（幂等）
 *   node scripts/sync-version.mjs --check                # 只校验两组组内一致性，不一致 exit 1
 *   node scripts/sync-version.mjs --set 0.2.45           # 只升 **desktop 组**（默认；移动端不动）
 *   node scripts/sync-version.mjs --set 0.2.45 --group mobile   # 只升移动端
 *   node scripts/sync-version.mjs --set 0.2.45 --group all      # 两组同时升
 *   （`--check` 默认查全部组；`--check --group desktop` 只查桌面组，用于桌面构建门禁）
 *
 * 注意：**热更 bundle 版本不参与本脚本**。tauri-plugin-hot-update 的水位线规则要求
 * `bundle 版本 严格大于 壳版本`，因此热更号必然高于所属端版本号，由
 * scripts/publish-pc-hot-update.ps1 / publish-hot-update.ps1 单独指定。
 * ---------------------------------------------------------------------------
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join, relative } from 'node:path'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')

/**
 * 端组定义。每组的 `ssot` 是该组唯一可手改的权威源，`targets` 全部由脚本派生。
 *
 * kind 决定替换策略：
 *  - json    ：替换文件内**首个** `"version": "x.y.z"`（各文件 version 均在最前面，安全）
 *  - cargo   ：仅替换 `[package]` 段内的 version（绝不能碰 [dependencies] 里的 version）
 *  - tsconst ：替换 `export const FALLBACK_VERSION = '...'`
 *  - android ：Android 原生清单（tauri build 会覆写，此处提前对齐，便于版本自查）
 *  - cargolock：Cargo.lock 中**本包自身**的 [[package]] 条目（锁文件里的依赖版本绝不动；
 *              平时由 cargo 编译顺带刷新，但移动端长期不编译就会滞留旧号——纳入契约才能查出来）
 *  - optional：文件不存在时静默跳过（生成物，首次构建前可能没有）
 */
const GROUPS = [
  {
    id: 'desktop',
    label: '桌面端 + 桌面 Web 端',
    ssot: 'package.json',
    targets: [
      { kind: 'json', file: 'src-tauri/tauri.conf.json', label: '桌面端壳（Tauri Windows）' },
      { kind: 'cargo', file: 'src-tauri/Cargo.toml', label: '桌面端壳（Cargo）' },
      { kind: 'tsconst', file: 'src/utils/version.ts', label: '桌面 Web 端（浏览器回退常量）' },
      {
        kind: 'cargolock',
        file: 'src-tauri/Cargo.lock',
        pkg: 'mold-management',
        label: '桌面端锁文件（Cargo.lock）',
        optional: true,
      },
    ],
  },
  {
    id: 'mobile',
    label: '移动 App + 移动 Web 端',
    ssot: 'mobile-web/package.json',
    targets: [
      { kind: 'json', file: 'mobile-web/src-tauri/tauri.conf.json', label: '移动 App 壳（Tauri Android）' },
      { kind: 'cargo', file: 'mobile-web/src-tauri/Cargo.toml', label: '移动 App 壳（Cargo）' },
      {
        kind: 'android',
        file: 'mobile-web/src-tauri/gen/android/app/tauri.properties',
        label: '移动 App（Android 原生清单）',
        optional: true,
      },
      {
        kind: 'cargolock',
        file: 'mobile-web/src-tauri/Cargo.lock',
        pkg: 'mold-mobile',
        label: '移动 App 锁文件（Cargo.lock）',
        optional: true,
      },
    ],
  },
]

const SEMVER = /^\d+\.\d+\.\d+$/

/** Android versionCode：minor*1000 + patch（0.2.43 → 2043），与既有 tauri 生成规则一致 */
function androidVersionCode(v) {
  const [, minor, patch] = v.split('.').map(Number)
  return minor * 1000 + patch
}

/**
 * 依 kind 在文件文本中定位并替换版本号，返回 { next, found }。
 * 全部采用文本级替换而非 JSON.parse→stringify，以保留原文件键序、缩进与空行。
 */
function rewrite(target, text, version) {
  switch (target.kind) {
    case 'json': {
      const re = /("version"\s*:\s*")([^"]*)(")/
      if (!re.test(text)) return { next: text, found: false }
      return { next: text.replace(re, `$1${version}$3`), found: true }
    }
    case 'cargo': {
      // 锚定 [package] 段：从 [package] 行起，到下一个以 [ 开头的段头（或文件尾）为止
      const m = /^\[package\][^\n]*\n([\s\S]*?)(?=^\[|\Z)/m.exec(text)
      if (!m) return { next: text, found: false }
      const body = m[1]
      const re = /^version\s*=\s*"[^"]*"/m
      if (!re.test(body)) return { next: text, found: false }
      const nextBody = body.replace(re, `version = "${version}"`)
      return { next: text.replace(body, nextBody), found: true }
    }
    case 'tsconst': {
      const re = /(export const FALLBACK_VERSION = ')([^']*)(')/
      if (!re.test(text)) return { next: text, found: false }
      return { next: text.replace(re, `$1${version}$3`), found: true }
    }
    case 'android': {
      const reName = /(tauri\.android\.versionName=)(\S*)/
      const reCode = /(tauri\.android\.versionCode=)(\d*)/
      if (!reName.test(text) || !reCode.test(text)) return { next: text, found: false }
      return {
        next: text.replace(reName, `$1${version}`).replace(reCode, `$1${androidVersionCode(version)}`),
        found: true,
      }
    }
    case 'cargolock': {
      const re = cargolockRe(target.pkg)
      if (!re.test(text)) return { next: text, found: false }
      return { next: text.replace(re, `$1${version}$3`), found: true }
    }
    default:
      return { next: text, found: false }
  }
}

/** 匹配 Cargo.lock 中本包自身的 [[package]] 条目（只认 name 精确相等的那一条） */
function cargolockRe(pkg) {
  return new RegExp(`(\\[\\[package\\]\\]\\r?\\nname = "${pkg}"\\r?\\nversion = ")([^"]*)(")`)
}

function readVersion(target, text) {
  if (target.kind === 'android') {
    const m = /tauri\.android\.versionName=(\S*)/.exec(text)
    return m ? m[1] : null
  }
  if (target.kind === 'cargo') {
    const m = /^\[package\][^\n]*\n([\s\S]*?)(?=^\[|\Z)/m.exec(text)
    if (!m) return null
    const v = /^version\s*=\s*"([^"]*)"/m.exec(m[1])
    return v ? v[1] : null
  }
  if (target.kind === 'tsconst') {
    const m = /export const FALLBACK_VERSION = '([^']*)'/.exec(text)
    return m ? m[1] : null
  }
  if (target.kind === 'cargolock') {
    const m = cargolockRe(target.pkg).exec(text)
    return m ? m[2] : null
  }
  const m = /"version"\s*:\s*"([^"]*)"/.exec(text)
  return m ? m[1] : null
}

// ------------------------------- 入参解析 -------------------------------
const argv = process.argv.slice(2)
const checkOnly = argv.includes('--check')

/** 取 `flag` 之后的第一个「非 -- 开头」参数作为其值（允许 --set 与 --group 任意先后） */
function valueOf(flag) {
  const i = argv.indexOf(flag)
  if (i < 0) return null
  for (let j = i + 1; j < argv.length; j++) {
    if (!argv[j].startsWith('--')) return argv[j]
  }
  return null
}

const newVersion = valueOf('--set')
const groupIdx = argv.indexOf('--group')
// 默认组：**升号默认只动 desktop 组**（避免「顺手」把没改动的那端一起升号/打包）；
// 而 `--check` 是只读的，默认查全部组更有用。
const defaultGroup = argv.includes('--set') && !checkOnly ? 'desktop' : 'all'
const groupArg = groupIdx >= 0 ? (valueOf('--group') ?? '') : defaultGroup

if (argv.includes('--set') && (!newVersion || !SEMVER.test(newVersion))) {
  console.error(`[version] --set 需要合法 semver（如 0.2.45），收到：${newVersion ?? '(空)'}`)
  process.exit(2)
}

const known = GROUPS.map((g) => g.id)
if (groupArg !== 'all' && !known.includes(groupArg)) {
  console.error(`[version] --group 只能是 ${known.join(' | ')} | all，收到：${groupArg || '(空)'}`)
  process.exit(2)
}

const selected = groupArg === 'all' ? GROUPS : GROUPS.filter((g) => g.id === groupArg)

const rel = (p) => relative(ROOT, p).replace(/\\/g, '/')

// ------------------------------- 逐组处理 -------------------------------
const summary = []
let anyProblem = false

for (const group of selected) {
  const ssotAbs = join(ROOT, group.ssot)
  const drifted = []
  const changed = []
  const skipped = []

  if (!existsSync(ssotAbs)) {
    console.error(`[version] ❌ ${group.label}：权威源 ${group.ssot} 不存在`)
    anyProblem = true
    summary.push({ group, version: null, changed, drifted: [`${group.ssot} —— 文件缺失`], skipped })
    continue
  }

  // 1) 写入权威源
  if (newVersion && !checkOnly) {
    const text = readFileSync(ssotAbs, 'utf8')
    const { next, found } = rewrite({ kind: 'json' }, text, newVersion)
    if (!found) {
      console.error(`[version] ❌ ${group.label}：无法在 ${group.ssot} 定位 version 字段`)
      anyProblem = true
      continue
    }
    writeFileSync(ssotAbs, next, 'utf8')
    console.log(`[version] ${group.label}：权威源 ${group.ssot} → ${newVersion}`)
  }

  // 2) 读回权威源版本号
  const version = readVersion({ kind: 'json' }, readFileSync(ssotAbs, 'utf8'))
  if (!version) {
    console.error(`[version] ❌ ${group.label}：无法从 ${group.ssot} 读取版本号`)
    anyProblem = true
    continue
  }
  if (!SEMVER.test(version)) {
    console.error(`[version] ❌ ${group.label}：权威源版本号「${version}」不是 x.y.z 形式（Android/tarball 均依赖此格式）`)
    anyProblem = true
    continue
  }

  // 3) 组内派生点校验 / 同步
  for (const target of group.targets) {
    const abs = join(ROOT, target.file)
    if (!existsSync(abs)) {
      if (target.optional) {
        skipped.push(`${target.file}（不存在，跳过）`)
        continue
      }
      drifted.push(`${target.file} —— 文件缺失`)
      continue
    }

    const text = readFileSync(abs, 'utf8')
    const current = readVersion(target, text)

    if (current === version) continue

    if (checkOnly) {
      drifted.push(`${target.file}  ${current ?? '(未找到)'} → 应为 ${version}   [${target.label}]`)
      continue
    }

    const { next, found } = rewrite(target, text, version)
    if (!found) {
      drifted.push(`${target.file} —— 无法定位版本字段（结构与脚本预期不符）`)
      continue
    }
    writeFileSync(abs, next, 'utf8')
    changed.push(`${target.file}  ${current ?? '(未找到)'} → ${version}   [${target.label}]`)
  }

  if (drifted.length > 0) anyProblem = true
  summary.push({ group, version, changed, drifted, skipped })
}

// ------------------------------- 汇总输出 -------------------------------
if (checkOnly) {
  let ok = true
  for (const s of summary) {
    if (!s.version) {
      ok = false
      continue
    }
    if (s.drifted.length === 0) {
      console.log(`[version] ✅ ${s.group.label}：组内一致 = ${s.version}`)
    } else {
      ok = false
      console.error(`[version] ❌ ${s.group.label}（权威 ${s.group.ssot} = ${s.version}）组内不一致：`)
      for (const d of s.drifted) console.error(`  · ${d}`)
    }
  }
  if (ok) process.exit(0)
  console.error(`[version] 修复：node scripts/sync-version.mjs`)
  process.exit(1)
}

console.log('[version] 当前版本号：')
for (const s of summary) {
  console.log(`  · ${s.group.label} = ${s.version ?? '(未知)'}   ← ${s.group.ssot}`)
}
for (const s of summary) {
  if (s.changed.length === 0) {
    console.log(`[version] ✅ ${s.group.label}：组内定义点已一致，无需改动`)
  } else {
    for (const c of s.changed) console.log(`  · ${c}`)
    console.log(`[version] ${s.group.label}：已同步 ${s.changed.length} 个定义点`)
  }
  for (const k of s.skipped) console.log(`  · 跳过 ${k}`)
}
if (groupArg !== 'all') {
  const others = GROUPS.filter((g) => g.id !== groupArg).map((g) => g.label)
  console.log(`[version] 提示：本次只处理「${selected.map((g) => g.label).join('、')}」；未改动：${others.join('、')}（需要请加 --group all）。`)
}
console.log('[version] 提示：热更 bundle 版本需严格大于所属端版本，由 publish-*-hot-update.ps1 单独指定（不参与本脚本）。')

if (anyProblem) {
  console.error('[version] ⚠️ 以下定义点未能自动同步，请手工处理：')
  for (const s of summary) for (const d of s.drifted) console.error(`  · ${d}`)
  process.exit(1)
}
