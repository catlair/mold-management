/**
 * 搜索归一化：小写 + 规格分隔符统一（*、×、x、X 互相匹配，如 M3-24*8 / M3-24x8 / M3-24×8）。
 * 与 DataTable.normalizeStr、移动端 searchNormalize 保持一致。
 */
export function normalizeSearchText(s: string): string {
  return s.toLowerCase().replace(/\s*[x×*]\s*/g, 'x')
}
