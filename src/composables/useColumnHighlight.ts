import { ref } from 'vue'

const STORAGE_KEY = 'mold.columnHighlight'

/** 全局「表格列高亮」开关（localStorage 持久化，模块级共享） */
const enabled = ref(localStorage.getItem(STORAGE_KEY) !== 'false')

export function useColumnHighlight() {
  function setEnabled(v: boolean) {
    enabled.value = v
    localStorage.setItem(STORAGE_KEY, String(v))
  }
  return { enabled, setEnabled }
}
