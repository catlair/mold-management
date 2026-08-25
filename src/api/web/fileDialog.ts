// Web 端文件选择/保存工具：浏览器环境没有 Tauri 的 open/save 插件，
// 用原生 <input type="file"> 选择、URL.createObjectURL 触发下载。

/** 浏览器选择单个文件（替代 Tauri open）。取消返回 null。 */
export function pickWebFile(accept: string): Promise<File | null> {
  return new Promise((resolve) => {
    const input = document.createElement('input')
    input.type = 'file'
    input.accept = accept
    input.style.display = 'none'
    input.onchange = () => {
      const file = input.files?.[0] ?? null
      input.remove()
      resolve(file)
    }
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
  URL.revokeObjectURL(url)
}
