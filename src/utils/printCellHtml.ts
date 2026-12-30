/**
 * 打印单元格 HTML：打印测量 probe（DOM 字符串）与 PrintArea（v-html）共用同一份渲染逻辑，
 * 保证测量高度与实际打印一致。
 *
 * 支持三种内容：
 * - 图片列（column.image）：输出 `<img class="print-sample-img">`
 * - 字段块（column.lines）：输出多行 `<div class="print-line">标签 + 值</div>`（空值行跳过）
 * - 普通文本（column.format / field）：与原 formatCell 一致；tolerance 输出不对称公差结构
 */
import { buildToleranceDisplay } from './toleranceDisplay'
import { formatCell, type PrintColumn } from '../config/printColumns'

export function escapeHtml(value: unknown): string {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
}

/** 与 PrintArea 原模板 / appendToleranceContent 相同的公差结构 */
export function toleranceHtml(value: unknown): string {
  const view = buildToleranceDisplay(value)
  if (!view.isAsymmetric) return escapeHtml(view.fullText)
  const parts: string[] = []
  if (view.prefix) parts.push(`<span class="pt-affix">${escapeHtml(view.prefix)}</span>`)
  parts.push(`<span class="pt-nominal">${escapeHtml(view.nominal)}</span>`)
  parts.push(
    `<span class="pt-deviations"><span class="pt-upper">${escapeHtml(view.upper)}</span>` +
    `<span class="pt-lower">${escapeHtml(view.lower)}</span></span>`,
  )
  if (view.suffix) parts.push(`<span class="pt-affix">${escapeHtml(view.suffix)}</span>`)
  return `<span class="print-tolerance" title="${escapeHtml(view.fullText)}">${parts.join('')}</span>`
}

export function printCellHtml(row: Record<string, any>, column: PrintColumn): string {
  if (column.image) {
    const url = column.image(row)
    if (!url) return ''
    // print-sample-min：图片旋转铺满时用来撑住最小行高的占位块（平时 display:none）
    return `<span class="print-sample-min"></span><img class="print-sample-img" src="${escapeHtml(url)}" alt="">`
  }
  if (column.lines) {
    const lines = column.lines(row) || []
    return lines
      .filter(line => String(line.value ?? '').trim() !== '')
      .map(line => {
        const label = line.label ? `<span class="print-line-label">${escapeHtml(line.label)}</span>` : ''
        const value = line.tolerance ? toleranceHtml(line.value) : escapeHtml(line.value)
        return `<div class="print-line">${label}<span class="print-line-value">${value}</span></div>`
      })
      .join('')
  }
  const content = formatCell(row, column)
  return column.tolerance ? toleranceHtml(content) : escapeHtml(content)
}

/**
 * 螺丝规格打印：客户信息矮行（主行下面，一个客户编号一行）。
 * 客户 / 编号（客户库存码优先，否则外部ID/简写）/ 电镀，横排成一行。
 */
export function printCustomerSubRowHtml(row: Record<string, any>): string {
  const inventory = String(row?.customerInventoryCode ?? '').trim()
  const hasShort = row?._extShort != null && row._extShort !== ''
  const code = inventory || (hasShort ? String(row._extShort) : String(row?.externalId ?? '').trim())
  const parts: string[] = []
  const customer = String(row?.customer ?? '').trim()
  const plating = String(row?.plating ?? '').trim()
  if (customer) parts.push(`<span class="print-sub-label">客户</span>${escapeHtml(customer)}`)
  if (code) parts.push(`<span class="print-sub-label">编号</span>${escapeHtml(code)}`)
  if (plating) parts.push(`<span class="print-sub-label">电镀</span>${escapeHtml(plating)}`)
  if (!parts.length) return ''
  return parts.join('<span class="print-sub-sep"></span>')
}
