// Web 版 AI 助手：OpenAI 兼容 SSE 流式对话（浏览器 fetch + ReadableStream），
// 支持 CF LLM 代理（X-Provider 头）绕过 CORS。业务数据上下文注入与变更执行对齐桌面端。
import { getSupabase } from './supabaseClient'
import { webTableEn, webGetAll, webAdd, webUpdate, webDelete } from './crud'
import { upsertTableRows, deleteTableRow } from './cache'

// LLM 代理网关（隐藏 Key + 解决浏览器 CORS）。默认 Supabase Edge Function——OpenCode Zen 免费档按 IP 限流，
// CF Worker 共享出口被打满；CF 版 worker（mold-llm-proxy）保留作后备。各端基址一致（kCfLlmProxyBase / WEB_LLM_PROXY）。
export const WEB_LLM_PROXY = 'https://xdujtbamwdvayishwzqi.supabase.co/functions/v1/llm-proxy/v1'

export interface WebAgentConfig {
  id: string
  name: string
  endpoint: string
  model: string
  apiKey: string
  needsApiKey: boolean
  provider?: string
}

export interface WebAgentMessage {
  role: 'user' | 'assistant'
  content: string
}

export interface WebAgentStreamChunk {
  text: string
  isReasoning: boolean
}

export type WebAgentStreamCb = (chunk: WebAgentStreamChunk) => void

// 会话/配置本地持久化。
// 含 apiKey 的配置存 sessionStorage（而非 localStorage）：关闭标签页/登出即清除，磁盘不再残留明文 Key（P2-1）。
// 注：Web 端在 XSS 同 JS 上下文下仍可读 sessionStorage，彻底防护需 CSP；此处消除的是「非 XSS 的本地提取」风险。
const AGENT_CONFIGS_KEY = 'mold-web-agent-configs'
const AGENT_CURRENT_KEY = 'mold-web-agent-current'
const AGENT_SESSIONS_KEY = 'mold-web-agent-sessions'

export function webGetAgentConfigs(): WebAgentConfig[] {
  try {
    let raw = sessionStorage.getItem(AGENT_CONFIGS_KEY)
    if (raw === null) {
      // 升级迁移（P2-1）：旧版明文配置曾存 localStorage，迁入 sessionStorage 后清除旧明文。
      const legacy = localStorage.getItem(AGENT_CONFIGS_KEY)
      if (legacy !== null) {
        sessionStorage.setItem(AGENT_CONFIGS_KEY, legacy)
        localStorage.removeItem(AGENT_CONFIGS_KEY)
        raw = legacy
      }
    }
    const configs: WebAgentConfig[] = raw ? (JSON.parse(raw) as WebAgentConfig[]) : []
    // 迁移：旧默认 CF 代理（mold-llm-proxy）共享出口 IP 被 Zen 免费档持续限流，切到 Supabase 代理；
    // 默认免费模型 deepseek-v4-flash-free 上游已下线，同步替换
    return configs.map((c) =>
      c.endpoint === 'https://mold-llm-proxy.thefish.icu/v1' || c.model === 'deepseek-v4-flash-free'
        ? {
            ...c,
            endpoint: c.endpoint === 'https://mold-llm-proxy.thefish.icu/v1' ? WEB_LLM_PROXY : c.endpoint,
            model: c.model === 'deepseek-v4-flash-free' ? 'hy3-free' : c.model,
          }
        : c,
    )
  } catch {
    return []
  }
}

export function webSaveAgentConfigs(configs: WebAgentConfig[]): void {
  sessionStorage.setItem(AGENT_CONFIGS_KEY, JSON.stringify(configs))
}

export function webGetCurrentAgentConfig(): WebAgentConfig | null {
  try {
    const id = localStorage.getItem(AGENT_CURRENT_KEY)
    if (!id) return null
    return webGetAgentConfigs().find((c) => c.id === id) ?? null
  } catch {
    return null
  }
}

export function webSetCurrentAgentConfig(id: string): void {
  localStorage.setItem(AGENT_CURRENT_KEY, id)
}

export interface WebAgentSession {
  id: string
  title: string
  messages: WebAgentMessage[]
  createdAt: string
  updatedAt: string
}

export function webGetAgentSessions(): WebAgentSession[] {
  try {
    const raw = localStorage.getItem(AGENT_SESSIONS_KEY)
    return raw ? (JSON.parse(raw) as WebAgentSession[]) : []
  } catch {
    return []
  }
}

export function webSaveAgentSession(session: WebAgentSession): void {
  const sessions = webGetAgentSessions()
  const idx = sessions.findIndex((s) => s.id === session.id)
  if (idx >= 0) sessions[idx] = session
  else sessions.unshift(session)
  localStorage.setItem(AGENT_SESSIONS_KEY, JSON.stringify(sessions.slice(0, 50)))
}

export function webDeleteAgentSession(id: string): void {
  const sessions = webGetAgentSessions().filter((s) => s.id !== id)
  localStorage.setItem(AGENT_SESSIONS_KEY, JSON.stringify(sessions))
}

// 业务领域规则提示词（简版；完整规则在服务端 prompt，此处补充关键命名体系）。
const WEB_BUSINESS_RULES = `【螺丝规格业务规则（务必遵循）】
1. 螺丝规格命名格式 \`M{牙径}-{牙距}*{长度}\`（可带文字后缀），如 M3-24*8。牙径数字=mm；牙距数字=英制TPI（如24）、小数=公制mm（如0.7）。
2. 冲头命名体系首字母即体系：J=日标JIS、D=德标DIN、A=美标ANSI、I=ISO、GB=国标。M+数字=凹槽档位（M3=M3.0档）。用户用简写（如30R、80P）问冲头时按全写体系识别：30R=JMR M30（Round圆头）、80P=JMP M80（Pan盘头）。
3. 牙板名称格式 [M]{直径}[-{牙距}][*{长度}][后缀]，如 M3-24、M1.7-48*6。F尾=适配沉头螺丝牙板；D/W尾=墙钉/木牙钉专用。
4. 公差表 ST 系列见 GB/T 5280-2002（等效ISO 1478），公制机牙见 GB/T 197-2018（等效ISO 965）。
回答基于真实业务数据，给出具体数值和来源。`;

/** 从 Supabase 拉取业务数据并打包为上下文（对齐移动端 buildBusinessContext）。 */
export async function webBuildBusinessContext(): Promise<string> {
  try {
    const tables = ['螺丝规格表', '冲头信息表', '牙板信息表', '皮带信息表']
    const parts: string[] = []
    for (const t of tables) {
      if (!webTableEn[t]) continue
      const rows = await webGetAll(t)
      if (rows.length === 0) continue
      const sample = rows.slice(0, 200).map((r) => {
        const { id, ...rest } = r
        void id
        return JSON.stringify(rest)
      })
      parts.push(`【${t}】\n${sample.join('\n')}`)
    }
    return parts.join('\n\n')
  } catch (e) {
    console.warn('[agent] 拉取业务数据失败', e)
    return ''
  }
}

/** 发起 SSE 流式对话。onChunk 接收增量文本，返回完整回答。pageContext 为当前页面上下文（来自业务页跳转）。 */
export async function webAgentStream(
  config: WebAgentConfig,
  messages: WebAgentMessage[],
  onChunk: WebAgentStreamCb,
  signal?: AbortSignal,
  pageContext?: string,
): Promise<string> {
  const context = await webBuildBusinessContext()
  let system = `${WEB_BUSINESS_RULES}\n\n【当前真实业务数据】\n${context}`
  if (pageContext && pageContext.trim()) {
    system += `\n\n【当前页面上下文（用户正在浏览的业务页面）】\n${pageContext.trim()}`
  }

  const apiMessages = [
    { role: 'system', content: system },
    ...messages.map((m) => ({ role: m.role, content: m.content })),
  ]

  const url = config.endpoint.trim() || WEB_LLM_PROXY
  const viaCfProxy = url.startsWith(WEB_LLM_PROXY) || !!config.provider

  const payload: Record<string, unknown> = {
    model: config.model.trim(),
    messages: apiMessages,
    temperature: 0.1,
    max_tokens: 8192,
    stream: true,
  }
  if (viaCfProxy) payload['provider'] = config.provider

  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    Accept: 'text/event-stream',
  }
  if (config.apiKey.trim()) headers['Authorization'] = `Bearer ${config.apiKey.trim()}`
  if (viaCfProxy) headers['X-Provider'] = config.provider ?? 'opencode'

  const resp = await fetch(url + '/chat/completions', {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
    signal,
  })
  if (!resp.ok || !resp.body) {
    // 带上响应体片段：配额不足/密钥无效/模型名错误等真实原因都在 body 里
    let detail = ''
    try {
      detail = (await resp.text()).slice(0, 200)
    } catch {
      // 忽略读取失败
    }
    throw new Error(`AI 接口错误 ${resp.status}${resp.statusText ? ` ${resp.statusText}` : ''}${detail ? `：${detail}` : ''}`)
  }

  const reader = resp.body.getReader()
  const decoder = new TextDecoder()
  let buffer = ''
  let fullText = ''
  let fullReasoning = ''

  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      buffer += decoder.decode(value, { stream: true })
      // 按行解析 SSE
      let nlIdx: number
      while ((nlIdx = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, nlIdx).replace(/\r$/, '')
        buffer = buffer.slice(nlIdx + 1)
        if (!line.startsWith('data:')) continue
        const data = line.slice(5).trim()
        if (!data || data === '[DONE]') continue
        try {
          const json = JSON.parse(data)
          const delta = json?.choices?.[0]?.delta
          const text = delta?.content ?? ''
          const reasoning = delta?.reasoning_content ?? delta?.reasoning ?? ''
          if (text) {
            fullText += text
            onChunk({ text, isReasoning: false })
          }
          if (reasoning) {
            fullReasoning += reasoning
            onChunk({ text: reasoning, isReasoning: true })
          }
        } catch {
          // 忽略解析失败行
        }
      }
    }
  } finally {
    reader.releaseLock()
  }

  const finalText = fullText.trim()
  if (!finalText) throw new Error('AI 接口返回空内容')
  // 解析 {"answer":..., "changes":[...]}，返回 answer（Web 端变更执行见 webApplyAgentChanges）。
  return extractAnswer(finalText)
}

function extractAnswer(text: string): string {
  const trimmed = text.trim()
  const start = trimmed.indexOf('{')
  const end = trimmed.lastIndexOf('}')
  if (start >= 0 && end > start) {
    try {
      const parsed = JSON.parse(trimmed.slice(start, end + 1))
      if (typeof parsed?.answer === 'string') return parsed.answer
    } catch {
      // 非 JSON 当作纯文本
    }
  }
  return trimmed
}

/** AI 变更执行：从回答中提取 changes 并写 Supabase（低风险自动，高风险由界面确认）。 */
export interface WebAgentChange {
  action: 'add' | 'update' | 'delete'
  table: string
  data?: Record<string, unknown>
}

export async function webApplyAgentChanges(changes: WebAgentChange[]): Promise<number> {
  let applied = 0
  for (const change of changes) {
    if (!webTableEn[change.table]) continue
    try {
      // P1 修复：走业务写层（webAdd/webUpdate/webDelete）而不是直写云端——
      // 业务写层带业务唯一键查重、离线 outbox 补推、级联删除与统一错误分类，
      // 此前直写会绕开这些保障且失败仅 console.warn（用户无感知）。
      if (change.action === 'add') {
        // 新增一律由业务写层取号：剥离 AI 可能幻觉出的 id，防止主键冲突/覆盖
        const { id: _strip, ...rest } = (change.data ?? {}) as Record<string, unknown>
        void _strip
        await webAdd(change.table, rest)
        applied++
      } else if (change.action === 'update') {
        if (!change.data?.id) continue
        await webUpdate(change.table, String(change.data.id), change.data)
        applied++
      } else if (change.action === 'delete' && change.data?.id) {
        const ok = await webDelete(change.table, String(change.data.id))
        if (ok) applied++
      }
    } catch (e) {
      console.warn(`[agent] 变更失败 ${change.table}`, e)
    }
  }
  return applied
}
