// 同步/登录等云端错误的统一上报：
// 页面上的短暂气泡在手机上无法复制，导致排障死循环。
// 本模块把错误全文放进可全选、可一键复制的对话框，并持久化到 localStorage，
// 便于用户直接把真实错误文本发给开发者；同时 console.error 留痕。
import { h } from 'vue'
import { DialogPlugin, MessagePlugin } from 'tdesign-vue-next'
import { reportDiagnostics } from './diagReport'

const LAST_KEY = 'mold:last_sync_error'
let lastShown = ''
let lastShownAt = 0

/** 从任意 throw 值中提取可读错误文本（Supabase/PostgREST 常抛普通对象而非 Error）。 */
export function buildSyncErrorMessage(e: unknown): string {
  if (e instanceof Error && e.message) return e.message
  if (typeof e === 'string' && e) return e
  if (e && typeof e === 'object') {
    const m = (e as { message?: unknown }).message
    if (typeof m === 'string' && m) return m
    // PostgREST / supabase-js 错误对象兜底：拼 code + hint + details
    const code = (e as { code?: unknown }).code
    const hint = (e as { hint?: unknown }).hint
    const details = (e as { details?: unknown }).details
    const parts = [code, hint, details].filter((x) => typeof x === 'string' && x)
    if (parts.length) return parts.join(' | ')
    try {
      return JSON.stringify(e)
    } catch {
      /* ignore */
    }
  }
  return '未知错误（详情见控制台 console）'
}

export function persistSyncError(text: string): void {
  try {
    localStorage.setItem(LAST_KEY, JSON.stringify({ at: Date.now(), text }))
  } catch {
    /* 存储不可用则忽略 */
  }
}

export function readLastSyncError(): { at: number; text: string } | null {
  try {
    const raw = localStorage.getItem(LAST_KEY)
    if (!raw) return null
    const o = JSON.parse(raw)
    return typeof o?.text === 'string' ? { at: Number(o.at) || 0, text: o.text } : null
  } catch {
    return null
  }
}

async function copyText(text: string): Promise<boolean> {
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text)
      return true
    }
  } catch {
    /* 非安全上下文或权限拒绝，走降级 */
  }
  try {
    // 旧 WebView / http origin（如壳内 tauri.localhost）无 Clipboard API 时降级
    const ta = document.createElement('textarea')
    ta.value = text
    ta.style.position = 'fixed'
    ta.style.opacity = '0'
    document.body.appendChild(ta)
    ta.focus()
    ta.select()
    const ok = document.execCommand('copy')
    document.body.removeChild(ta)
    return ok
  } catch {
    return false
  }
}

/**
 * 上报云端错误：console 留痕 + 持久化 + 弹可复制对话框（短时间同类错误去重防轰炸）。
 */
export function reportSyncError(e: unknown, header = '同步失败'): void {
  const text = buildSyncErrorMessage(e)
  try {
    console.error('[sync-error]', text, e)
  } catch {
    /* ignore */
  }
  persistSyncError(text)
  reportDiagnostics('sync', text)

  const now = Date.now()
  if (text === lastShown && now - lastShownAt < 15000) return
  lastShown = text
  lastShownAt = now

  const dialog = DialogPlugin.confirm({
    header,
    body: () =>
      h('div', { style: 'display:flex;flex-direction:column;gap:.55rem' }, [
        h(
          'p',
          { style: 'margin:0;font-size:.9rem;color:var(--text-secondary);line-height:1.4' },
          '手机端：点下方"复制错误"后，把内容粘贴发我即可定位修复。也可以长按下方文本框全选复制。',
        ),
        h('textarea', {
          readonly: true,
          autofocus: true,
          value: text,
          rows: 6,
          spellcheck: false,
          onFocus: (ev: FocusEvent) => (ev.target as HTMLTextAreaElement).select(),
          style:
            'width:100%;box-sizing:border-box;resize:vertical;font-family:ui-monospace,Consolas,monospace;' +
            'font-size:.82rem;line-height:1.5;white-space:pre-wrap;word-break:break-all;padding:.5rem;' +
            'border:1px solid var(--border);border-radius:8px;background:var(--bg);color:var(--text-primary);outline:none;',
        }),
      ]),
    confirmBtn: { content: '复制错误', theme: 'primary' },
    cancelBtn: { content: '关闭' },
    onConfirm: async () => {
      const ok = await copyText(text)
      if (ok) MessagePlugin.success('已复制，直接粘贴发送即可')
      else MessagePlugin.warning('复制失败，请长按文本框手动选择复制')
      dialog.destroy()
    },
    onClose: () => dialog.destroy(),
  })
}
