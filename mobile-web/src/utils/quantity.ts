/**
 * 下单数量紧凑显示：≥1万 → x.x万（十万/百万同理递增，不引入亿档）；其余原值。
 * 解决长数字（如 1200000）在列表卡片上过于拥挤的问题。
 * 末尾 .0 去掉：12000 → 1.2万，120000 → 12万。
 */
export function formatQuantity(v: string | number | null | undefined): string {
  const n = Number(v)
  if (v === null || v === undefined || String(v).trim() === '' || !Number.isFinite(n)) return String(v ?? '')
  if (n >= 1e4) return trimZero(n / 1e4) + '万'
  return String(n)
}

function trimZero(x: number): string {
  if (x >= 100) return String(Math.round(x))
  return x.toFixed(1).replace(/\.0$/, '')
}
