// 本地待同步队列（离线/云端不可达时，写操作先落本地库并登记此处，联网后由 sync 增量流程补推）。
// 纯 localStorage 实现，不依赖数据层，避免与 crud/sync 形成循环依赖。
export interface PendingOp {
  table: string // 中文表名
  kind: 'upsert' | 'delete'
  id: string
  payload?: Record<string, unknown>
  ts: number
}

const KEY = 'mold-offline-pending'

function readAll(): PendingOp[] {
  try {
    const raw = localStorage.getItem(KEY)
    return raw ? (JSON.parse(raw) as PendingOp[]) : []
  } catch {
    return []
  }
}

function writeAll(ops: PendingOp[]): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(ops))
  } catch {
    // 忽略写入失败
  }
}

/** 登记一个待同步操作（幂等：同表同 id 只保留最新一条）。 */
export function enqueuePending(op: PendingOp): void {
  const ops = readAll().filter((o) => !(o.table === op.table && o.id === op.id))
  ops.push(op)
  writeAll(ops)
}

export function pendingCount(): number {
  return readAll().length
}

export function hasPending(): boolean {
  return pendingCount() > 0
}

/** 遍历待同步操作并回调；回调成功则移除该条，失败保留以便重试。 */
export async function flushPending(
  push: (op: PendingOp) => Promise<void>,
): Promise<{ flushed: number; remaining: number }> {
  const ops = readAll()
  if (ops.length === 0) return { flushed: 0, remaining: 0 }
  const remaining: PendingOp[] = []
  let flushed = 0
  for (const op of ops) {
    try {
      await push(op)
      flushed += 1
    } catch {
      remaining.push(op)
    }
  }
  writeAll(remaining)
  return { flushed, remaining: remaining.length }
}

/** 读取全部待同步操作（供 sync 做有序编排 flush）。 */
export function getPendingOps(): PendingOp[] {
  return readAll()
}

/** 写回待同步操作（flush 后保留失败项，供下次重试）。 */
export function setPendingOps(ops: PendingOp[]): void {
  writeAll(ops)
}
