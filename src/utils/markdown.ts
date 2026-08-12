/**
 * Markdown 渲染工具：marked 解析 + DOMPurify 消毒（XSS 防护）。
 * 用于 AI 助手消息正文、流式输出等富文本展示。
 */
import { marked } from 'marked'
import DOMPurify from 'dompurify'

marked.setOptions({
  breaks: true, // 单换行转 <br>，适配 AI 回复常见的分段换行
  gfm: true, // GitHub 风格：表格、任务列表等
})

// 链接默认新窗口打开，且不允许 javascript: 等危险协议（DOMPurify 已兜底）
DOMPurify.addHook('afterSanitizeAttributes', (node) => {
  if (node.tagName === 'A') {
    node.setAttribute('target', '_blank')
    node.setAttribute('rel', 'noopener noreferrer')
  }
})

export function renderMarkdown(text: string): string {
  if (!text) return ''
  // 转义 ~ 为 \~，避免 marked 把 AI 文本中的 ~...~ 当作 GFM 删除线（~ 在 AI 螺丝数据中表示范围，如 Φ2.24~2.10mm）。
  const escaped = text.replace(/~/g, '\\~')
  const html = marked.parse(escaped, { async: false }) as string
  return DOMPurify.sanitize(html, {
    USE_PROFILES: { html: true },
    // 保留表格/代码块/列表等 AI 常用结构
    ADD_TAGS: ['table', 'thead', 'tbody', 'tr', 'th', 'td'],
  })
}
