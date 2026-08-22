/**
 * 冲头全称/简写分辨验证：用项目真实工具对真实名称逐条分类。
 * 运行：node --experimental-strip-types scripts/check-punch-names.ts
 */
import { toFullName, toShortCode } from '../src/utils/punchName.ts'

// 全部来自云端真实数据（punch_info.name / screw_spec.punch）
const cases: string[] = [
  // ── 简写（应能转全称）──
  '26P', '30R', '40B', '50P', '35P', '20P-5', '40P-5', '60T D=14.5', '26P特',
  // ── 全称 JM 系列（应能转简写）──
  'JMB M26', 'JMF M30', 'JMB M50', 'JMP M40-5', 'JMT M60 D=14.5',
  'JMR M30', 'JMP M30 T10', 'JMB M30 包边', 'JMF M30 A122 M=3.7', 'JMP M40 T20',
  // ── 非 JM 系列：本身即全称，无简写 ──
  '7985 M3', '7985 M3 M=2.8', '7380 M5 T25 孔1.4', '7985 M5 D=11',
  'SNK 138 D=6.7', 'D 字', 'V 字', 'AMF #7',
  // ── 特殊：JMR T 系列（全称，但格式不是 JM字母 M数字）──
  'JMR T20 D=6.6', 'JMR T10 D=5.5',
  // ── 历史脏数据：全称 + 坯料规格 ──
  'JMR M30 12*15', 'JMP M50 18*18', 'JMP M45 14*25',
]

for (const c of cases) {
  const short = toShortCode(c)
  const full = toFullName(c)
  const kind =
    full && !short ? '简写' :
    short && !full ? '全称' :
    !short && !full ? '无简写自定义' :
    short === c && full ? '全称(简写=原样)' : '全称且可简写'
  console.log(
    `${(kind + '').padEnd(10)} | ${c.padEnd(24)} | toShortCode→${String(short).padEnd(20)} | toFullName→${full ?? 'null'}`
  )
}
