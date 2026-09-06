import { normalizeSearchText } from './searchNormalize'

// 冲头命名：简写 ↔ 全写 双向转换
// 简写格式：数字+字母，如 30R, 26P, 50B
// 全写格式：JM+字母+空格+M+数字，如 JMR M30, JMP M26, JMB M50

// 尝试简写→全写：30R → JMR M30, 30R特 → JMR M30 特, 40P-5 → JMP M40-5, 60T D=14.5 → JMT M60 D=14.5
export function toFullName(shortCode: string): string | null {
  const trimmed = shortCode.trim()
  // 支持 30R / 30R特 / 40P-5 / 60T D=14.5
  const match = trimmed.match(/^(\d+)([PBTFXRpbtfxr])(?:(特)|([-×x*×].*)|(?:\s+(.+)))?$/i)
  if (!match) return null
  const [, num, letter, te, dashExtra, spaceExtra] = match
  const suffix = te ? '特' : (dashExtra || spaceExtra)?.trim()
  if (!suffix) return `JM${letter.toUpperCase()} M${num}`
  // 规格后缀（-5 等）连写；属性（D=14.5 等）空格分隔
  return dashExtra ? `JM${letter.toUpperCase()} M${num}${suffix}` : `JM${letter.toUpperCase()} M${num} ${suffix}`
}

// 尝试全写→简写：JMR M30 → 30R, JMR M30 特 → 30R特, JMP M40-5 → 40P-5, JMT M60 D=14.5 → 60T D=14.5
export function toShortCode(fullName: string): string | null {
  const match = fullName.trim().match(/^JM([PBTFXRpbtfxr])\s*M(\d+)(.*)$/i)
  if (!match) return null
  const [, letter, num, rest] = match
  const tail = rest?.trim()
  if (!tail) return `${num}${letter.toUpperCase()}`
  if (tail === '特') return `${num}${letter.toUpperCase()}特`
  // 规格后缀（-5 等）连写；属性（D=14.5 等）空格分隔
  if (/^[-×x*×]/.test(tail)) return `${num}${letter.toUpperCase()}${tail}`
  return `${num}${letter.toUpperCase()} ${tail}`
}

// 判断两个冲头名称是否匹配（兼容简写和全写）
export function matchPunchNames(a: string, b: string): boolean {
  if (!a || !b) return false
  const na = a.trim()
  const nb = b.trim()
  if (na === nb) return true
  // a是简写，b是全写
  const aFull = toFullName(na)
  if (aFull && aFull === nb) return true
  // a是全写，b是简写
  const bFull = toFullName(nb)
  if (bFull && na === bFull) return true
  // 互相转
  const aShort = toShortCode(na)
  const bShort = toShortCode(nb)
  if (aShort && bShort && aShort === bShort) return true
  return false
}

// 给一个名字，返回对应的简写（如果有的话）
export function getShortCode(name: string): string | null {
  return toShortCode(name) || (toFullName(name) ? name : null)
}

// 给一个名字，返回对应的全写（如果有的话）
export function getFullName(name: string): string | null {
  return toFullName(name) || (toShortCode(name) ? name : null)
}

// 冲头名搜索兼容（与 Flutter 端 punchNameContains 同语义）：
// 名称按全写（jmp m40）与简写（40p）两种形式、关键字按两种形式参与『包含』判断，
// 搜 40p / 40 / M40 / jmp m40 均命中 JMP M40。无法识别按归一化原样包含匹配。
export function punchNameContains(name: string | null | undefined, keyword: string): boolean {
  const raw = (name ?? '').trim()
  const kw = keyword.trim()
  if (!raw) return false
  if (!kw) return true
  const k = normalizeSearchText(kw)
  const full = normalizeSearchText(toFullName(raw) ?? raw)
  const short = normalizeSearchText(toShortCode(raw) ?? raw)
  const kShort = normalizeSearchText(toShortCode(kw) ?? kw)
  const kFull = normalizeSearchText(toFullName(kw) ?? kw)
  return full.includes(k) || full.includes(kShort) || short.includes(k) || short.includes(kFull)
}
