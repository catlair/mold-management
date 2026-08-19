import { ref, watch, nextTick, onMounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'

export function useHighlight(tableData: any) {
  const route = useRoute()
  const router = useRouter()
  const highlightId = ref<string>('')

  function checkHighlight() {
    const id = route.query.highlight as string
    if (!id || !tableData.value) return
    highlightId.value = id
    nextTick(() => {
      setTimeout(() => {
        // TDesign Table 行选择器：优先 .t-table__row
        const rows = document.querySelectorAll<HTMLElement>('.t-table__row')
        // 找到目标行索引（基于 rowid 属性或数据索引）
        let targetRow: HTMLElement | null = null
        for (let i = 0; i < tableData.value.length; i++) {
          if (tableData.value[i].id === id) {
            // 优先通过行 id 定位（TDesign 行上可带 row-key 属性）
            targetRow = document.querySelector<HTMLElement>(`[rowid="${id}"]`)
            if (!targetRow) targetRow = rows[i] as HTMLElement
            break
          }
        }
        if (targetRow) {
          targetRow.scrollIntoView({ behavior: 'smooth', block: 'center' })
          targetRow.classList.add('highlight-flash')
          setTimeout(() => targetRow?.classList.remove('highlight-flash'), 2000)
        }
        if (route.query.highlight) {
          router.replace({ path: route.path })
        }
      }, 500)
    })
  }

  watch(() => route.query.highlight, (val) => {
    if (val) checkHighlight()
  })

  onMounted(() => {
    if (route.query.highlight) checkHighlight()
  })

  return { highlightId, checkHighlight }
}
