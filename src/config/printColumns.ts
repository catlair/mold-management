/**
 * 打印列配置：与屏幕表格解耦，独立维护打印所需的列元信息。
 * - field：行数据字段名（附件列用 _attachmentCount）
 * - label：屏幕全名（设置弹窗勾选列表展示）
 * - shortLabel：打印表头简写（屏幕表格列名保持不变）
 * - align：单元格对齐；numeric：标记为数字列触发 nowrap 防断行；format：可选单元格格式化
 */
import { toShortCode } from '../utils/punchName'

function formatPunchName(value: unknown): string {
  if (value == null || value === '') return ''
  if (Array.isArray(value)) {
    return value.map(item => formatPunchName(item)).filter(Boolean).join('、')
  }
  const text = String(value)
  return toShortCode(text) || text
}

function formatFullPunchName(value: unknown): string {
  if (value == null || value === '') return ''
  if (Array.isArray(value)) {
    return value.map(item => formatFullPunchName(item)).filter(Boolean).join('、')
  }
  return String(value)
}

/** 螺丝规格打印牙板：只显示当前主显牙板的名称，不显示其他关联牙板、机型与线径。 */
function formatScrewDieName(row: Record<string, any>): string {
  const primaryName = String(row?._diePrimaryName ?? '').trim()
  if (primaryName) return primaryName
  // 无关联解析数据时保守回退主表值，避免历史/离线数据打印为空。
  return row?.die == null ? '' : String(row.die)
}

export type PrintAlign = 'left' | 'center' | 'right'

/** 字段块里的一行：可选小标签 + 值（可走不对称公差渲染） */
export interface PrintLine {
  label?: string
  value?: string
  tolerance?: boolean
}

export interface PrintColumn {
  field: string
  label: string
  shortLabel: string
  width?: string
  align?: PrintAlign
  numeric?: boolean
  /** 以专业上下偏差形式渲染不对称公差 */
  tolerance?: boolean
  format?: (row: Record<string, any>) => string
  /** 字段块（多行「标签 值」）：有值时优先于 format / tolerance */
  lines?: (row: Record<string, any>) => PrintLine[]
  /** 图片列：返回图片 URL（data URL），空则留空 */
  image?: (row: Record<string, any>) => string | undefined
  /** 该列包含外部ID（打印设置里是否显示「外部ID 简写」开关） */
  usesExternalId?: boolean
}

export function formatCell(row: Record<string, any>, column: PrintColumn): string {
  if (column.format) return column.format(row)
  const value = row?.[column.field]
  return value == null || value === '' ? '' : String(value)
}

const textOf = (value: unknown): string => (value == null ? '' : String(value))

/**
 * 螺丝规格打印列（字段块版式）：一行 = 规格 × 客户编号。
 * 每列是一个信息块（块内多行「标签 值」），首列是样品图；不再有「附件数」列（无意义）。
 * 宽度合计 185mm，适配 A4 竖向。
 */
export const screwSpecPrintColumns: PrintColumn[] = [
  {
    field: 'sampleImage',
    label: '样品图',
    shortLabel: '图',
    align: 'center',
    width: '20mm',
    image: row => (row?._sampleImageUrl ? String(row._sampleImageUrl) : ''),
  },
  {
    field: 'specInfo',
    label: '规格（名称/头型/牙型）',
    shortLabel: '规格',
    align: 'center',
    width: '30mm',
    lines: row => [
      { value: textOf(row?.name) },
      { label: '头型', value: textOf(row?.headType) },
      { label: '牙型', value: textOf(row?.threadType) },
    ],
  },
  {
    field: 'dimensions',
    label: '尺寸（头/垫片大小、头高、长度、牙径、光钉长度）',
    shortLabel: '尺寸',
    align: 'center',
    width: '50mm',
    lines: row => [
      { label: '头/垫', value: textOf(row?.headSize), tolerance: true },
      { label: '头高', value: textOf(row?.headHeight), tolerance: true },
      { label: '长度', value: textOf(row?.length), tolerance: true },
      { label: '牙径', value: textOf(row?.threadDiameter), tolerance: true },
      { label: '光钉', value: textOf(row?.shankLength), tolerance: true },
    ],
  },
  {
    field: 'tooling',
    label: '冲头 / 牙板',
    shortLabel: '冲头/牙板',
    align: 'center',
    width: '28mm',
    lines: row => [
      { label: '冲头', value: formatPunchName(row?._punchPrimaryName ?? row?.punch) },
      { label: '牙板', value: formatScrewDieName(row) },
    ],
  },
  {
    field: 'material',
    label: '线材 / 电镀',
    shortLabel: '线材/电镀',
    align: 'center',
    width: '20mm',
    lines: row => [
      { label: '线材', value: textOf(row?.wireMaterial) },
      { label: '电镀', value: textOf(row?.plating) },
    ],
  },
  {
    field: 'customerInfo',
    label: '客户 / 编号 / 备注',
    shortLabel: '客户/编号',
    align: 'center',
    width: '37mm',
    usesExternalId: true,
    lines: row => {
      const cust = textOf(row?.customerInventoryCode)
      // 客户库存码优先：填写则用它替代外部ID（不并入外部ID），否则退回外部ID
      const externalId = (() => {
        const hasShort = row?._extShort != null && row._extShort !== ''
        return hasShort ? String(row._extShort) : textOf(row?.externalId)
      })()
      const main = cust ? cust : externalId
      return [
        { label: '客户', value: textOf(row?.customer) },
        { label: '编号', value: main },
        { label: '备注', value: textOf(row?.remark) },
      ]
    },
  },
]

export const diePrintColumns: PrintColumn[] = [
  { field: 'name', label: '牙板名称', shortLabel: '名称', align: 'center', width: '26mm' },
  { field: 'machineType', label: '机型', shortLabel: '机型', align: 'center', width: '16mm' },
  { field: 'wireDiameter', label: '线径', shortLabel: '线径', align: 'center', width: '16mm', numeric: true },
  { field: 'safetyStock', label: '安全库存', shortLabel: '安全库存', align: 'center', width: '18mm', numeric: true },
  { field: 'currentStock', label: '当前库存', shortLabel: '当前库存', align: 'center', width: '18mm', numeric: true },
  { field: 'status', label: '库存状态', shortLabel: '状态', align: 'center', width: '16mm' },
  { field: 'remark', label: '备注', shortLabel: '备注', align: 'left', width: '24mm' },
]

export const punchPrintColumns: PrintColumn[] = [
  { field: 'name', label: '冲头名称', shortLabel: '名称', align: 'center', width: '26mm', format: row => formatFullPunchName(row?.name) },
  { field: 'spec', label: '规格', shortLabel: '规格', align: 'center', width: '14mm' },
  { field: 'material', label: '材质', shortLabel: '材质', align: 'center', width: '16mm' },
  { field: 'safetyStock', label: '安全库存', shortLabel: '安全库存', align: 'center', width: '18mm', numeric: true },
  { field: 'currentStock', label: '当前库存', shortLabel: '当前库存', align: 'center', width: '18mm', numeric: true },
  { field: 'status', label: '库存状态', shortLabel: '状态', align: 'center', width: '16mm' },
  { field: 'remark', label: '备注', shortLabel: '备注', align: 'left', width: '24mm' },
]

export const screwSpecPrintColumnFields = screwSpecPrintColumns.map(column => column.field)
export const diePrintColumnFields = diePrintColumns.map(column => column.field)
export const punchPrintColumnFields = punchPrintColumns.map(column => column.field)

/** 打印页面注册表：页面 key → 该页面可打印的列定义 */
export const PRINT_COLUMN_SETS: Record<string, PrintColumn[]> = {
  screwSpec: screwSpecPrintColumns,
  die: diePrintColumns,
  punch: punchPrintColumns,
}