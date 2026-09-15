#!/usr/bin/env node
/**
 * 四端版本号单一来源同步器（SSOT）
 * ---------------------------------------------------------------------------
 * 本项目为四端架构，各端版本号**必须恒等**（自 v0.1.7 起的既定契约）：
 *   1) 桌面端       Tauri 2 + Vue 3            src/ + src-tauri/
 *   2) 桌面 Web 端  Vue 3（pc.cy.thefish.icu）  src/（--mode web）+ src-tauri/ 之外的注入点
 *   3) 移动 App     Tauri 2 Android            mobile-web/（前端）+ mobile-web/src-tauri/（壳）
 *   4) 移动 Web 端  Vue 3 PWA（cy.thefish.icu） mobile-web/（--mode web）
 *
 * 权威源（唯一可手改的地方）：**根 package.json 的 `version` 字段**。
 * 其余 9 个定义点全部由本脚本派生写入，禁止手工编辑（否则再次漂移，2026-09-15 即因此
 * 出现「PC 端 0.2.8 vs 移动端 0.2.42」的严重落后）。
 *
 * 用法：
 *   node scripts/sync-version.mjs                # 按根版本号写入全部派生点（幂等）
 *   node scripts/sync-version.mjs --check        # 只校验，不一致列出差异并以退出码 1 结束
 *   node scripts/sync-version.mjs --set 0.2.44   # 设置新的四端统一版本号并同步
 *
 * 注意：**热更 bundle 版本不参与四端统一**。tauri-plugin-hot-update 的水位线规则要求
 * `bundle 版本 严格大于 壳版本`，因此热更号必然高于统一版本号，由
 * scripts/publish-pc-hot-update.ps1 / publish-hot-update.ps1 单独指定。
 * ---------------------------------------------------------------------------
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join, relative } from 'node:path'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')

/** 根 package.json —— 唯一权威源 */
const SSOT = 'package.json'

/**
 * 派生写入点。kind 决定替换策略：
 *  - json    ：替换文件内**首个** `"version": "x.y.z"`（各文件 version 均在最前面，安全）
 *  - cargo   ：仅替换 `[package]` 段内的 version（绝不能碰 [dependencies] 里的 version）
 *  - tsconst ：替换 `export const FALLBACK_VERSION = '...'`
 *  - android ：Android 原生清单（tauri build 会覆写，此处提前对齐，便于版本自查）
 *  - cargolock：Cargo.lock 中**本包自身**的 [[package]] 条目（锁文件里的依赖版本绝不动；
 *              平时由 cargo 编译顺带刷新，但移动端长期不编译就会滞留旧号——纳入契约才能查出来）
 *  - optional：文件不存在时静默跳过（生成物，首次构建前可能没有）
 */
const TARGETS = [
  { kind: 'json', file: 'src-tauri/tauri.conf.json', label: '桌面端壳（Tauri Windows）' },
  { kind: 'cargo', file: 'src-tauri/Cargo.toml', label: '桌面端壳（Cargo）' },
  { kind: 'tsconst', file: 'src/utils/version.ts', label: '桌面 Web 端（浏览器回退常量）' },
  { kind: 'json', file: 'mobile-web/package.json', label: '移动 Web 端 + 移动 App 前端' },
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
    file: 'src-tauri/Cargo.lock',
    pkg: 'mold-management',
    label: '桌面端锁文件（Cargo.lock）',
    optional: true,
  },
  {
    kind: 'cargolock',
    file: 'mobile-web/src-tauri/Cargo.lock',
    pkg: 'mold-mobile',
    label: '移动 App 锁文件（Cargo.lock）',
    optional: true,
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
const setIdx = argv.indexOf('--set')
const newVersion = setIdx >= 0 ? argv[setIdx + 1] : null

if (setIdx >= 0 && (!newVersion || !SEMVER.test(newVersion))) {
  console.error(`[version] --set 需要合法 semver（如 0.2.44），收到：${newVersion ?? '(空)'}`)
  process.exit(2)
}

// ------------------------------- 写入权威源 -------------------------------
if (newVersion && !checkOnly) {
  const ssotPath = join(ROOT, SSOT)
  const text = readFileSync(ssotPath, 'utf8')
  const { next, found } = rewrite({ kind: 'json' }, text, newVersion)
  if (!found) {
    console.error(`[version] 无法在 ${SSOT} 定位 version 字段`)
    process.exit(2)
  }
  writeFileSync(ssotPath, next, 'utf8')
  console.log(`[version] 权威源 ${SSOT} → ${newVersion}`)
}

const version = readVersion({ kind: 'json' }, readFileSync(join(ROOT, SSOT), 'utf8'))
if (!version) {
  console.error(`[version] 无法从 ${SSOT} 读取版本号`)
  process.exit(2)
}
if (!SEMVER.test(version)) {
  console.error(`[version] 权威源版本号「${version}」不是 x.y.z 形式（Android/tarball 均依赖此格式）`)
  process.exit(2)
}

// ------------------------------- 校验 / 同步 -------------------------------
const drifted = []
const changed = []
const skipped = []

for (const target of TARGETS) {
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

const rel = (p) => relative(ROOT, p).replace(/\\/g, '/')

if (checkOnly) {
  if (drifted.length === 0) {
    console.log(`[version] ✅ 四端版本号一致：${version}（共 ${TARGETS.length} 个定义点校验通过）`)
    process.exit(0)
  }
  console.error(`[version] ❌ 四端版本号不一致（权威 ${rel(join(ROOT, SSOT))} = ${version}）：`)
  for (const d of drifted) console.error(`  · ${d}`)
  console.error('[version] 修复：node scripts/sync-version.mjs')
  process.exit(1)
}

console.log(`[version] 四端统一版本号：${version}`)
if (changed.length === 0) {
  console.log('[version] ✅ 所有定义点已一致，无需改动')
} else {
  for (const c of changed) console.log(`  · ${c}`)
  console.log(`[version] 已同步 ${changed.length} 个定义点`)
}
for (const s of skipped) console.log(`  · 跳过 ${s}`)
if (drifted.length > 0) {
  console.error('[version] ⚠️ 以下定义点未能自动同步，请手工处理：')
  for (const d of drifted) console.error(`  · ${d}`)
  process.exit(1)
}
console.log('[version] 提示：热更 bundle 版本需严格大于壳版本，由 publish-*-hot-update.ps1 单独指定（不参与四端统一）。')
