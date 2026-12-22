// Web 端 Excel 导出/导入（改用 exceljs 以获得与桌面端一致的中文表头 + 样式）。
// 列定义（表头/字段/顺序）统一来自 src/config/exportSheets.ts，与桌面端 SHEETS 对齐。
import ExcelJS from 'exceljs'
import { EXPORT_SHEETS, EXPORT_GROUP_SHEETS } from '../config/exportSheets'
import { toShortCode } from '../utils/punchName'
import { webGetAll, tableOf } from './crud'
import { getSupabase } from './supabaseClient'
import { setTableRows } from './cache'

// 分组定义统一在 src/config/exportSheets.ts（与桌面端 excel.rs EXPORT_GROUPS 对齐）；
// 此处按旧名字再导出，兼容既有引用。
export const GROUP_SHEETS: Record<string, string[]> = EXPORT_GROUP_SHEETS

// 兼容旧引用（不再被新导出逻辑使用）。
export const COL_HEADER_CN: Record<string, string> = {
  id: '内部ID', name: '名称', spec: '规格', material: '材质', safetyStock: '安全库存', remark: '备注',
  punchId: '冲头ID', quantity: '数量', orderDate: '订单日期', status: '状态', user: '领用人', useDate: '领用日期',
  screwSpecId: '螺丝规格ID', isPrimary: '是否主冲', currentStock: '当前库存',
  dieId: '牙板ID', machineType: '机型', wireDiameter: '线径', beltId: '皮带ID', machine: '机型',
  mainMoldId: '主模具ID', holeDiameter: '孔径', scissorId: '剪刀ID', diameter: '直径', upperPunchId: '上冲ID',
  customer: '客户名', externalId: '外部ID', customerInventoryCode: '客户库存码', headType: '螺丝头型',
  threadType: '牙型', die: '牙板', headSize: '头/垫片大小', headHeight: '头高', length: '长度',
  threadDiameter: '牙径', shankLength: '光钉长度', wireMaterial: '线材', plating: '电镀',
}

// 样式常量（与桌面端 src-tauri/src/excel.rs 一致）。
const HEADER_BG = 'FF2F5B9E' // 深蓝（桌面端）RGB(0x2F,0x5B,0x9E)
const HEADER_BORDER = 'FFB8C7E0'
const DATA_BORDER = 'FFD0D8E8'
const ALT_BG = 'FFDEEBF7' // 交替行浅蓝（桌面端）RGB(0xDE,0xEB,0xF7)

function border(color: string): ExcelJS.Borders {
  const side: ExcelJS.Border = { style: 'thin', color: { argb: color } }
  return { top: side, left: side, bottom: side, right: side } as ExcelJS.Borders
}

function cellToStr(cell: ExcelJS.Cell): string {
  const v = cell.value
  if (v == null) return ''
  if (typeof v === 'string') return v
  if (typeof v === 'number') return String(v)
  if (typeof v === 'boolean') return v ? '1' : '0'
  if (v instanceof Date) return v.toISOString().slice(0, 10)
  if (typeof v === 'object' && 'text' in (v as any)) return (v as any).text ?? ''
  return String(v)
}

function byteLen(s: string): number {
  let n = 0
  for (const ch of s) n += ch.charCodeAt(0) > 255 ? 2 : 1
  return n
}

async function buildPunchMap(): Promise<Record<string, string>> {
  const punches = await webGetAll('冲头信息表')
  const rels = await webGetAll('冲头-螺丝规格关联')
  const names = new Map<string, string>()
  for (const p of punches) {
    const code = toShortCode(String(p.name ?? '')) ?? String(p.name ?? '')
    const spec = p.spec ? ` ${String(p.spec)}` : ''
    names.set(String(p.id), (code + spec).trim())
  }
  const bySpec = new Map<string, string[]>()
  for (const r of rels) {
    const code = names.get(String(r.punchId))
    if (!code) continue
    const arr = bySpec.get(String(r.screwSpecId)) ?? []
    arr.push(code)
    bySpec.set(String(r.screwSpecId), arr)
  }
  const map: Record<string, string> = {}
  for (const [specId, arr] of bySpec) {
    const uniq = Array.from(new Set(arr))
    map[specId] = uniq.length > 5 ? uniq.slice(0, 5).join(' ') + ' …' : uniq.join(' ')
  }
  return map
}

// WASM 模块懒加载单例（与 stock.ts 同一模式，vite-plugin-wasm 处理 .wasm 文件）。
interface ExcelWasm {
  export_group_xlsx: (json: string) => Uint8Array
  list_excel_sheets: (bytes: Uint8Array) => string
  parse_import_xlsx: (bytes: Uint8Array, selections: string) => string
}

let wasmReady: Promise<ExcelWasm | null> | null = null

function loadWasm(): Promise<ExcelWasm | null> {
  if (wasmReady) return wasmReady
  wasmReady = (async () => {
    try {
      const mod = await import('../../../core/pkg/mold_core.js')
      await mod.default()
      return mod
    } catch (e) {
      console.warn('[excel] WASM 模块加载失败，回退 exceljs', e)
      return null
    }
  })()
  return wasmReady
}

/**
 * 导出分组 Excel。
 * 优先调用 Rust 核心库 WASM（core/excel_export，与桌面端同一份 rust_xlsxwriter 逻辑），
 * 保证 Web 导出的 Excel 与桌面端完全一致；WASM 不可用时回退 exceljs。
 */
export async function exportGroupXlsx(groupName: string): Promise<Blob> {
  const sheets = GROUP_SHEETS[groupName] ?? []
  if (sheets.length === 0) throw new Error(`未知导出分组: ${groupName}`)

  // 收集本分组各表行数据 + 螺丝规格表冲头列依赖的两张表。
  const tables: Record<string, Record<string, string>[]> = {}
  for (const sheetName of sheets) {
    tables[sheetName] = await webGetAll(sheetName)
  }
  if (sheets.includes('螺丝规格表')) {
    tables['冲头信息表'] = await webGetAll('冲头信息表')
    tables['冲头-螺丝规格关联'] = await webGetAll('冲头-螺丝规格关联')
  }

  try {
    const wasm = await loadWasm()
    if (wasm && typeof wasm.export_group_xlsx === 'function') {
      const bytes = wasm.export_group_xlsx(JSON.stringify({ group: sheets, tables }))
      // TS 5.7 下 Uint8Array<ArrayBufferLike> 与 BlobPart 不兼容，显式桥接。
      return new Blob([bytes as unknown as BlobPart], {
        type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      })
    }
  } catch (e) {
    console.warn('[excel] WASM 导出失败，回退 exceljs', e)
  }
  return exportGroupXlsxTs(sheets)
}

/** 回退实现：exceljs 生成（表头/样式与桌面端对齐，列宽等细节存在微小差异）。 */
async function exportGroupXlsxTs(sheets: string[]): Promise<Blob> {
  const workbook = new ExcelJS.Workbook()
  workbook.creator = '模具管理系统'
  workbook.created = new Date()

  for (const sheetName of sheets) {
    const cols = EXPORT_SHEETS[sheetName]
    if (!cols) continue
    const rows = await webGetAll(sheetName)
    const ws = workbook.addWorksheet(sheetName.slice(0, 31))
    ws.views = [{ state: 'frozen', ySplit: 1 }]

    // 表头：深蓝底、白字、加粗、居中、边框。
    const headerRow = ws.addRow(cols.map((c) => c.header))
    headerRow.height = 22
    headerRow.eachCell((cell) => {
      cell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: HEADER_BG } }
      cell.font = { color: { argb: 'FFFFFFFF' }, bold: true, size: 11 }
      cell.alignment = { vertical: 'middle', horizontal: 'center', wrapText: false }
      cell.border = border(HEADER_BORDER)
    })

    const punchMap = sheetName === '螺丝规格表' ? await buildPunchMap() : null

    for (const [i, row] of rows.entries()) {
      const values = cols.map((c) => {
        if (c.key === 'punch' && punchMap) return punchMap[String(row['id'])] || ''
        const v = row[c.key]
        return v == null ? '' : String(v)
      })
      const dataRow = ws.addRow(values)
      dataRow.height = 18
      const fill = i % 2 === 1 ? { type: 'pattern' as const, pattern: 'solid' as const, fgColor: { argb: ALT_BG } } : undefined
      dataRow.eachCell((cell) => {
        cell.alignment = { vertical: 'middle', horizontal: 'center', wrapText: false }
        cell.border = border(DATA_BORDER)
        if (fill) cell.fill = fill
      })
    }

    // 自适应列宽（中文按 2 计），限制 8~40。
    for (let i = 0; i < cols.length; i++) {
      let max = byteLen(cols[i].header)
      for (const row of rows) {
        const v = row[cols[i].key]
        if (v == null) continue
        const len = byteLen(String(v))
        if (len > max) max = len
      }
      const col = ws.getColumn(i + 1)
      col.width = Math.min(40, Math.max(8, max + 2))
    }
  }

  const buffer = await workbook.xlsx.writeBuffer()
  return new Blob([buffer], {
    type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  })
}

// 读取 xlsx：按中文表头映射回英文字段，返回 { sheetName, rows }（rows 的 key 为英文字段）。
// 优先 WASM（与桌面端同一份 calamine 识别/映射逻辑），失败回退 exceljs。
export async function parseXlsxFile(file: File): Promise<{ sheetName: string; rows: Record<string, string>[] }[]> {
  try {
    const wasm = await loadWasm()
    if (wasm && typeof wasm.list_excel_sheets === 'function') {
      const bytes = new Uint8Array(await file.arrayBuffer())
      const infos = JSON.parse(wasm.list_excel_sheets(bytes)) as { name: string; table: string }[]
      if (!infos.length) throw new Error('Excel 文件中没有可识别的业务表')
      const selections = infos.map((i) => ({ excel_sheet: i.name, table: i.table }))
      const parsed = JSON.parse(wasm.parse_import_xlsx(bytes, JSON.stringify(selections))) as Record<
        string,
        Record<string, string>[]
      >
      return infos.map((i) => ({ sheetName: i.table, rows: parsed[i.table] ?? [] }))
    }
  } catch (e) {
    console.warn('[excel] WASM 导入解析失败，回退 exceljs', e)
  }
  return parseXlsxFileTs(file)
}

/** 回退实现：exceljs 读取（识别/映射规则与桌面端对齐，但仅按表名精确匹配）。 */
async function parseXlsxFileTs(file: File): Promise<{ sheetName: string; rows: Record<string, string>[] }[]> {
  const buf = await file.arrayBuffer()
  const workbook = new ExcelJS.Workbook()
  await workbook.xlsx.load(buf)
  const result: { sheetName: string; rows: Record<string, string>[] }[] = []
  for (const ws of workbook.worksheets) {
    const sheetName = ws.name
    const cols = EXPORT_SHEETS[sheetName]
    if (!cols) continue
    const rows: Record<string, string>[] = []
    for (let r = 2; r <= ws.rowCount; r++) {
      const row = ws.getRow(r)
      const obj: Record<string, string> = {}
      let has = false
      cols.forEach((c, idx) => {
        const v = cellToStr(row.getCell(idx + 1))
        if (v !== '') has = true
        obj[c.key] = v
      })
      if (has) rows.push(obj)
    }
    if (rows.length) result.push({ sheetName, rows })
  }
  return result
}

/**
 * 导入（整表替换，与桌面端 `replace_all_in_tx` 同语义）：
 * 批量 upsert 新行 → 删除云端多出的旧行 → 本地持库整表覆盖。
 * 要求在线执行：删除/写入任一步失败立即报错（不做离线队列，
 * 避免删除队列在联网后误删新导入的数据）。
 */
export async function importXlsxRows(
  parsed: { sheetName: string; rows: Record<string, string>[] }[],
): Promise<{ sheet: string; total: number; ok: number; failed: number }[]> {
  const result: { sheet: string; total: number; ok: number; failed: number }[] = []
  for (const { sheetName, rows } of parsed) {
    try {
      const en = tableOf(sheetName)
      const supabase = getSupabase()
      const normalized: Record<string, string>[] = rows.map((r) => ({ ...r, updated_at: new Date().toISOString() }))
      // 1) 云端批量 upsert 新行（先写：失败时旧数据原样保留，绝不出现「已清空但没写进去」）
      if (normalized.length) {
        const { error: insErr } = await supabase.from(en).upsert(normalized, { onConflict: 'id' })
        if (insErr) throw insErr
      }
      // 2) 删除云端不在本次导入中的旧行（先查 id 再按 id 删，避免超长 not.in 过滤条件）
      const { data: idRows, error: idErr } = await supabase.from(en).select('id')
      if (idErr) throw idErr
      const incomingIds = new Set(normalized.map((r) => String(r.id)))
      const staleIds = (idRows ?? [])
        .map((r: any) => String(r.id))
        .filter((rid: string) => !incomingIds.has(rid))
      if (staleIds.length) {
        const { error: delErr } = await supabase.from(en).delete().in('id', staleIds)
        if (delErr) throw delErr
      }
      // 3) 本地持库整表覆盖
      await setTableRows(sheetName, normalized)
      result.push({ sheet: sheetName, total: rows.length, ok: rows.length, failed: 0 })
    } catch (e) {
      console.warn(`[excel] 整表替换失败 ${sheetName}`, e)
      result.push({ sheet: sheetName, total: rows.length, ok: 0, failed: rows.length })
    }
  }
  return result
}
