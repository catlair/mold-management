/**
 * 标签打印 · 产品模板存储 —— **仅本机（localStorage），不上云**。
 *
 * 历史：模板一度走云端（Supabase `box_label_preset` 表 + Rust 命令
 * `list_box_label_presets` / `save_box_label_preset` / `delete_box_label_preset`）。
 * 2026-09-17 主人定规「标签只存储本地，不上云」，故改为单机存储：
 *   - 首次使用（本机从未写过）用**出厂内置模板**初始化一次，并立刻落盘；
 *   - 用户把模板删空后**不会**「复活」内置模板 —— 落盘过就以落盘内容为唯一依据；
 *   - 保存按**品号**覆盖（与旧云端 upsert 语义一致），改品号即新增一条。
 *
 * 纯函数 + 注入式 storage：不依赖 Vue / Tauri / 浏览器全局，可在 Node 里直接单测
 * （见 `scripts/verify-boxlabel-local-presets.mjs`）。
 */

/** 只用到这两个方法，便于在测试里注入假 storage */
export interface PresetStorage {
  getItem(key: string): string | null
  setItem(key: string, value: string): void
}

export interface BoxLabelPreset {
  /** 来源标注，列表里直接展示：出厂内置 / 本机保存 */
  source: string
  type: string
  name_spec: string
  /** **唯一键**：同品号视为同一模板（保存即覆盖） */
  repo_no: string
  qad_code?: string
  batch_no: string
  min_pack_qty: string
  inner_pack_qty: string
  pack_qty: string
  company: string
  print_type?: string
  /** 本机保存时间（ISO 字符串）；出厂内置模板没有 */
  savedAt?: string
}

/** localStorage 键；换键等于换一份模板库，旧的留在磁盘上不再读取 */
export const PRESET_STORAGE_KEY = 'box-label-presets-v1'
export const SOURCE_BUILTIN = '出厂内置'
export const SOURCE_LOCAL = '本机保存'

const DEFAULT_TYPE = '包装箱标识'
const DEFAULT_PRINT_TYPE = 'qrcode'

const str = (v: unknown, fallback = ''): string =>
  v === undefined || v === null || v === '' ? fallback : String(v)

/**
 * 把任意来源（内置 JSON / localStorage / 未来的导入文件）的一条记录收敛成标准形状。
 * 品号为空的记录直接丢弃：它既无法匹配（填模板靠品号），也会让「按品号覆盖」失效。
 * `defaultSource`：记录自己没写 source 时的兜底标注（内置种子传「出厂内置」，本机保存传「本机保存」）。
 */
export function normalizePreset(raw: unknown, defaultSource: string = SOURCE_LOCAL): BoxLabelPreset | null {
  if (!raw || typeof raw !== 'object') return null
  const r = raw as Record<string, unknown>
  const repo_no = str(r.repo_no ?? r.repoNo).trim()
  if (!repo_no) return null
  const preset: BoxLabelPreset = {
    source: str(r.source, defaultSource),
    type: str(r.type, DEFAULT_TYPE),
    name_spec: str(r.name_spec ?? r.nameSpec),
    repo_no,
    qad_code: str(r.qad_code ?? r.qadCode),
    batch_no: str(r.batch_no ?? r.batchNo),
    min_pack_qty: str(r.min_pack_qty ?? r.minPackQty),
    inner_pack_qty: str(r.inner_pack_qty ?? r.innerPackQty),
    pack_qty: str(r.pack_qty ?? r.packQty),
    company: str(r.company),
    print_type: str(r.print_type ?? r.printType, DEFAULT_PRINT_TYPE),
  }
  const savedAt = str(r.savedAt)
  if (savedAt) preset.savedAt = savedAt
  return preset
}

/**
 * 读取本机模板库。
 * `getItem` 返回 `null` = **从未写过** → 用出厂内置模板初始化并落盘（必须落盘，
 * 否则用户删空后再进来内置模板又会冒出来）。
 * 落盘内容损坏/非数组 → 返回空数组（保留原始字符串，不覆盖，便于人工抢救）。
 */
export function loadPresets(storage: PresetStorage, seed: readonly unknown[] = []): BoxLabelPreset[] {
  let raw: string | null = null
  try {
    raw = storage.getItem(PRESET_STORAGE_KEY)
  } catch {
    raw = null
  }
  if (raw === null) {
    const init = seed
      .map((s) => normalizePreset(s, SOURCE_BUILTIN))
      .filter((p): p is BoxLabelPreset => !!p)
    try {
      storage.setItem(PRESET_STORAGE_KEY, JSON.stringify(init))
    } catch {
      /* 落盘失败不阻断使用：本次仍返回内置模板，下次进来会再试一次 */
    }
    return init
  }
  try {
    const data = JSON.parse(raw)
    if (!Array.isArray(data)) return []
    // 注意用箭头函数：直接 `data.map(normalizePreset)` 会把 **下标** 当成第二参传进去
    return data.map((d) => normalizePreset(d)).filter((p): p is BoxLabelPreset => !!p)
  } catch {
    return []
  }
}

/** 整表写回本机存储；返回是否成功（失败由调用方提示，不静默吞掉） */
export function savePresets(storage: PresetStorage, list: readonly BoxLabelPreset[]): boolean {
  try {
    storage.setItem(PRESET_STORAGE_KEY, JSON.stringify(list))
    return true
  } catch {
    return false
  }
}

/** 按品号 upsert，返回**新数组**（不改入参），便于 Vue 触发更新 */
export function upsertPreset(
  list: readonly BoxLabelPreset[],
  preset: BoxLabelPreset,
): BoxLabelPreset[] {
  const key = preset.repo_no.trim()
  const next = list.map((p) => ({ ...p }))
  const idx = next.findIndex((p) => p.repo_no.trim() === key)
  if (idx >= 0) next[idx] = { ...preset, repo_no: key }
  else next.push({ ...preset, repo_no: key })
  return next
}

/** 按品号删除，返回新数组 */
export function removePreset(
  list: readonly BoxLabelPreset[],
  repoNo: string,
): BoxLabelPreset[] {
  const key = repoNo.trim()
  return list.filter((p) => p.repo_no.trim() !== key)
}
