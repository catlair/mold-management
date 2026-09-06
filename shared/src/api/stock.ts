// Web 版库存计算：优先调用 Rust 核心计算库 WASM（core/pkg），失败自动回退 TS 实现。
// 与桌面端 excel.rs::calculate_stock_inner 逻辑完全一致。
import { webGetAll } from './crud'

// 各业务类型的库存计算配置（与桌面端 excel.rs match 一致）。
const STOCK_TYPES: Record<string, { info: string; order: string; use: string; stock: string; itemIdKey: string }> = {
  punch: { info: '冲头信息表', order: '冲头入库记录', use: '冲头领用记录', stock: '冲头库存汇总', itemIdKey: 'punchId' },
  die: { info: '牙板信息表', order: '牙板入库记录', use: '牙板领用记录', stock: '牙板库存汇总', itemIdKey: 'dieId' },
  belt: { info: '皮带信息表', order: '皮带入库记录', use: '皮带使用记录', stock: '皮带库存汇总', itemIdKey: 'beltId' },
  mainMold: { info: '主模具信息表', order: '主模具入库记录', use: '主模具使用记录', stock: '主模具库存汇总', itemIdKey: 'mainMoldId' },
  scissor: { info: '剪刀信息表', order: '剪刀入库记录', use: '剪刀使用记录', stock: '剪刀库存汇总', itemIdKey: 'scissorId' },
  upperPunch: { info: '上冲信息表', order: '上冲入库记录', use: '上冲使用记录', stock: '上冲库存汇总', itemIdKey: 'upperPunchId' },
}

export interface StockRow {
  itemIdKey: string
  itemId: string
  name: string
  currentStock: number
  safetyStock: number
  status: string
}

function parseI64(s: string): number {
  const n = Number.parseInt((s || '').trim(), 10)
  return Number.isFinite(n) ? n : 0
}

/** TS 回退实现：与 Rust core::calculate_stock 逻辑一致。 */
export function calculateStockTs(input: {
  info_items: Record<string, string>[]
  orders: Record<string, string>[]
  uses: Record<string, string>[]
  item_id_key: string
  safety_stock_key: string
}): StockRow[] {
  const { info_items, orders, uses, item_id_key, safety_stock_key } = input
  return info_items.map((item) => {
    const itemId = item['id'] ?? ''
    const totalOrdered = orders
      .filter((o) => o[item_id_key] === itemId && o['status'] === '已到货')
      .reduce((sum, o) => sum + parseI64(o['quantity'] ?? ''), 0)
    const totalUsed = uses
      .filter((u) => u[item_id_key] === itemId)
      .reduce((sum, u) => sum + parseI64(u['quantity'] ?? ''), 0)
    const currentStock = totalOrdered - totalUsed
    const safetyStock = parseI64(item[safety_stock_key] ?? item['safetyStock'] ?? item['safety_stock'] ?? '')
    return {
      itemIdKey: item_id_key,
      itemId,
      name: item['name'] ?? '',
      currentStock,
      safetyStock,
      status: currentStock < safetyStock ? '需入库' : '安全',
    }
  })
}

// WASM 模块懒加载单例（wasm-bindgen web target 生成）。
let wasmReady: Promise<{ calculate_stock: (json: string) => string } | null> | null = null

function loadWasm(): Promise<{ calculate_stock: (json: string) => string } | null> {
  if (wasmReady) return wasmReady
  wasmReady = (async () => {
    try {
      const mod = await import('../../../core/pkg/mold_core.js')
      await mod.default()
      return mod
    } catch (e) {
      console.warn('[stock] WASM 加载失败，回退 TS 实现', e)
      return null
    }
  })()
  return wasmReady
}

/** 计算某类库存。优先 WASM，失败回退 TS。 */
export async function webCalculateStock(stockType: string): Promise<StockRow[]> {
  const cfg = STOCK_TYPES[stockType]
  if (!cfg) throw new Error(`未知库存类型: ${stockType}`)

  const [infoItems, orders, uses] = await Promise.all([
    webGetAll(cfg.info),
    webGetAll(cfg.order),
    webGetAll(cfg.use),
  ])

  const input = {
    info_items: infoItems as Record<string, string>[],
    orders: orders as Record<string, string>[],
    uses: uses as Record<string, string>[],
    item_id_key: cfg.itemIdKey,
    safety_stock_key: 'safetyStock',
  }

  // 尝试 WASM（核心计算库复用）。
  const wasm = await loadWasm()
  if (wasm) {
    try {
      const out = wasm.calculate_stock(JSON.stringify(input))
      const rows = JSON.parse(out) as StockRow[]
      if (Array.isArray(rows)) return rows
    } catch (e) {
      console.warn('[stock] WASM 计算失败，回退 TS', e)
    }
  }
  return calculateStockTs(input)
}

/** 计算全部类型库存（返回按类型分组）。 */
export async function webCalculateAllStock(): Promise<Record<string, StockRow[]>> {
  const types = ['punch', 'die', 'belt', 'mainMold', 'scissor', 'upperPunch']
  const out: Record<string, StockRow[]> = {}
  for (const t of types) {
    try {
      out[t] = await webCalculateStock(t)
    } catch (e) {
      console.warn(`[stock] ${t} 计算失败`, e)
      out[t] = []
    }
  }
  return out
}
