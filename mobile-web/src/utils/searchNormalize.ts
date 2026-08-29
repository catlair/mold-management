/**
 * 搜索归一化：小写 + 规格分隔符统一（*、×、x、X 互相匹配，如 M3-24*8 / M3-24x8 / M3-24×8）。
 * 与桌面端 DataTable.normalizeStr 保持一致，搜索词与目标文本两侧都要过一遍。
 */
export function normalizeSearchText(s: string): string {
  return s.toLowerCase().replace(/\s*[x×*]\s*/g, 'x')
}
