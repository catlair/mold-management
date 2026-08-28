// Web 端文件选择/保存工具：浏览器环境没有 Tauri 的 open/save 插件，
// 用原生 <input type="file"> 选择、URL.createObjectURL 触发下载。

/** 浏览器选择单个文件（替代 Tauri open）。取消返回 null。 */
export function pickWebFile(accept: string): Promise<File | null> {
  return new Promise((resolve) => {
    const input = document.createElement('input')
    input.type = 'file'
    input.accept = accept
    input.style.display = 'none'
    let settled = false
    let focusTimer = 0
    const settle = (file: File | null) => {
      if (settled) return
      settled = true
      window.removeEventListener('focus', onFocus)
      clearTimeout(focusTimer)
      input.remove()
      resolve(file)
    }
    // 用户取消系统对话框：现代浏览器（Chrome 113+ 等）会派发 cancel 事件。
    input.oncancel = () => settle(null)
    input.onchange = () => settle(input.files?.[0] ?? null)
    // 兜底：不支持 cancel 事件的浏览器，对话框关闭回到页面后仍未选文件视为取消；
    // 若用户实际选择了文件，change 会先于 focus 兜底定时器到达。
    const onFocus = () => {
      focusTimer = window.setTimeout(() => settle(input.files?.[0] ?? null), 300)
    }
    window.addEventListener('focus', onFocus)
    document.body.appendChild(input)
    input.click()
  })
}

/** 触发浏览器下载文本/JSON 内容。 */
export function downloadText(text: string, filename: string, mime = 'application/json'): void {
  const blob = new Blob([text], { type: `${mime};charset=utf-8` })
  downloadBlob(blob, filename)
}

export function downloadBlob(blob: Blob, filename: string): void {
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  a.remove()
  // iOS Safari 等浏览器在 click 后同步 revoke 会取消下载，延迟释放
  setTimeout(() => URL.revokeObjectURL(url), 10_000)
}
