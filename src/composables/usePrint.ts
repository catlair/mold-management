/**
 * 打印核心：分页（按实际行高测量切分）+ 系统打印 + 导出 PDF。
 * - print()：写入打印数据 → 动态注入 @page 方向 → window.print()（同步模态，打印后原地返回）
 * - exportPdf()：html2canvas 逐页截图 + jsPDF 拼接导出
 * - 分页：先用隐藏 probe 渲染整表测量每行高度，再按 A4 可用高度动态切页，
 *   避免固定行数在长文本换行时把行截断
 */
import { ref, nextTick } from 'vue'
import { jsPDF } from 'jspdf'
import html2canvas from 'html2canvas'
import { MessagePlugin } from 'tdesign-vue-next'
import { save } from '@tauri-apps/plugin-dialog'
import { writeFile } from '@tauri-apps/plugin-fs'
import { invoke } from '@tauri-apps/api/core'
import { isTauriEnvironment } from '../api'
import { isUserCancellation } from '../utils/errorFeedback'
import { usePrintSettings } from './usePrintSettings'
import type { PrintColumn } from '../config/printColumns'
import { printCellHtml, printCustomerSubRowHtml } from '../utils/printCellHtml'
import { fitPrintSampleImages } from '../utils/printSampleImage'

const MM_PER_PX = 0.264583
const PAGE_PADDING_MM = 20
const TABLE_TOP_GAP_MM = 3
const PAGE_SAFETY_MM = 1

/**
 * 打印外部 ID 简写：按客户分组，对同组内所有非空 externalId 去掉公共前缀与公共后缀，
 * 保留能互相区分的中段（如 DMK-J36R-77A-016-001 与 DMK-LF320-009-016-001 → J36R-77A-016-001 / LF320-009-016-001）。
 * 结果写入每行 row._extShort（仅 externalId 部分，remark 仍由打印列单独拼接）。
 * 保护规则：简写后为空/过短（<3 字符）时回退保留更少去除量；多行简写冲突时整体回退（不去公共后缀，仍冲突则保留完整 ID），
 * 保证同客户内简写结果唯一可区分。
 */
export function shortenExternalIds(data: any[]): void {
  if (!data || data.length === 0) return
  const byCustomer = new Map<string, any[]>()
  for (const row of data) {
    const customer = String(row?.customer ?? '').trim() || '未填客户'
    if (!byCustomer.has(customer)) byCustomer.set(customer, [])
    byCustomer.get(customer)!.push(row)
  }
  for (const rows of byCustomer.values()) {
    const nonEmpty = rows.filter(row => String(row?.externalId ?? '').trim().length > 0)
    if (nonEmpty.length === 0) continue
    if (nonEmpty.length === 1) {
      nonEmpty[0]._extShort = String(nonEmpty[0].externalId).trim()
      continue
    }
    const ids = nonEmpty.map(row => String(row.externalId).trim())
    // 最长公共前缀长度
    let pre = 0
    while (pre < ids[0].length && ids.every(id => id[pre] === ids[0][pre])) pre++
    // 最长公共后缀长度（从尾部比较，与前缀不重叠）
    let suf = 0
    while (
      suf < ids[0].length - pre &&
      ids.every(id => id[id.length - 1 - suf] === ids[0][ids[0].length - 1 - suf])
    ) {
      suf++
    }
    // 尝试 [pre, suf]：简写后每行至少保留 3 字符且同组内不冲突
    let usePre = pre
    let useSuf = suf
    const isUsable = (p: number, s: number) => {
      const shorts = ids.map(id => id.slice(p, id.length - s))
      return shorts.every(short => short.length >= 3) && new Set(shorts).size === shorts.length
    }
    if (!isUsable(usePre, useSuf)) {
      // 先去掉公共后缀的影响，只去公共前缀
      useSuf = 0
      if (!isUsable(usePre, useSuf)) {
        // 仍冲突则只保留完整 ID（不简写），保证可区分
        usePre = 0
      }
    }
    nonEmpty.forEach((row, index) => {
      row._extShort = ids[index].slice(usePre, useSuf === 0 ? undefined : ids[index].length - useSuf)
    })
  }
}

export interface PrintGroup {
  customer: string
  rows: any[]
}

export interface PrintPageData {
  /** 按客户分组时的组列表；普通分页无此字段 */
  groups?: PrintGroup[]
  rows: any[]
  startRowIndex: number
  fillerRows: number
  fillerRowHeightMm: number
}

export interface PrintOptions {
  title?: string
  /** 提供后按该字段分组打印（组头横幅 + 同组尽量同页） */
  groupBy?: (row: any) => string
}

const rows = ref<any[]>([])
const title = ref('')
const printTime = ref('')
const isRendering = ref(false)
const paginatedPages = ref<PrintPageData[]>([])
const enabledColumns = ref<PrintColumn[]>([])

function formatNow(): string {
  const d = new Date()
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`
}

function fileStamp(value: string): string {
  return value.replace(/[: ]/g, '-')
}

function applyPageSize(portrait: boolean) {
  let el = document.getElementById('print-page-size') as HTMLStyleElement | null
  if (!el) {
    el = document.createElement('style')
    el.id = 'print-page-size'
    document.head.appendChild(el)
  }
  el.textContent = `@page { size: A4 ${portrait ? 'portrait' : 'landscape'}; margin: 0; }`
}

function prepareArea() {
  let area = document.querySelector<HTMLElement>('.print-area')
  if (!area) {
    area = document.createElement('div')
    area.className = 'print-area'
    document.body.appendChild(area)
  }
  return area
}

/**
 * 用隐藏 probe 渲染整表，测量表头与每行高度（px），
 * 然后按 A4 可用高度（mm）动态切分，行高自适应长文本换行。
 */
/**
 * 空白填充行的高度基准：取实测行高的中位数。
 * 不能用最小值——只要有 1 行字段很少（行高很矮），填充行就会跟着变得很矮（明显比数据行矮一截）。
 */
function medianHeightMm(heights: number[]): number {
  const values = heights.filter(height => Number.isFinite(height)).sort((a, b) => a - b)
  if (!values.length) return 14 * MM_PER_PX
  return Math.max(values[Math.floor(values.length / 2)], 14 * MM_PER_PX)
}

function measureAndPaginate(
  data: any[],
  columns: PrintColumn[],
  settings: { portrait: boolean; fontFamily: string; fontSize: number },
): PrintPageData[] {
  if (!data.length) return []

  const probe = document.createElement('div')
  probe.className = 'print-probe'
  // padding 必须与 .print-page（左 20mm 装订边 / 右 5px）保持一致，否则测量宽度与实际渲染不一致导致分页失真。
  probe.style.cssText = `position: fixed; left: -99999px; top: 0; width: ${settings.portrait ? 210 : 297}mm; padding: 10mm; box-sizing: border-box; background: #fff; color: #000;`
  probe.style.fontFamily = settings.fontFamily
  probe.style.fontSize = `${settings.fontSize}pt`
  probe.style.lineHeight = '1.35'

  const table = document.createElement('table')
  table.className = 'print-table'

  const colgroup = document.createElement('colgroup')
  columns.forEach((column) => {
    const col = document.createElement('col')
    if (column.width) col.style.width = column.width
    colgroup.appendChild(col)
  })
  table.appendChild(colgroup)

  const thead = document.createElement('thead')
  const headerRow = document.createElement('tr')
  columns.forEach((column) => {
    const th = document.createElement('th')
    th.textContent = column.shortLabel
    headerRow.appendChild(th)
  })
  thead.appendChild(headerRow)
  table.appendChild(thead)

  const tbody = document.createElement('tbody')
  data.forEach((row) => {
    const tr = document.createElement('tr')
    if (row?._printSubRow) {
      // 客户信息矮行：整行一个单元格（colspan），和 PrintArea 的渲染保持一致
      tr.className = 'print-sub-row'
      const td = document.createElement('td')
      td.colSpan = columns.length
      td.className = 'align-left'
      td.innerHTML = printCustomerSubRowHtml(row)
      tr.appendChild(td)
    } else {
      columns.forEach((column) => {
        const td = document.createElement('td')
        if (column.numeric) td.className = 'is-numeric'
        td.innerHTML = printCellHtml(row, column)
        tr.appendChild(td)
      })
    }
    tbody.appendChild(tr)
  })
  table.appendChild(tbody)

  probe.appendChild(table)
  const footer = document.createElement('footer')
  footer.className = 'print-footer print-probe-footer'
  footer.innerHTML = '<span>第 1 页 / 共 1 页</span><span>0000-00-00 00:00:00</span>'
  probe.appendChild(footer)
  document.body.appendChild(probe)

  const headerMm = 0 // 页头已去掉，不再占高度
  const tableHeaderPx = thead.offsetHeight || 24
  const footerMm = footer.offsetHeight * MM_PER_PX
  const rowHeightsPx = Array.from(tbody.querySelectorAll('tr')).map(tr => tr.offsetHeight || 14)
  document.body.removeChild(probe)

  const pageHeightMm = settings.portrait ? 297 : 210
  const tableHeaderMm = tableHeaderPx * MM_PER_PX
  const bodyAvailableMm = Math.max(
    0,
    pageHeightMm
      - PAGE_PADDING_MM
      - headerMm
      - footerMm
      - TABLE_TOP_GAP_MM
      - tableHeaderMm
      - PAGE_SAFETY_MM,
  )
  const measuredRowMm = rowHeightsPx.map(heightPx => Math.max(heightPx, 14) * MM_PER_PX)
  const fillerRowMm = medianHeightMm(measuredRowMm)

  const pages: Array<{ rows: any[]; usedBodyMm: number }> = []
  let currentRows: any[] = []
  let usedBodyMm = 0

  // 主行 + 它下面的客户矮行（_printSubRow）作为一整块分页，不拆到两页
  let cursor = 0
  while (cursor < data.length) {
    let end = cursor + 1
    while (end < data.length && data[end]?._printSubRow) end++
    const block = data.slice(cursor, end)
    const blockMm = block.reduce((sum, _, k) => sum + (measuredRowMm[cursor + k] || fillerRowMm), 0)
    if (usedBodyMm + blockMm > bodyAvailableMm && currentRows.length) {
      pages.push({ rows: currentRows, usedBodyMm })
      currentRows = block.slice()
      usedBodyMm = blockMm
    } else {
      currentRows.push(...block)
      usedBodyMm += blockMm
    }
    cursor = end
  }
  if (currentRows.length) pages.push({ rows: currentRows, usedBodyMm })

  let startRowIndex = 0
  return pages.map((page) => {
    const remainingMm = Math.max(0, bodyAvailableMm - page.usedBodyMm)
    const fillerRows = Math.max(0, Math.floor(remainingMm / fillerRowMm))
    const result = {
      rows: page.rows,
      startRowIndex,
      fillerRows,
      fillerRowHeightMm: fillerRows ? remainingMm / fillerRows : 0,
    }
    startRowIndex += page.rows.length
    return result
  })
}

/**
 * 按业务字段分组的分页（螺丝规格按客户）：
 * - 组头横幅行（客户名 + 条数）计入页高
 * - 同一组尽量整组放在同一页；剩余空间放不下时整体换页
 * - 组高度超过整页可用高度时按行拆分，续页重复组头
 */
function measureAndPaginateGrouped(
  data: any[],
  columns: PrintColumn[],
  settings: { portrait: boolean; fontFamily: string; fontSize: number },
  groupBy: (row: any) => string,
): PrintPageData[] {
  if (!data.length) return []

  // 按客户分组（保持首次出现顺序）
  const groups: PrintGroup[] = []
  const groupOrder: string[] = []
  const groupMap = new Map<string, any[]>()
  for (const row of data) {
    const key = String(groupBy(row) ?? '').trim() || '未填客户'
    if (!groupMap.has(key)) {
      groupMap.set(key, [])
      groupOrder.push(key)
    }
    groupMap.get(key)!.push(row)
  }
  for (const key of groupOrder) groups.push({ customer: key, rows: groupMap.get(key)! })

  const probe = document.createElement('div')
  probe.className = 'print-probe'
  // padding 必须与 .print-page（左 20mm 装订边 / 右 5px）保持一致，否则测量宽度与实际渲染不一致导致分页失真。
  probe.style.cssText = `position: fixed; left: -99999px; top: 0; width: ${settings.portrait ? 210 : 297}mm; padding: 10mm; box-sizing: border-box; background: #fff; color: #000;`
  probe.style.fontFamily = settings.fontFamily
  probe.style.fontSize = `${settings.fontSize}pt`
  probe.style.lineHeight = '1.35'

  const table = document.createElement('table')
  table.className = 'print-table'

  const colgroup = document.createElement('colgroup')
  columns.forEach((column) => {
    const col = document.createElement('col')
    if (column.width) col.style.width = column.width
    colgroup.appendChild(col)
  })
  table.appendChild(colgroup)

  const thead = document.createElement('thead')
  const headerRow = document.createElement('tr')
  columns.forEach((column) => {
    const th = document.createElement('th')
    th.textContent = column.shortLabel
    headerRow.appendChild(th)
  })
  thead.appendChild(headerRow)
  table.appendChild(thead)

  const tbody = document.createElement('tbody')
  groups.forEach((group) => {
    const groupTr = document.createElement('tr')
    groupTr.className = 'print-group-header'
    const groupTd = document.createElement('td')
    groupTd.colSpan = columns.length
    groupTd.textContent = `客户：${group.customer} 共 ${group.rows.length} 条`
    groupTr.appendChild(groupTd)
    tbody.appendChild(groupTr)
    group.rows.forEach((row) => {
      const tr = document.createElement('tr')
      if (row?._printSubRow) {
        tr.className = 'print-data-row print-sub-row'
        const td = document.createElement('td')
        td.colSpan = columns.length
        td.className = 'align-left'
        td.innerHTML = printCustomerSubRowHtml(row)
        tr.appendChild(td)
      } else {
        tr.className = 'print-data-row'
        columns.forEach((column) => {
          const td = document.createElement('td')
          if (column.numeric) td.className = 'is-numeric'
          td.innerHTML = printCellHtml(row, column)
          tr.appendChild(td)
        })
      }
      tbody.appendChild(tr)
    })
  })
  table.appendChild(tbody)

  probe.appendChild(table)
  const footer = document.createElement('footer')
  footer.className = 'print-footer print-probe-footer'
  footer.innerHTML = '<span>第 1 页 / 共 1 页</span><span>0000-00-00 00:00:00</span>'
  probe.appendChild(footer)
  document.body.appendChild(probe)

  const headerMm = 0 // 页头已去掉，不再占高度
  const tableHeaderPx = thead.offsetHeight || 24
  const footerMm = footer.offsetHeight * MM_PER_PX
  const groupHeaderPx = Array.from(tbody.querySelectorAll<HTMLElement>('tr.print-group-header')).map(tr => tr.offsetHeight || 16)
  const rowHeightsPx = Array.from(tbody.querySelectorAll<HTMLElement>('tr.print-data-row')).map(tr => tr.offsetHeight || 14)
  document.body.removeChild(probe)

  const pageHeightMm = settings.portrait ? 297 : 210
  const tableHeaderMm = tableHeaderPx * MM_PER_PX
  const bodyAvailableMm = Math.max(
    0,
    pageHeightMm
      - PAGE_PADDING_MM
      - headerMm
      - footerMm
      - TABLE_TOP_GAP_MM
      - tableHeaderMm
      - PAGE_SAFETY_MM,
  )
  const rowHeightsMm = rowHeightsPx.map(heightPx => Math.max(heightPx, 14) * MM_PER_PX)
  const groupHeightsMm = groupHeaderPx.map(heightPx => Math.max(heightPx, 14) * MM_PER_PX)
  const fillerRowMm = medianHeightMm(rowHeightsMm)
  // 同组拆分时用作「当前页是否还放得下一行」的判定阈值
  const minRowMm = Math.max(
    Math.min(...rowHeightsMm.filter(heightMm => Number.isFinite(heightMm))),
    14 * MM_PER_PX,
  )

  interface PageState {
    groups: PrintGroup[]
    usedBodyMm: number
    startRowIndex: number
  }
  const pages: PageState[] = []
  let current: PageState | null = null
  let rowCursor = 0
  let startRowIndex = 0

  function ensurePage(needMm: number) {
    if (!current || (current.usedBodyMm > 0 && current.usedBodyMm + needMm > bodyAvailableMm)) {
      current = { groups: [], usedBodyMm: 0, startRowIndex }
      pages.push(current)
    }
  }

  groups.forEach((group, gIndex) => {
    const headerMm = groupHeightsMm[gIndex]
    const groupRowsMm = group.rows.map((_, i) => rowHeightsMm[rowCursor + i])
    const groupHeight = headerMm + groupRowsMm.reduce((sum, h) => sum + h, 0)

    if (groupHeight <= bodyAvailableMm) {
      // 整组放得下：优先同页，放不下则整体换页
      ensurePage(groupHeight)
      current!.groups.push({ customer: group.customer, rows: [...group.rows] })
      current!.usedBodyMm += groupHeight
      rowCursor += group.rows.length
      startRowIndex += group.rows.length
    } else {
      // 整组超过一页：按行拆分，续页重复组头
      let i = 0
      // 上一块是因为「下一行放不下」才结束的 → 剩余行必须换页。
      // 否则会在同一页再开一个同客户组头（「客户：大明 共 8 条」+「客户：大明 共 1 条」）。
      let forceNewPage = false
      while (i < group.rows.length) {
        // 若当前页连「组头 + 最小一行」都放不下，开新页，避免同页出现两个同组小块（视觉变两个组头）
        if (
          !current ||
          forceNewPage ||
          (current.usedBodyMm > 0 && current.usedBodyMm + headerMm + minRowMm > bodyAvailableMm)
        ) {
          current = { groups: [], usedBodyMm: 0, startRowIndex }
          pages.push(current)
          forceNewPage = false
        }
        const chunk: any[] = []
        let used = current!.usedBodyMm + headerMm
        while (i < group.rows.length) {
          // 主行 + 它的客户矮行作为一个整体，不拆开
          let j = i + 1
          while (j < group.rows.length && group.rows[j]?._printSubRow) j++
          let blockMm = 0
          for (let k = i; k < j; k++) blockMm += rowHeightsMm[rowCursor + (k - i)]
          if (used + blockMm > bodyAvailableMm && chunk.length) break
          for (let k = i; k < j; k++) {
            chunk.push(group.rows[k])
            used += rowHeightsMm[rowCursor]
            rowCursor++
          }
          i = j
        }
        if (!chunk.length) {
          // 单行比整页还高：强制放入（允许溢出截断，避免死循环）
          chunk.push(group.rows[i])
          used += rowHeightsMm[rowCursor]
          i++
          rowCursor++
        }
        current!.groups.push({ customer: group.customer, rows: chunk })
        current!.usedBodyMm = used
        startRowIndex += chunk.length
        if (i < group.rows.length) forceNewPage = true
      }
    }
  })

  return pages.map((page) => {
    const flattened = page.groups.flatMap(group => group.rows)
    const remainingMm = Math.max(0, bodyAvailableMm - page.usedBodyMm)
    const fillerRows = Math.max(0, Math.floor(remainingMm / fillerRowMm))
    return {
      groups: page.groups,
      rows: flattened,
      startRowIndex: page.startRowIndex,
      fillerRows,
      fillerRowHeightMm: fillerRows ? remainingMm / fillerRows : 0,
    }
  })
}

export function usePrint() {
  const { getPageSettings } = usePrintSettings()
  const currentPageKey = ref('')

  async function prepareState(
    pageKey: string,
    data: any[],
    columns: PrintColumn[],
    opts: PrintOptions = {},
  ) {
    // 浅拷贝打印数据并在拷贝上做外部 ID 简写（按客户去公共前后缀），不污染调用方原始数据。
    const printData = data.map(row => ({ ...row }))
    const pageSettings = getPageSettings(pageKey)
    if (pageSettings.shortenExternalId) {
      shortenExternalIds(printData)
    }
    rows.value = printData
    title.value = opts.title || '数据明细表'
    printTime.value = formatNow()
    currentPageKey.value = pageKey
    const enabledFields = pageSettings.enabledFields
    enabledColumns.value = columns.filter(column => enabledFields.includes(column.field))
    await nextTick()
    paginatedPages.value = opts.groupBy
      ? measureAndPaginateGrouped(printData, enabledColumns.value, pageSettings, opts.groupBy)
      : measureAndPaginate(printData, enabledColumns.value, pageSettings)
    // 页面渲染完成后：样品图铺满单元格（必要时旋转 90°），必须在 window.print() 之前完成
    await nextTick()
    await fitPrintSampleImages()
    await nextTick()
  }

  function print(pageKey: string, data: any[], columns: PrintColumn[], opts: PrintOptions = {}) {
    if (!data.length) {
      MessagePlugin.warning('没有可打印的数据')
      return
    }
    void prepareState(pageKey, data, columns, opts).then(() => {
      applyPageSize(getPageSettings(pageKey).portrait)
      requestAnimationFrame(() => {
        // macOS WKWebView 不支持 window.print()：改走 Tauri 原生打印（NSPrintOperation）
        if (/Mac/i.test(navigator.platform || navigator.userAgent)) {
          invoke('print_current_webview').catch(error => {
            MessagePlugin.error('打印失败：' + (error instanceof Error ? error.message : String(error)))
          })
          return
        }
        window.print()
      })
    })
  }

  async function exportPdf(pageKey: string, data: any[], columns: PrintColumn[], opts: PrintOptions = {}) {
    if (!data.length) {
      MessagePlugin.warning('没有可导出的数据')
      return
    }
    await prepareState(pageKey, data, columns, opts)
    isRendering.value = true
    await nextTick()
    const area = prepareArea()
    area.classList.add('is-rendering')
    try {
      const pageEls = Array.from(area.querySelectorAll<HTMLElement>('.print-page'))
      if (!pageEls.length) {
        MessagePlugin.warning('没有可导出的页面')
        return
      }
      const pageSettings = getPageSettings(pageKey)
      const pdf = new jsPDF({
        orientation: pageSettings.portrait ? 'portrait' : 'landscape',
        unit: 'mm',
        format: 'a4',
      })
      const pageWidth = pageSettings.portrait ? 210 : 297
      const pageHeight = pageSettings.portrait ? 297 : 210
      for (let i = 0; i < pageEls.length; i++) {
        pageEls.forEach((el, index) => {
          el.classList.toggle('is-capture', i === index)
          el.classList.toggle('is-hidden', i !== index)
        })
        await nextTick()
        const canvas = await html2canvas(pageEls[i], {
          scale: 2,
          backgroundColor: '#ffffff',
          useCORS: true,
          logging: false,
        })
        const image = canvas.toDataURL('image/jpeg', 0.95)
        if (i > 0) pdf.addPage()
        pdf.addImage(image, 'JPEG', 0, 0, pageWidth, pageHeight)
      }
      const filename = `${title.value}-${fileStamp(printTime.value)}.pdf`
      if (isTauriEnvironment()) {
        // Tauri 桌面环境：原生保存对话框 + 直接写文件（WebView2 不支持浏览器下载弹窗）
        const filePath = await save({
          defaultPath: filename,
          filters: [{ name: 'PDF 文件', extensions: ['pdf'] }],
        })
        if (!filePath) return
        const bytes = new Uint8Array(pdf.output('arraybuffer'))
        await writeFile(filePath, bytes)
        MessagePlugin.success('PDF 导出成功')
      } else {
        // 纯浏览器预览模式：回退为浏览器下载
        pdf.save(filename)
      }
    } catch (error) {
      if (isUserCancellation(error)) return
      console.error('导出 PDF 失败', error)
      MessagePlugin.error('导出 PDF 失败，请重试')
    } finally {
      area.classList.remove('is-rendering')
      isRendering.value = false
    }
  }

  return {
    rows,
    title,
    printTime,
    isRendering,
    currentPageKey,
    paginatedPages,
    enabledColumns,
    print,
    exportPdf,
  }
}
