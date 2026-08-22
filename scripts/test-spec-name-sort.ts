/**
 * 螺丝规格 / 牙板 打印排序单元测试。
 * 真实数据来自云端 Supabase（scripts/real-screw-names.json、scripts/real-die-names.json），
 * 由 scripts/pull-real-names.mjs 拉取。运行：
 *   node scripts/pull-real-names.mjs            # 拉取螺丝规格+牙板名称
 *   node --experimental-strip-types scripts/test-spec-name-sort.ts
 */
import { readFileSync } from 'node:fs'
import {
  parseScrewName,
  parseDieName,
  sortScrewSpecs,
  sortDies,
} from '../src/utils/specNameSort.ts'

function loadJson(p: string): string[] {
  try {
    return JSON.parse(readFileSync(new URL(p, import.meta.url), 'utf8'))
  } catch {
    return []
  }
}
const screwReal: string[] = loadJson('./real-screw-names.json')
const dieReal: string[] = loadJson('./real-die-names.json')

let pass = 0
let fail = 0

function eq(actual: unknown, expected: unknown, msg: string): void {
  const a = JSON.stringify(actual)
  const e = JSON.stringify(expected)
  if (a === e) {
    pass++
    console.log('  PASS', msg)
  } else {
    fail++
    console.log('  FAIL', msg, '\n    expected', e, '\n    actual  ', a)
  }
}

function screwSorted(names: string[]): string[] {
  return names.map((n) => ({ name: n })).sort(sortScrewSpecs).map((r) => r.name)
}
function dieSorted(names: string[]): string[] {
  return names.map((n) => ({ name: n })).sort(sortDies).map((r) => r.name)
}

/** 对真实集合排序后，校验严格全序：任意相邻两元素满足 comparator<=0 */
function assertTotalOrder(arr: string[], cmp: (a: any, b: any) => number, label: string): void {
  const sorted = arr.map((n) => ({ name: n })).sort(cmp)
  for (let i = 1; i < sorted.length; i++) {
    if (cmp(sorted[i - 1], sorted[i]) > 0) {
      fail++
      console.log('  FAIL 全序', label, '位置', i, sorted[i - 1].name, '>', sorted[i].name)
      return
    }
  }
  pass++
  console.log('  PASS 全序', label, `(${sorted.length} 条真实数据)`)
}

console.log('===== 解析：螺丝规格名称（真实格式 {直径} × {长度}[ 后缀]） =====')
eq(parseScrewName('4.2 × 13'), { diameter: 4.2, length: 13, suffix: '', hasSuffix: false }, '4.2 × 13')
eq(parseScrewName('6 × 16 点焊'), { diameter: 6, length: 16, suffix: '点焊', hasSuffix: true }, '6 × 16 点焊：螺丝规格，后缀=点焊')
eq(parseScrewName('1.75 × 3.5'), { diameter: 1.75, length: 3.5, suffix: '', hasSuffix: false }, '1.75 × 3.5：小数直径/长度')

console.log('===== 解析：牙板名称（真实格式 [M]{直径}[-{牙数}][*{长度}][后缀]） =====')
eq(parseDieName('M3-24').diameter, 3, 'M3-24：M后直径=3')
eq(parseDieName('M3-24').pitchRaw, 24, 'M3-24：无乘号，牙距=24')
eq(parseDieName('M3-24').length, NaN, 'M3-24：无乘号无长度=NaN')
eq(parseDieName('M1.7-48*6').pitchMm, 25.4 / 48, 'M1.7-48*6：牙距48>10 → TPI换算mm')
eq(parseDieName('M6-2.6*45F').pitchMm, 2.6, 'M6-2.6*45F：牙距2.6≤10 → 当mm')
eq(parseDieName('M4.2-14*19 D/W').suffix, 'D/W', 'M4.2-14*19 D/W：后缀在*后')
eq(parseDieName('M4.2-18B四爪').suffix, 'B四爪', 'M4.2-18B四爪：无乘号，B+文字后缀')
eq(parseDieName('M4.2-18B四爪').isBSuffix, true, 'M4.2-18B四爪：isBSuffix=true')
eq(parseDieName('M4.2*10束').pitchRaw, NaN, 'M4.2*10束：无牙距=NaN（牙距可省略）')
eq(parseDieName('#10-13B').isM, false, '#10-13B：非M开头 → isM=false（真实数据存在）')
eq(parseDieName('#10-13B').diameter, 10, '#10-13B：裸直径=10')

console.log('===== 螺丝规格排序（真实数据全序回归）：直径 → 长度 → 有无后缀 → 头型 → 牙型 =====')
assertTotalOrder(screwReal, sortScrewSpecs, '螺丝规格真实数据')
eq(
  screwSorted(['6 × 14 铆钉', '6 × 16 点焊']),
  ['6 × 14 铆钉', '6 × 16 点焊'],
  '同直径6：长度14<16 → 铆钉在前',
)
eq(
  screwSorted(['3 × 6', '3 × 12', '5 × 10', '6 × 14 铆钉']),
  ['3 × 6', '3 × 12', '5 × 10', '6 × 14 铆钉'],
  '直径升序 3<5<6',
)
eq(
  screwSorted(['4.2 × 13', '4.2 × 13 割尾']),
  ['4.2 × 13', '4.2 × 13 割尾'],
  '同直径同长度：无后缀排在有后缀前',
)

console.log('===== 牙板排序（真实数据全序回归）：直径 → 牙距(TPI换算) → B后缀 → *长度 =====')
assertTotalOrder(dieReal, sortDies, '牙板真实数据')
// #10-13B 非M，排最后
eq(dieSorted([...dieReal]).slice(-1)[0], '#10-13B', '#10-13B（非M）排真实数据最末')
// 同直径同牙距：长度升序
eq(
  dieSorted(['M2.5-28*8', 'M2.5-28*14']),
  ['M2.5-28*8', 'M2.5-28*14'],
  '同直径牙距2.5-28：长度8<14',
)
// 同直径4.2：牙距18(TPI 1.411mm) < 牙距14(TPI 1.814mm)
eq(
  dieSorted(['M4.2-14*19 D/W', 'M4.2-18*16']),
  ['M4.2-18*16', 'M4.2-14*19 D/W'],
  '同直径4.2：牙距TPI换算后小的排前',
)
// 同直径同牙距，B后缀排*长度前（真实样本 M2-32B vs M2-32*6）
eq(
  dieSorted(['M2-32*6', 'M2-32B']),
  ['M2-32B', 'M2-32*6'],
  '同直径同牙距：B后缀排在同长度前',
)
// 同直径4.2：无牙距(M4.2*10束)排同直径末
eq(
  dieSorted(['M4.2-18*16', 'M4.2*10束']),
  ['M4.2-18*16', 'M4.2*10束'],
  '同直径4.2：无牙距排有牙距之后',
)

console.log(`\n===== 结果：${pass} 通过 / ${fail} 失败 =====`)
if (fail > 0) process.exit(1)
