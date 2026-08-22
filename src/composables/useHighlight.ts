import { ref, watch, nextTick, onMounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'

/**
 * 全局搜索跳转后的目标行高亮 + 滚动定位。
 * - 数据异步加载完成后（监听 tableData 长度变化）也能触发；
 * - 找不到行时最多重试 3 秒（覆盖「行尚未渲染完成」的时序）；
 * - 行匹配优先属性（rowid/data-id/data-row-key），回退按数据索引取可见表格的行
 *   （多 tab 页面隐藏表格的行不参与索引，避免错位）。
 */
export function useHighlight(tableData: any) {
  const route = useRoute()
  const router = useRouter()
  const highlightId = ref<string>('')

  function findRow(id: string, index: number): HTMLElement | null {
    // 精确：DataTable 给每行加 data-id，直接按 id 匹配（不依赖 class/索引）
    const byAttr = document.querySelector<HTMLElement>(
      `[data-id="${id}"], [rowid="${id}"], [data-row-key="${id}"]`
    )
    if (byAttr) return byAttr
    // 目标行高亮 class（rowClassName 命中时）
    const exact = document.querySelector<HTMLElement>('.row-highlight')
    if (exact) return exact
    // 回退：TDesign Vue Next 的行 tr 无固定 class（行 class 由 rowClassName prop 决定），
    // 故不用 .t-table__row，改用原生 table tbody tr 按数据索引取「可见」表格的行
    // （隐藏 tab 的行 getClientRects 为空，不参与索引）。
    const visibleRows: HTMLElement[] = []
    document.querySelectorAll<HTMLElement>('table tbody tr').forEach((r) => {
      if (r.getClientRects().length > 0) visibleRows.push(r)
    })
    return visibleRows[index] || null
  }

  function findTargetRow(id: string): HTMLElement | null {
    const rows = tableData.value as any[]
    if (!rows) return null
    for (let i = 0; i < rows.length; i++) {
      if (String(rows[i].id) === id) {
        return findRow(id, i)
      }
    }
    return null
  }

  function checkHighlight() {
    const id = route.query.highlight as string
    if (!id || !tableData.value?.length) return
    highlightId.value = id
    // 数据就绪后行仍可能未渲染完成：最多重试 3 秒，直到找到目标行
    let attempts = 0
    const attempt = () => {
      attempts++
      const row = findTargetRow(id)
      if (row) {
        row.scrollIntoView({ behavior: 'smooth', block: 'center' })
        row.classList.add('highlight-flash')
        setTimeout(() => row.classList.remove('highlight-flash'), 3000)
        if (route.query.highlight) router.replace({ path: route.path })
        return
      }
      if (attempts < 15) {
        setTimeout(attempt, 200)
      } else if (route.query.highlight) {
        // 重试耗尽仍未找到：清除参数避免重复触发，但不阻断页面
        router.replace({ path: route.path })
      }
    }
    nextTick(attempt)
  }

  // 数据就绪 + 带 highlight 参数时触发（覆盖「跳转时数据尚未加载完」的时序问题）
  watch(
    () => [route.query.highlight, tableData.value?.length],
    () => {
      if (route.query.highlight && tableData.value?.length) checkHighlight()
    }
  )

  onMounted(() => {
    if (route.query.highlight && tableData.value?.length) checkHighlight()
  })

  return { highlightId, checkHighlight }
}
