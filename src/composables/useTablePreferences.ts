import { computed, reactive } from 'vue'
import { tableDefinitionMap, type TableColumnDefinition } from '../config/tableCatalog'

export interface ColumnPreference {
  visible: boolean
  sortable: boolean
  filterable: boolean
  width?: number
}

export type TablePreferenceState = Record<string, Record<string, ColumnPreference>>

export interface TablePreferencesExportFile {
  kind: 'mold-management-table-preferences'
  version: 1
  exportedAt: string
  preferences: TablePreferenceState
}

export interface TablePreferencesImportResult {
  preferences: TablePreferenceState
  tableCount: number
  columnCount: number
  ignoredTableCount: number
  ignoredColumnCount: number
}

const STORAGE_KEY = 'mold-management.table-preferences.v1'

// 列宽合法区间。与导入校验（validateColumnPreference）一致。
const WIDTH_MIN = 60
const WIDTH_MAX = 4000

function defaultPreference(column: TableColumnDefinition): ColumnPreference {
  return {
    visible: column.defaultVisible !== false,
    sortable: column.canSort === false ? false : column.defaultSortable === true,
    filterable: column.canFilter === false ? false : column.defaultFilterable === true,
  }
}

function loadPreferences(): TablePreferenceState {
  if (typeof window === 'undefined') return {}
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY)
    const parsed = raw ? (JSON.parse(raw) as TablePreferenceState) : {}
    const cleaned = sanitizeState(parsed)
    const cleanedJson = JSON.stringify(cleaned)
    // 若原始数据含脏值（如超大宽度），把净化后的结果回写，避免下次再被读到
    if (cleanedJson !== JSON.stringify(parsed)) {
      window.localStorage.setItem(STORAGE_KEY, cleanedJson)
    }
    return cleaned
  } catch {
    return {}
  }
}

const preferences = reactive<TablePreferenceState>(loadPreferences())

function persist() {
  if (typeof window === 'undefined') return
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(preferences))
}

function replacePreferences(next: TablePreferenceState) {
  if (typeof window === 'undefined') return
  const serialized = JSON.stringify(next)
  window.localStorage.setItem(STORAGE_KEY, serialized)
  for (const tableId of Object.keys(preferences)) delete preferences[tableId]
  for (const [tableId, columns] of Object.entries(next)) preferences[tableId] = columns
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

function validateColumnPreference(value: unknown, tableId: string, columnId: string): ColumnPreference {
  if (!isRecord(value)) throw new Error(`表格 ${tableId} 的列 ${columnId} 配置格式无效`)
  for (const key of ['visible', 'sortable', 'filterable'] as const) {
    if (typeof value[key] !== 'boolean') throw new Error(`表格 ${tableId} 的列 ${columnId} 缺少有效的 ${key} 配置`)
  }
  if (value.width != null && (!Number.isFinite(value.width) || Number(value.width) < 60 || Number(value.width) > 4000)) {
    throw new Error(`表格 ${tableId} 的列 ${columnId} 宽度必须在 60 至 4000 之间`)
  }
  return {
    visible: value.visible as boolean,
    sortable: value.sortable as boolean,
    filterable: value.filterable as boolean,
    ...(value.width == null ? {} : { width: Math.round(Number(value.width)) }),
  }
}

// 列宽合法区间。与导入校验（validateColumnPreference）一致。
// 超出区间视为脏数据，返回 undefined 让列回退到模板的 width 属性或默认值。
function sanitizeWidth(width: unknown): number | undefined {
  if (width == null) return undefined
  const n = Number(width)
  if (!Number.isFinite(n) || n < WIDTH_MIN || n > WIDTH_MAX) return undefined
  return Math.round(n)
}

// 净化整份偏好数据，剔除/修正非法宽度，并把可见性等字段统一为布尔，避免脏 localStorage 把表格撑爆。
function sanitizeState(state: TablePreferenceState): TablePreferenceState {
  const next: TablePreferenceState = {}
  for (const [tableId, rawColumns] of Object.entries(state || {})) {
    const cleanedColumns: Record<string, ColumnPreference> = {}
    for (const [columnId, raw] of Object.entries(rawColumns || {})) {
      if (!isRecord(raw)) continue
      const width = sanitizeWidth(raw.width)
      cleanedColumns[columnId] = {
        visible: raw.visible === true,
        sortable: raw.sortable === true,
        filterable: raw.filterable === true,
        ...(width != null ? { width } : {}),
      }
    }
    if (Object.keys(cleanedColumns).length) next[tableId] = cleanedColumns
  }
  return next
}

export function createTablePreferencesExport(): TablePreferencesExportFile {
  const exportedPreferences: TablePreferenceState = {}
  for (const [tableId, table] of tableDefinitionMap) {
    exportedPreferences[tableId] = Object.fromEntries(
      table.columns.map(column => [column.id, getColumnPreference(tableId, column.id)]),
    )
  }
  return {
    kind: 'mold-management-table-preferences',
    version: 1,
    exportedAt: new Date().toISOString(),
    preferences: exportedPreferences,
  }
}

export function parseTablePreferencesImport(raw: string): TablePreferencesImportResult {
  let document: unknown
  try {
    document = JSON.parse(raw)
  } catch {
    throw new Error('文件不是有效的 JSON 配置文件')
  }
  if (!isRecord(document) || document.kind !== 'mold-management-table-preferences') {
    throw new Error('文件类型不正确，请选择由本系统导出的表格配置文件')
  }
  if (document.version !== 1) throw new Error(`不支持的配置版本：${String(document.version)}`)
  if (!isRecord(document.preferences)) throw new Error('配置文件缺少 preferences 数据')

  const imported: TablePreferenceState = {}
  let columnCount = 0
  let ignoredTableCount = 0
  let ignoredColumnCount = 0

  for (const [tableId, rawColumns] of Object.entries(document.preferences)) {
    const table = tableDefinitionMap.get(tableId)
    if (!table) {
      ignoredTableCount += 1
      continue
    }
    if (!isRecord(rawColumns)) throw new Error(`表格 ${tableId} 的配置格式无效`)
    const knownColumns = new Map(table.columns.map(column => [column.id, column]))
    const importedColumns: Record<string, ColumnPreference> = {}
    for (const [columnId, rawPreference] of Object.entries(rawColumns)) {
      const definition = knownColumns.get(columnId)
      if (!definition) {
        ignoredColumnCount += 1
        continue
      }
      const preference = validateColumnPreference(rawPreference, tableId, columnId)
      if (definition.canSort === false) preference.sortable = false
      if (definition.canFilter === false) preference.filterable = false
      importedColumns[columnId] = preference
      columnCount += 1
    }
    imported[tableId] = importedColumns
  }

  if (!Object.keys(imported).length || !columnCount) throw new Error('配置文件中没有当前版本可识别的表格列配置')
  return {
    preferences: imported,
    tableCount: Object.keys(imported).length,
    columnCount,
    ignoredTableCount,
    ignoredColumnCount,
  }
}

export function applyTablePreferencesImport(result: TablePreferencesImportResult) {
  replacePreferences(result.preferences)
}

function getColumnPreference(tableId: string, columnId: string): ColumnPreference {
  const definition = tableDefinitionMap.get(tableId)?.columns.find(item => item.id === columnId)
  const fallback: ColumnPreference = definition
    ? defaultPreference(definition)
    : { visible: true, sortable: false, filterable: false }
  const stored = preferences[tableId]?.[columnId]
  if (!stored) return fallback
  return {
    ...fallback,
    ...stored,
    // 应用侧兜底：脏宽度（读入时未净化到）回退，保证渲染宽度合法
    width: sanitizeWidth(stored.width),
  }
}

function ensureTablePreference(tableId: string) {
  const table = tableDefinitionMap.get(tableId)
  if (!table) return
  if (!preferences[tableId]) preferences[tableId] = {}
  for (const column of table.columns) {
    if (!preferences[tableId][column.id]) {
      preferences[tableId][column.id] = defaultPreference(column)
    }
  }
}

function setColumnPreference(tableId: string, columnId: string, patch: Partial<ColumnPreference>) {
  ensureTablePreference(tableId)
  const table = tableDefinitionMap.get(tableId)
  const definition = table?.columns.find(item => item.id === columnId)
  const next = { ...getColumnPreference(tableId, columnId), ...patch }
  if (definition?.canSort === false) next.sortable = false
  if (definition?.canFilter === false) next.filterable = false
  preferences[tableId][columnId] = next
  persist()
}

function resetTablePreference(tableId: string) {
  delete preferences[tableId]
  persist()
}

function resetAllPreferences() {
  for (const tableId of Object.keys(preferences)) delete preferences[tableId]
  persist()
}

export function useTablePreferences(tableId?: string) {
  const currentTablePreferences = computed(() => {
    if (!tableId) return {}
    const table = tableDefinitionMap.get(tableId)
    if (!table) return {}
    return Object.fromEntries(table.columns.map(column => [column.id, getColumnPreference(tableId, column.id)]))
  })

  return {
    preferences,
    currentTablePreferences,
    getColumnPreference,
    setColumnPreference,
    resetTablePreference,
    resetAllPreferences,
  }
}
