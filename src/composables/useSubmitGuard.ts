import { ref } from 'vue'

/**
 * 提交防抖 + 加载态。
 * 同一时刻只允许一次提交：submitting 为 true 期间重复调用会被直接忽略（防网络延迟连点多次提交），
 * 配合按钮 :loading 显示加载动画。fn 抛错或正常结束都会复位。
 */
export function useSubmitGuard() {
  const submitting = ref(false)
  async function run<T>(fn: () => Promise<T>): Promise<T | undefined> {
    if (submitting.value) return undefined
    submitting.value = true
    try {
      return await fn()
    } finally {
      submitting.value = false
    }
  }
  return { submitting, run }
}
