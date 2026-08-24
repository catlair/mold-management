// Web 版 Excel 导入导出（SheetJS）：
// - exportGroupXlsx：把某分组（如「冲头」）的全部业务表导出为多 sheet 工作簿，Blob 下载。
// - importXlsx：解析上传的 .xlsx，按表头匹配列写入 Supabase（upsert）。
// 与桌面端 excel.rs 的导出分组结构对齐（EXPORT_GROUPS）。
import * as XLSX from 'xlsx'
import { webTableEn, webGetAll, webUpdate, webLogOperation } from './crud'

// 导出分组（与 Rust excel.rs EXPORT_GROUPS 一致）。
export const WEB_EXPORT_GROUPS: { name: string; sheets: string[] }[] = [
  { name: '螺丝规格', sheets: ['螺丝规格表'] },
  { name: '冲头', sheets: ['冲头信息表', '冲头入库记录', '冲头领用记录', '冲头-螺丝规格关联', '冲头库存汇总'] },
  { name: '牙板', sheets: ['牙板信息表', '牙板入库记录', '牙板领用记录', '牙板-螺丝规格关联', '牙板库存汇总'] },
  { name: '皮带', sheets: ['皮带信息表', '皮带入库记录', '皮带使用记录', '皮带库存汇总'] },
  { name: '主模具', sheets: ['主模具信息表', '主模具入库记录', '主模具使用记录', '主模具-线材关联', '主模具库存汇总'] },
  { name: '剪刀', sheets: ['剪刀信息表', '剪刀入库记录', '剪刀使用记录', '剪刀-线材关联', '剪刀库存汇总'] },
  { name: '上冲', sheets: ['上冲信息表', '上冲入库记录', '上冲使用记录', '上冲-线材关联', '上冲库存汇总'] },
]

// 中文表头映射（对齐 Rust excel.rs SHEETS 定义，便于阅读）。未覆盖的列回退用原列名。
const COL_HEADER_CN: Record<string, string> = {
  id: 'ID',
  name: '名称',
  spec: '规格',
  model: '型号',
  punchId: '冲头ID',
  dieId: '牙板ID',
  beltId: '皮带ID',
  mainMoldId: '主模具ID',
  scissorId: '剪刀ID',
  upperPunchId: '上冲ID',
  screwSpecId: '螺丝规格ID',
  quantity: '数量',
  status: '状态',
  unit: '单位',
  safetyStock: '安全库存',
  safety_stock: '安全库存',
  currentStock: '当前库存',
  current_stock: '当前库存',
  remark: '备注',
  notes: '备注',
  createdAt: '创建时间',
  created_at: '创建时间',
  updatedAt: '更新时间',
  updated_at: '更新时间',
}

function cnHeader(key: string): string {
  return COL_HEADER_CN[key] ?? key
}

/** 拉取某业务表数据（camelCase）。 */
async function fetchSheetRows(sheetName: string): Promise<any[]> {
  return webGetAll(sheetName)
}

/** 导出分组为 Excel 工作簿（多 sheet），返回 Blob。 */
export async function exportGroupXlsx(groupName: string): Promise<Blob> {
  const group = WEB_EXPORT_GROUPS.find((g) => g.name === groupName)
  if (!group) throw new Error(`未知分组: ${groupName}`)

  const wb = XLSX.utils.book_new()
  for (const sheetName of group.sheets) {
    const rows = await fetchSheetRows(sheetName)
    const aoa: (string | number)[][] = []
    if (rows.length > 0) {
      const cols = Object.keys(rows[0])
      aoa.push(cols.map(cnHeader))
      for (const row of rows) {
        aoa.push(cols.map((c) => (row[c] ?? '') as string | number))
      }
    } else {
      // 空表也保留表头占位（至少一列 id）。
      aoa.push([cnHeader('id'), cnHeader('name')])
    }
    const ws = XLSX.utils.aoa_to_sheet(aoa)
    // 列宽自适应（近似）
    ws['!cols'] = (aoa[0] ?? []).map(() => ({ wch: 16 }))
    XLSX.utils.book_append_sheet(wb, ws, sheetName)
  }

  const out = XLSX.write(wb, { bookType: 'xlsx', type: 'array' })
  return new Blob([out], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' })
}

/** 触发浏览器下载 Blob（文件名带时间戳）。 */
export function downloadBlob(blob: Blob, filename: string): void {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  a.remove()
  URL.revokeObjectURL(url)
}

/** 解析上传的 .xlsx/.xls 文件，返回各 sheet 的 [表名, 行数组]。 */
export async function parseXlsxFile(file: File): Promise<{ sheetName: string; rows: Record<string, unknown>[] }[]> {
  const buf = await file.arrayBuffer()
  const wb = XLSX.read(buf, { type: 'array' })
  const result: { sheetName: string; rows: Record<string, unknown>[] }[] = []
  for (const sheetName of wb.SheetNames) {
    if (!(sheetName in webTableEn)) continue // 跳过未知 sheet
    const ws = wb.Sheets[sheetName]
    const rows = XLSX.utils.sheet_to_json<Record<string, unknown>>(ws, { defval: '' })
    result.push({ sheetName, rows })
  }
  return result
}

/** 导入：把解析的行 upsert 进 Supabase（last-write-wins），返回每表导入条数。 */
export async function importXlsxRows(
  sheets: { sheetName: string; rows: Record<string, unknown>[] }[],
): Promise<Record<string, number>> {
  const summary: Record<string, number> = {}
  for (const { sheetName, rows } of sheets) {
    const en = webTableEn[sheetName]
    if (!en || rows.length === 0) continue
    let count = 0
    for (const row of rows) {
      const id = row['id'] ? String(row['id']) : undefined
      if (!id) continue // 无 id 行跳过（桌面端也要求 id 存在）
      await webUpdate(sheetName, id, row)
      count++
    }
    summary[sheetName] = count
    await webLogOperation({
      table_name: en,
      operation: 'import',
      record_id: '',
      summary: `Web 导入 ${count} 条`,
    })
  }
  return summary
}
