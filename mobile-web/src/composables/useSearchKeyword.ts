import { ref, watch, type Ref } from 'vue'

/**
 * 列表搜索关键字会话级持久化：进详情再返回时保留搜索词与筛选结果
 * （列表组件在返回导航时会重新挂载，关键字存 sessionStorage 跨导航恢复）。
 * 清空搜索即清除存储。
 */
export function useSearchKeyword(storageKey: string): Ref<string> {
  let saved = ''
  try {
    saved = sessionStorage.getItem(storageKey) ?? ''
  } catch {
    /* 存储不可用则退化为内存态 */
  }
  const keyword = ref(saved)
  watch(keyword, (v) => {
    try {
      if (v) sessionStorage.setItem(storageKey, v)
      else sessionStorage.removeItem(storageKey)
    } catch {
      /* ignore */
    }
  })
  return keyword
}
