#!/usr/bin/env node
/**
 * 版本号：全局单序列 + 分端分发
 * ---------------------------------------------------------------------------
 * 四端架构，但**发布单元只有两个**：
 *   桌面端 = 桌面端（Tauri Windows 安装包 / exe）+ 桌面 Web 端（pc.cy.thefish.icu）
 *            —— 同一份 src/ 前端 + src-tauri/ 壳
 *   移动端 = 移动 App（Tauri Android APK）+ 移动 Web 端（cy.thefish.icu）
 *            —— 同一份 mobile-web/ 前端 + mobile-web/src-tauri/ 壳
 *
 * 规则（2026-09-17 主人定稿）：
 *
 *   1) **版本号来自同一个全局递增序列** —— 不是每端各自一条序列，也不是「各端在自己上次的号上 +1」。
 *   2) **发布某端时，该端取「全局最新 + 1」**：
 *        桌面 0.3.99 / 移动 0.3.98  →  发布移动端  →  移动 0.3.100，桌面仍 0.3.99
 *        随后发布桌面端             →  桌面 0.3.101，移动仍 0.3.100
 *   3) **没参与本次发布的端保持原号** —— 所以各端号可以不同，这不是漂移。
 *   4) **多端同时发布则共用同一个新号**：两端都变成 0.3.100。
 *   5) 号只在发布时前进；日常改动不动号，也不因为「另一端号更小」去补号。
 *   6) 「全局最新」= 各端版本号的最大值（最近一次发布消耗掉的那个号）。
 *
 * 由此，`--check` 校验的不是「各端相等」，而是：
 *   · 每一端**组内自洽**（同一端的所有定义点同号）
 *   · 每一端的号都 ≤ 全局最新（全局最新恒等于其中一端的号）
 * 发布脚本另用 `--require-latest` 硬校验：**本次要发布的这一端必须持有全局最新号**，
 * 拦在打包/上传之前，避免把一个已经用掉的旧号再发一次。
 *
 * 用法：
 *   node scripts/sync-version.mjs                                   # 按各端权威源重写其定义点（幂等，不改号）
 *   node scripts/sync-version.mjs --check                           # 校验两端组内自洽（发布前必跑）
 *   node scripts/sync-version.mjs --check --group mobile            # 只查移动端
 *   node scripts/sync-version.mjs --bump                            # 发布桌面端：全局最新 + 1（默认组）
 *   node scripts/sync-version.mjs --bump --group mobile             # 发布移动端
 *   node scripts/sync-version.mjs --bump --group all                # 两端共用同一个新号（同时发布）
 *   node scripts/sync-version.mjs --require-latest --group desktop  # 发布前硬校验（发布脚本内部调用）
 *   node scripts/sync-version.mjs --set 0.3.101 [--group …]         # 手工指定号（一般不用；≤ 全局最新会被拒）
 *   任意模式可加 --dry-run 只看结果不落盘。
 *
 * 注意：**热更 bundle 版本不参与本序列**。tauri-plugin-hot-update 的水位线规则要求
 * `bundle 版本 严格大于 壳版本`，故热更号必然高于所属端版本号，由
 * scripts/publish-pc-hot-update.ps1 / publish-hot-update.ps1 单独指定。
 * ---------------------------------------------------------------------------
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { dirname, join } from 'node:path'

export const SEMVER = /^\d+\.\d+\.\d+$/

/** semver 数值比较：-1 / 0 / 1 */
export function cmpSemver(a, b) {
  const A = a.split('.').map(Number)
  const B = b.split('.').map(Number)
  for (let i = 0; i < 3; i++) {
    if (A[i] !== B[i]) return A[i] < B[i] ? -1 : 1
  }
  return 0
}

/** 序列下一步：全局最新 + 1（patch 进位，0.3.99 → 0.3.100） */
export function nextVersion(latest) {
  const [major, minor, patch] = latest.split('.').map(Number)
  return `${major}.${minor}.${patch + 1}`
}

/** 全局最新 = 各端版本号的最大值（最近一次发布消耗掉的号） */
export function globalLatest(versions) {
  return versions
    .filter((v) => typeof v === 'string' && SEMVER.test(v))
    .reduce((max, v) => (max === null || cmpSemver(v, max) > 0 ? v : max), null)
}

/**
 * 两个发布单元及其定义点。kind 决定替换策略：
 *  - json     ：替换文件内**首个** `"version": "x.y.z"`（各文件 version 均在最前面，安全）
 *  - cargo    ：仅替换 `[package]` 段内的 version（绝不能碰 [dependencies] 里的 version）
 *  - cargolock：Cargo.lock 中**本包自身**的 [[package]] 条目（依赖版本绝不动；移动端长期
 *               不编译时锁文件会滞留旧号，纳入契约才查得出来）
 *  - tsconst  ：替换 `export const FALLBACK_VERSION = '...'`（浏览器回退常量）
 *  - android  ：Android 原生清单（生成物，首次构建前可能不存在）
 * canonical 即该端权威源：一份前端 + 一个壳共享同一个号，改号只写这一处（再由脚本派生到其余点）。
 */
export const ENDS = {
  desktop: {
    label: '桌面端',
    covers: '桌面端（Tauri Windows）+ 桌面 Web 端（pc.cy.thefish.icu）',
    canonical: 'package.json',
    points: [
      { kind: 'json', file: 'package.json', label: '桌面端 + 桌面 Web 端（权威源）' },
      { kind: 'json', file: 'src-tauri/tauri.conf.json', label: '桌面端壳（Tauri Windows）' },
      { kind: 'cargo', file: 'src-tauri/Cargo.toml', label: '桌面端壳（Cargo）' },
      {
        kind: 'cargolock',
        file: 'src-tauri/Cargo.lock',
        pkg: 'mold-management',
        label: '桌面端锁文件（Cargo.lock）',
        optional: true,
      },
      { kind: 'tsconst', file: 'src/utils/version.ts', label: '桌面 Web 端（浏览器回退常量）', optional: true },
    ],
  },
  mobile: {
    label: '移动端',
    covers: '移动 App（Tauri Android APK）+ 移动 Web 端（cy.thefish.icu）',
    canonical: 'mobile-web/package.json',
    points: [
      { kind: 'json', file: 'mobile-web/package.json', label: '移动 App + 移动 Web 端（权威源）' },
      { kind: 'json', file: 'mobile-web/src-tauri/tauri.conf.json', label: '移动 App 壳（Tauri Android）' },
      { kind: 'cargo', file: 'mobile-web/src-tauri/Cargo.toml', label: '移动 App 壳（Cargo）' },
      {
        kind: 'cargolock',
        file: 'mobile-web/src-tauri/Cargo.lock',
        pkg: 'mold-mobile',
        label: '移动 App 锁文件（Cargo.lock）',
        optional: true,
      },
      {
        kind: 'android',
        file: 'mobile-web/src-tauri/gen/android/app/tauri.properties',
        label: '移动 App（Android 原生清单，生成物）',
        optional: true,
      },
    ],
  },
}

export const END_NAMES = Object.keys(ENDS)

/** Android versionCode：minor*1000 + patch（0.2.43 → 2043），与既有 tauri 生成规则一致 */
function androidVersionCode(v) {
  const [, minor, patch] = v.split('.').map(Number)
  return minor * 1000 + patch
}

/** 匹配 Cargo.lock 中本包自身的 [[package]] 条目（只认 name 精确相等的那一条） */
function cargolockRe(pkg) {
  return new RegExp(`(\\[\\[package\\]\\]\\r?\\nname = "${pkg}"\\r?\\nversion = ")([^"]*)(")`)
}

/** 依 kind 在文件文本中定位并替换版本号，返回 { next, found }（文本级替换，保留键序/缩进） */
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
      return { next: text.replace(body, body.replace(re, `version = "${version}"`)), found: true }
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

/** 读取某一端的现状：权威源版本 + 各定义点现值 */
function readEnd(root, name) {
  const end = ENDS[name]
  const canonicalAbs = join(root, end.canonical)
  if (!existsSync(canonicalAbs)) {
    return { name, end, version: null, points: [], fatal: `权威源缺失：${end.canonical}` }
  }
  const version = readVersion({ kind: 'json' }, readFileSync(canonicalAbs, 'utf8'))
  if (!version || !SEMVER.test(version)) {
    return { name, end, version: null, points: [], fatal: `权威源 ${end.canonical} 里的版本号「${version ?? '(未找到)'}」不是 x.y.z` }
  }
  const points = end.points.map((target) => {
    const abs = join(root, target.file)
    if (!existsSync(abs)) return { target, current: null, exists: false }
    return { target, current: readVersion(target, readFileSync(abs, 'utf8')), exists: true }
  })
  return { name, end, version, points }
}

/** 把某一端的所有定义点写成 version（就地，返回改动清单） */
function writeEnd(state, version, dryRun) {
  const changed = []
  const failed = []
  for (const p of state.points) {
    const abs = join(ROOT_PATH, p.target.file)
    if (!p.exists) {
      if (!p.target.optional) failed.push(`${p.target.file} —— 文件缺失`)
      continue
    }
    if (p.current === version) continue
    const text = readFileSync(abs, 'utf8')
    const { next, found } = rewrite(p.target, text, version)
    if (!found) {
      failed.push(`${p.target.file} —— 无法定位版本字段（结构与脚本预期不符）`)
      continue
    }
    if (!dryRun) writeFileSync(abs, next, 'utf8')
    changed.push(`${p.target.file}  ${p.current ?? '(未找到)'} → ${version}`)
  }
  return { changed, failed }
}

// ------------------------------- 主流程 -------------------------------
/** 由 main 赋值，供 writeEnd 使用（避免层层传参） */
let ROOT_PATH = null

function main() {
  const argv = process.argv.slice(2)
  const dryRun = argv.includes('--dry-run')

  const has = (f) => argv.includes(f)
  /** 取 `flag` 之后的第一个「非 -- 开头」参数作为其值 */
  const valueOf = (flag) => {
    const i = argv.indexOf(flag)
    if (i < 0) return null
    for (let j = i + 1; j < argv.length; j++) if (!argv[j].startsWith('--')) return argv[j]
    return null
  }

  const mode = has('--check')
    ? 'check'
    : has('--require-latest')
      ? 'require-latest'
      : has('--bump')
        ? 'bump'
        : has('--set')
          ? 'set'
          : 'sync'

  // 默认组：升号/校验发布端默认只动桌面端（避免「顺手」把没发布的那端也升号）；
  // 只读的 sync / check 默认看两端。
  const defaultGroup = mode === 'bump' || mode === 'set' || mode === 'require-latest' ? 'desktop' : 'all'
  const groupArg = valueOf('--group') ?? defaultGroup
  const groups = groupArg === 'all' ? END_NAMES : [groupArg]
  for (const g of groups) {
    if (!ENDS[g]) {
      console.error(`[version] --group 只接受 desktop | mobile | all，收到：${groupArg}`)
      process.exit(2)
    }
  }

  const setVersion = mode === 'set' ? valueOf('--set') : null
  if (mode === 'set' && (!setVersion || !SEMVER.test(setVersion))) {
    console.error(`[version] --set 需要合法 semver（如 0.3.101），收到：${setVersion ?? '(空)'}`)
    process.exit(2)
  }

  ROOT_PATH = join(dirname(fileURLToPath(import.meta.url)), '..')
  const root = ROOT_PATH
  const states = END_NAMES.map((n) => readEnd(root, n))

  for (const s of states) {
    if (s.fatal) {
      console.error(`[version] ❌ ${s.end.label}：${s.fatal}`)
      process.exit(2)
    }
  }

  const latest = globalLatest(states.map((s) => s.version))
  const targetStates = states.filter((s) => groups.includes(s.name))
  const scopeText = groupArg === 'all' ? '两端' : `${ENDS[groupArg].label}`

  // ---- check：组内自洽 + 号不超全局最新 ----
  if (mode === 'check') {
    const drift = []
    for (const s of targetStates) {
      for (const p of s.points) {
        if (!p.exists) {
          if (!p.target.optional) drift.push(`${p.target.file} —— 文件缺失`)
          continue
        }
        if (p.current !== s.version) {
          drift.push(
            `${p.target.file}  ${p.current ?? '(未找到)'} → 应为 ${s.version}   [${p.target.label}]`,
          )
        }
      }
    }
    const ahead = states.filter((s) => cmpSemver(s.version, latest) > 0)
    if (ahead.length > 0) {
      for (const s of ahead) drift.push(`${s.end.label} ${s.version} 超过已知全局最新 ${latest}（序列被回退？）`)
    }
    if (drift.length === 0) {
      console.log(`[version] ✅ ${scopeText}版本号自洽；全局最新（最近一次发布）= ${latest}`)
      for (const s of states) console.log(`[version]    ${s.end.label} ${s.version} —— ${s.points.length} 个定义点一致`)
      process.exit(0)
    }
    console.error(`[version] ❌ 版本号不自洽：`)
    for (const d of drift) console.error(`  · ${d}`)
    console.error('[version] 修复：node scripts/sync-version.mjs（按各端权威源重写；不改号）')
    process.exit(1)
  }

  // ---- require-latest：发布前硬校验，要发布的这一端必须持有全局最新号 ----
  if (mode === 'require-latest') {
    const bad = targetStates.filter((s) => s.version !== latest)
    if (bad.length === 0) {
      console.log(`[version] ✅ 发布端持有全局最新号：${scopeText} = ${latest}`)
      process.exit(0)
    }
    for (const s of bad) {
      console.error(
        `[version] ❌ ${s.end.label}当前 ${s.version} ≠ 全局最新 ${latest} —— ` +
          `该号已被${states.find((x) => x.name !== s.name && x.version === latest)?.end.label ?? '另一端'}用掉，` +
          `本次发布若沿用旧号，会与序列里已发布过的版本撞号。`,
      )
    }
    console.error(`[version] 先升号：${groups.map((g) => `npm run version:bump${g === 'desktop' ? '' : ':' + g}`).join(' 或 ')}`)
    process.exit(1)
  }

  // ---- 决定新号：bump = 全局最新 + 1；set = 显式指定（不得 ≤ 全局最新） ----
  let newVersion = null
  if (mode === 'bump') {
    newVersion = nextVersion(latest)
    console.log(`[version] 发布${scopeText}：全局最新 ${latest} + 1 → ${newVersion}`)
  } else if (mode === 'set') {
    const forced = has('--force')
    const idempotent = targetStates.every((s) => s.version === setVersion)
    if (!idempotent && !forced && cmpSemver(setVersion, latest) <= 0) {
      console.error(
        `[version] ❌ --set ${setVersion} 不大于全局最新 ${latest}（各端：` +
          states.map((s) => `${s.end.label} ${s.version}`).join(' / ') +
          '）—— 该号已在序列里用掉，会造成撞号。',
      )
      console.error('[version] 升号请用：npm run version:bump[:mobile|:all]；确要回退/修正旧号，加 --force。')
      process.exit(1)
    }
    newVersion = setVersion
  }

  const version = newVersion ?? null
  const changedAll = []
  const failedAll = []

  for (const s of targetStates) {
    if (version !== null) {
      const { changed, failed } = writeEnd(s, version, dryRun)
      changedAll.push(...changed.map((c) => `${s.end.label}  ${c}`))
      failedAll.push(...failed)
      if (changed.length === 0) console.log(`[version]   · ${s.end.label} 已在 ${version}，无需改动`)
      else console.log(`[version]   · ${s.end.label} ${s.version} → ${version}（${changed.length} 个定义点${dryRun ? '，dry-run 未落盘' : ''}）`)
    } else {
      // sync：按该端权威源重写其定义点（不改号）
      const { changed, failed } = writeEnd(s, s.version, dryRun)
      changedAll.push(...changed.map((c) => `${s.end.label}  ${c}`))
      failedAll.push(...failed)
      if (changed.length === 0) console.log(`[version]   · ${s.end.label} ${s.version} 全部定义点已一致，无需改动`)
      else console.log(`[version]   · ${s.end.label} ${s.version} 已同步 ${changed.length} 个定义点${dryRun ? '（dry-run 未落盘）' : ''}`)
    }
  }

  // 未参与本次动作的端，明确点出它保持原号（这就是「没发布就不动号」）
  for (const s of states) {
    if (targetStates.includes(s)) continue
    console.log(`[version]   · ${s.end.label} 保持 ${s.version}（本次未${mode === 'bump' ? '发布' : '处理'}）`)
  }

  for (const c of changedAll) console.log(`  · ${c}`)
  for (const f of failedAll) console.error(`  · ⚠️ ${f}`)

  if (failedAll.length > 0) process.exit(1)

  if (mode === 'bump') {
    console.log(`[version] 全局最新现在 = ${version}；另一端若下次发布，将取 ${nextVersion(version)}。`)
    console.log('[version] 提示：号只在发布（= 实际交付）时前进；另一端没发布就不要跟着升号、也不要重新打包。')
    console.log('[version] 提示：热更 bundle 版本需严格大于壳版本，由 publish-*-hot-update.ps1 单独指定（不参与本序列）。')
  } else {
    console.log('[version] 提示：热更 bundle 版本需严格大于壳版本，由 publish-*-hot-update.ps1 单独指定（不参与本序列）。')
  }
  process.exit(0)
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main()
}
