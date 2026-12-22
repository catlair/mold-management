/**
 * 螺丝规格 / 牙板 打印排序：两套**互不影响**的规则，禁止混用。
 *
 * 名称格式基于项目真实数据（scripts/test-spec-normalize.ts、ScrewSpec.vue placeholder、Die.vue 真实记录）：
 *   - 螺丝规格名称：`{牙径} X {长度}[后缀]`
 *       真实用例：`4.2 X 13`、`2.6 x 12`、`3 X10`、`4.8 X16`、`6390 3.5 X 38`
 *       特点：无 M 前缀、无牙距（- 后数字）；乘号左边=牙径，右边=长度。
 *   - 牙板名称：`[M]{直径}[-{牙距}][*{长度}][后缀]`（M 与牙距、乘号均可省略）
 *       真实用例：`M3-24`、`M1.7-48*6`、`M4.2-18X16`、`M6-2.6*45F`、`M2.5-0.45B`、
 *                 `M4.2-14*19 D/W`、`6*16点焊`（无 M、无牙距）、`6*16`（无 M）
 *       直径提取不依赖 M 前缀；牙距仅当存在 `-数字` 时才有（>10=TPI 换算 mm，≤10=mm）；
 *        乘号符号可为 *、X、×、x；后缀可跟在 * 后或牙距后。
 *
 * 螺丝规格排序：乘号左(牙径) → 乘号右(长度) → 有无后缀(无前) → 头型 → 牙型
 * 牙板排序：M后牙径(非M排最后) → -后牙距(>10=TPI换算mm, ≤10=mm) → B后缀(排长度前) → *后长度(数值)
 */

const STAR = /[*×Xx]/

export interface ScrewNameParts {
  diameter: number
  length: number
  suffix: string
  hasSuffix: boolean
}

export interface DieNameParts {
  isM: boolean
  diameter: number
  pitchRaw: number
  pitchMm: number
  length: number
  suffix: string
  hasSuffix: boolean
  isBSuffix: boolean
}

/** 螺丝规格名称解析：乘号左侧取最后一个数字为牙径（忽略前缀如 `6390`），右侧取第一个数字为长度。 */
export function parseScrewName(raw: unknown): ScrewNameParts {
  const name = String(raw ?? '').trim()
  const res: ScrewNameParts = { diameter: NaN, length: NaN, suffix: '', hasSuffix: false }
  if (!name) return res
  const m = name.match(STAR)
  const left = m ? name.slice(0, m.index).trim() : name
  const right = m ? name.slice(m.index! + 1).trim() : ''
  const leftNums = left.match(/[\d.]+/g)
  if (leftNums && leftNums.length) res.diameter = parseFloat(leftNums[leftNums.length - 1])
  const rightMatch = right.match(/^([\d.]+)(.*)$/)
  if (rightMatch) {
    res.length = parseFloat(rightMatch[1])
    res.suffix = rightMatch[2].trim()
  }
  res.hasSuffix = res.suffix.length > 0
  return res
}

function isBSuffix(suffix: string): boolean {
  return /^B\b/i.test(suffix) || /\bB\b/i.test(suffix)
}

/** 牙板名称解析：M后牙径、-后牙距、*后长度与后缀；非M整体排最后；B后缀标记。 */
export function parseDieName(raw: unknown): DieNameParts {
  const name = String(raw ?? '').trim()
  const res: DieNameParts = {
    isM: false,
    diameter: NaN,
    pitchRaw: NaN,
    pitchMm: NaN,
    length: NaN,
    suffix: '',
    hasSuffix: false,
    isBSuffix: false,
  }
  if (!name) return res

  const m = name.match(STAR)
  const left = m ? name.slice(0, m.index).trim() : name
  const right = m ? name.slice(m.index! + 1).trim() : ''

  res.isM = /^M/i.test(left)

  // 直径：取名称首部的数字（M 后或裸数字，如 M6 / 6*16点焊 / ST4.2 均取 6 / 4.2）
  const diaMatch = left.match(/[A-Za-z]*\s*([\d.]+)/)
  if (diaMatch) res.diameter = parseFloat(diaMatch[1])

  const pitchMatch = left.match(/-\s*([\d.]+)/)
  if (pitchMatch) res.pitchRaw = parseFloat(pitchMatch[1])

  // 后缀：有乘号时取自 * 后长度之后的文字；无乘号时（如 M2.5-0.45B）取自牙距之后的文字
  let suffix = ''
  if (m) {
    const rightMatch = right.match(/^([\d.]+)(.*)$/)
    if (rightMatch) {
      res.length = parseFloat(rightMatch[1])
      suffix = rightMatch[2].trim()
    } else {
      suffix = right.trim()
    }
  } else if (pitchMatch) {
    suffix = left.slice(pitchMatch.index! + pitchMatch[0].length).trim()
  } else if (diaMatch) {
    suffix = left.slice(diaMatch.index! + diaMatch[0].length).trim()
  }
  res.suffix = suffix
  res.hasSuffix = suffix.length > 0
  res.isBSuffix = isBSuffix(suffix)

  // 牙距换算：>10 视为 TPI（25.4/牙数 → mm）；≤10 视为毫米直接使用；无牙距 → Infinity（排最后）
  res.pitchMm = !Number.isFinite(res.pitchRaw)
    ? Infinity
    : res.pitchRaw > 10
      ? 25.4 / res.pitchRaw
      : res.pitchRaw

  return res
}

/** 数值比较：NaN/Infinity 一律排到最后（视为最大）。 */
function cmpNum(a: number, b: number): number {
  const aOk = Number.isFinite(a)
  const bOk = Number.isFinite(b)
  if (!aOk && !bOk) return 0
  if (!aOk) return 1
  if (!bOk) return -1
  return a - b
}

/** 螺丝规格打印排序：乘号左(牙径) → 乘号右(长度) → 有无后缀(无前) → 头型 → 牙型。 */
export function sortScrewSpecs(a: any, b: any): number {
  const pa = parseScrewName(a?.name)
  const pb = parseScrewName(b?.name)
  let r = cmpNum(pa.diameter, pb.diameter)
  if (r) return r
  r = cmpNum(pa.length, pb.length)
  if (r) return r
  // 无后缀排前，有后缀排后
  r = (pa.hasSuffix ? 1 : 0) - (pb.hasSuffix ? 1 : 0)
  if (r) return r
  r = String(a?.headType ?? '').localeCompare(String(b?.headType ?? ''), 'zh-CN')
  if (r) return r
  return String(a?.threadType ?? '').localeCompare(String(b?.threadType ?? ''), 'zh-CN')
}

/** 牙板打印排序：M后牙径(非M排最后) → -后牙距(>10 TPI换算) → B后缀(排长度前) → *后长度。 */
export function sortDies(a: any, b: any): number {
  const pa = parseDieName(a?.name)
  const pb = parseDieName(b?.name)
  // 非 M 开头整体排最后
  if (pa.isM !== pb.isM) return pa.isM ? -1 : 1
  let r = cmpNum(pa.diameter, pb.diameter)
  if (r) return r
  r = cmpNum(pa.pitchMm, pb.pitchMm)
  if (r) return r
  // B 后缀排在同直径同牙距、*长度之前
  r = (pa.isBSuffix ? 0 : 1) - (pb.isBSuffix ? 0 : 1)
  if (r) return r
  return cmpNum(pa.length, pb.length)
}
