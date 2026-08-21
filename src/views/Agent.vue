<template>
  <div class="agent-page">
    <div class="agent-header">
      <div>
        <div class="eyebrow">SYSTEM AGENT</div>
        <h1><t-icon name="magic" /> AI 助手</h1>
        <p>用自然语言查找模具、库存与出入库记录；涉及系统变更时，先预览，再由你确认执行。</p>
      </div>
      <div class="agent-header-actions">
        <t-button plain :disabled="loading" @click="uploadExcel"><t-icon name="upload" /> 上传 Excel 分析</t-button>
        <t-button plain @click="openKnowledge"><t-icon name="folder" /> 知识库</t-button>
        <t-button plain @click="configVisible = true"><t-icon name="settings" /> API 配置</t-button>
      </div>
    </div>

    <div class="agent-grid has-sidebar">
      <t-card class="session-sidebar" :bordered="false">
        <div class="session-toolbar">
          <t-button theme="primary" size="small" class="new-session-btn" @click="newSession"><t-icon name="add" /> 新对话</t-button>
        </div>
        <div class="session-list">
          <div v-for="s in sortedSessions" :key="s.id" class="session-item" :class="{ 'is-active': s.id === activeSessionId }" @click="switchSession(s.id)">
            <template v-if="renamingId === s.id">
              <t-input v-model="renameValue" size="small" @click.stop @keydown.enter="finishRename" @blur="finishRename" />
            </template>
            <template v-else>
              <span class="session-title" :title="s.title" @dblclick.stop="startRename(s)">{{ s.title }}</span>
              <t-button size="small" variant="text" theme="danger" class="session-del" @click.stop="removeSession(s.id)"><t-icon name="delete" /></t-button>
            </template>
          </div>
          <div v-if="sessions.length === 0" class="session-empty">暂无对话</div>
        </div>
        <div class="session-hint">双击标题可重命名</div>
      </t-card>
      <t-card class="chat-card" :bordered="false">
        <template #header>
          <div class="card-header">
            <span><t-icon name="chat" /> 对话</span>
            <div class="card-header-actions">
              <t-tag v-if="pageContext" size="small" theme="info" variant="light" closable @close="pageContext = ''">
                <t-icon name="cursor" /> {{ pageContext }}
              </t-tag>
              <t-tag size="small" :theme="currentProfile && (currentProfile.apiKeyRequired === false || currentProfile.apiKeyConfigured) ? 'success' : 'warning'">
                {{ currentProfile ? `${profileLabel(currentProfile)} · ${currentProfile.model || '默认模型'}${currentProfile.apiKeyRequired === false ? ' · 免费' : ''}` : '未配置 AI' }}
              </t-tag>
              <t-button v-if="messages.length > 0" size="small" variant="text" theme="danger" @click="clearChat"><t-icon name="delete" /> 清空对话</t-button>
            </div>
          </div>
        </template>
        <div ref="messagesRef" class="messages">
          <div v-if="messages.length === 0" class="empty-chat">
            <t-icon name="magic" :size="42" />
            <strong>从一个问题开始</strong>
            <span>例如：找出库存低于安全库存的冲头</span>
            <div class="suggestions">
              <t-button v-for="item in suggestions" :key="item" size="small" plain @click="askSuggestion(item)">{{ item }}</t-button>
            </div>
          </div>
          <div v-for="message in messages" :key="message.id" class="message-row" :class="message.role">
            <div class="message-avatar"><t-icon :name="message.role === 'user' ? 'user' : 'magic'" /></div>
            <div class="message-bubble">
              <details v-if="message.reasoning" class="reasoning-block">
                <summary><t-icon name="magic" /> 思考过程</summary>
                <div class="reasoning-text">{{ message.reasoning }}</div>
              </details>
              <div class="message-text" v-html="renderMarkdown(message.content)"></div>
              <div v-for="(change, index) in message.changes" :key="`${message.id}-${index}`" class="change-card">
                <div class="change-title"><t-icon name="edit" /> 检测到待确认变更</div>
                <t-descriptions :column="1" size="small" border>
                  <t-descriptions-item label="操作">{{ operationLabel(change.operation) }}</t-descriptions-item>
                  <t-descriptions-item label="数据表">{{ tableLabel(change) }}</t-descriptions-item>
                  <t-descriptions-item v-if="change.id" label="记录 ID">{{ change.id }}</t-descriptions-item>
                  <t-descriptions-item label="字段变更">
                    <div v-for="(value, key) in change.fields" :key="key" class="field-change">
                      <span>{{ key }}</span><b>{{ String(value) }}</b>
                    </div>
                  </t-descriptions-item>
                </t-descriptions>
                <t-alert title="执行前会自动备份；删除还需要系统删除权限。" theme="warning" :close-btn="false" />
                <div class="change-actions">
                  <t-button theme="primary" size="small" :loading="applyingId === `${message.id}-${index}`" @click="applyChange(message, change, index)">确认并执行</t-button>
                  <t-button size="small" @click="discardChange(message, change, index)">取消</t-button>
                </div>
              </div>
              <div v-if="message.role === 'assistant'" class="message-actions">
                <t-button size="small" variant="text" theme="primary" :disabled="loading" @click="retryMessage(message)"><t-icon name="refresh" /> 重新生成</t-button>
              </div>
            </div>
          </div>
          <div v-if="loading" class="message-row assistant">
            <div class="message-avatar"><t-icon name="magic" /></div>
            <div class="message-bubble">
              <div v-if="streamReasoning" class="reasoning-live">
                <div class="reasoning-live-title"><t-icon name="magic" /> 思考过程</div>
                <div class="reasoning-text">{{ streamReasoning }}</div>
              </div>
              <div v-if="streamText" class="stream-text" v-html="renderMarkdown(streamText)"></div>
              <div v-else-if="!streamReasoning" class="loading-bubble">正在思考…</div>
            </div>
          </div>
        </div>
        <div class="composer">
          <t-textarea v-model="question" :autosize="{ minRows: 3 }" maxlength="1000" show-limit-number placeholder="描述你要查找或更改的内容…" @keydown.enter.exact.prevent="send" />
          <div class="composer-footer"><span>Enter 发送 · AI 只会访问业务数据，不会读取 API Key</span><t-button theme="primary" :loading="loading" :disabled="!question.trim()" @click="send"><t-icon name="send" /> 发送</t-button></div>
        </div>
      </t-card>
    </div>

    <t-dialog v-model:visible="configVisible" :header="'AI 服务配置（可添加多份，自主切换）'" width="720px" :close-on-overlay-click="false">
      <div class="profile-list">
        <div v-for="p in profiles" :key="p.id" class="profile-item" :class="{ 'is-active': p.id === active }">
          <div class="profile-main">
            <span class="profile-name">{{ profileLabel(p) }}</span>
            <t-tag size="small" :theme="p.kind === 'builtin' ? 'primary' : 'warning'" variant="light">{{ p.kind === 'builtin' ? '内置' : '自定义' }}</t-tag>
            <t-tag v-if="p.id === active" size="small" theme="success" variant="dark">当前启用</t-tag>
          </div>
          <div class="profile-meta">
            {{ p.kind === 'builtin' ? builtinLabel(p.provider) : (p.format === 'cc' ? 'Anthropic 格式' : 'OpenAI 格式') }} · {{ p.model || '默认模型' }} · {{ profileKeyText(p) }}
          </div>
          <div class="profile-actions">
            <t-button size="small" theme="primary" plain :disabled="p.id === active" @click="activateProfile(p.id)">启用</t-button>
            <t-button size="small" @click="openEdit(p)">编辑</t-button>
            <t-button size="small" theme="danger" plain :disabled="profiles.length <= 1" @click="removeProfile(p.id)">删除</t-button>
          </div>
        </div>
        <div v-if="profiles.length === 0" class="profile-empty">尚未添加任何 AI 配置，点击下方按钮添加。</div>
        <t-button theme="primary" plain class="add-profile-btn" @click="openAdd"><t-icon name="add" /> 添加配置</t-button>
      </div>

      <template #footer><t-button @click="configVisible = false">关闭</t-button></template>
    </t-dialog>

    <t-dialog v-model:visible="editVisible" :header="editingId ? '编辑 AI 配置' : '添加 AI 配置'" width="560px" :close-on-overlay-click="false">
      <t-form label-width="100px" class="config-form">
        <t-form-item label="配置名称"><t-input v-model="editForm.name" maxlength="40" placeholder="如：opencode Zen 主力（可留空自动命名）" /></t-form-item>
        <t-form-item label="配置类型">
          <t-radio-group v-model="editForm.kind" @change="onKindChange">
            <t-radio value="builtin">内置服务商</t-radio>
            <t-radio value="custom">自定义接口</t-radio>
          </t-radio-group>
        </t-form-item>
        <template v-if="editForm.kind === 'builtin'">
          <t-form-item label="服务商">
            <t-select v-model="editForm.provider" @change="onBuiltinChange">
              <t-option v-for="b in builtins" :key="b.value" :label="b.label" :value="b.value" />
            </t-select>
          </t-form-item>
          <t-form-item label="模型名称">
            <t-select v-if="editForm.provider.startsWith('opencode-zen')" v-model="editForm.model" filterable creatable placeholder="选择 OpenCode Zen 模型">
              <t-option v-for="m in currentZenModels" :key="m.id" :label="`${m.label} · ${m.id}`" :value="m.id">
                <span>{{ m.label }}</span>
                <span class="model-id">{{ m.id }}</span>
              </t-option>
            </t-select>
            <t-input v-else v-model="editForm.model" :placeholder="`默认 ${builtinDefaultModel(editForm.provider)}，可修改`" />
          </t-form-item>
          <t-alert
            v-if="!builtinNeedsKey(editForm.provider)"
            :title="`${builtinLabel(editForm.provider)} 为免费服务，无需 API Key，直接选择模型即可使用。`"
            theme="success"
            :close-btn="false"
            class="provider-alert"
          />
          <t-alert v-else :title="`${builtinLabel(editForm.provider)} 已内置接口，只需填写 API Key。`" theme="success" :close-btn="false" class="provider-alert" />
        </template>
        <template v-else>
          <t-form-item label="接口格式">
            <t-select v-model="editForm.format">
              <t-option label="OpenAI 兼容" value="openai" />
              <t-option label="Anthropic 兼容" value="cc" />
            </t-select>
          </t-form-item>
          <t-form-item label="API 地址"><t-input v-model="editForm.endpoint" placeholder="https://api.example.com/v1 或 …/v1/messages" /></t-form-item>
          <t-form-item label="模型名称"><t-input v-model="editForm.model" placeholder="服务端支持的模型代码" /></t-form-item>
        </template>
        <t-form-item v-if="editForm.kind === 'custom' || builtinNeedsKey(editForm.provider)" label="API Key"><t-input v-model="editForm.apiKey" type="password" autocomplete="new-password" :placeholder="editingKeyConfigured ? '已配置，留空保持不变' : '请输入该配置的 API Key'" /></t-form-item>
        <t-form-item v-else label="API Key">
          <span class="free-key-hint">免费服务，无需 API Key</span>
        </t-form-item>
      </t-form>
      <template #footer><t-button @click="editVisible = false">取消</t-button><t-button theme="primary" :loading="saving" @click="saveEdit">保存</t-button></template>
    </t-dialog>

    <!-- 知识库弹窗：功能说明保留在源码注释（本段），界面只呈现简洁用户文案，不展示实现细节（同步/跨电脑等内部机制） -->
    <t-dialog v-model:visible="knowledgeVisible" :header="'AI 知识库'" width="640px" :close-on-overlay-click="false">
      <div class="knowledge-list">
        <div v-for="(item, index) in knowledgeItems" :key="index" class="knowledge-item">
          <span class="knowledge-idx">{{ index + 1 }}</span>
          <span class="knowledge-text">{{ item }}</span>
          <t-button size="small" variant="text" theme="danger" @click="removeKnowledge(index)"><t-icon name="delete" /></t-button>
        </div>
        <div v-if="knowledgeItems.length === 0" class="knowledge-empty">暂无内容，点击下方添加。</div>
      </div>
      <div class="knowledge-add">
        <t-textarea v-model="knowledgeInput" :autosize="{ minRows: 2 }" maxlength="300" show-limit-number placeholder="输入要保存的内容，例如：ST2.0 不在 GB/T 5280 标准表中，最接近 ST1.9 与 ST2.2" />
        <div class="knowledge-add-footer">
          <span class="knowledge-hint">共 {{ knowledgeItems.length }} 条</span>
          <t-button theme="primary" :loading="knowledgeSaving" :disabled="!knowledgeInput.trim()" @click="addKnowledge"><t-icon name="add" /> 添加</t-button>
        </div>
      </div>
      <template #footer><t-button @click="knowledgeVisible = false">关闭</t-button></template>
    </t-dialog>
  </div>
</template>

<script setup lang="ts">
defineOptions({ name: 'Agent' })
import { computed, nextTick, onActivated, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { MessagePlugin, DialogPlugin } from 'tdesign-vue-next'
import { listen } from '@tauri-apps/api/event'
import { open } from '@tauri-apps/plugin-dialog'
import { agentApi, type AgentBuiltinView, type AgentChange, type AgentChatResult, type AgentProfileInput, type AgentProfileView, type ZenModelView } from '../api'
import { ZEN_FREE_MODEL_PRESETS, ZEN_MODEL_PRESETS, normalizeZenModels } from '../config/zenModels'
import { renderMarkdown } from '../utils/markdown'
import { useTheme } from '../composables/useTheme'

interface Message {
  id: number
  role: 'user' | 'assistant'
  content: string
  changes?: AgentChange[] | null
  reasoning?: string | null
  attachment?: { kind: 'excel'; path: string; name: string }
}

function confirmDialog(options: { body: string; header?: string; theme?: 'warning' | 'info' | 'danger' | 'success'; confirmText?: string; cancelText?: string }): Promise<void> {
  return new Promise((resolve, reject) => {
    const dialog = DialogPlugin.confirm({
      header: options.header || '提示',
      body: options.body,
      theme: options.theme || 'warning',
      confirmBtn: options.confirmText || '确定',
      cancelBtn: options.cancelText || '取消',
      onConfirm: () => { dialog.destroy(); resolve() },
      onClose: () => { dialog.destroy(); reject('cancel') },
    })
  })
}
interface ChatSession { id: string; title: string; messages: Message[]; updatedAt: number }
const suggestions = ['哪些冲头库存低于安全库存？', '列出库存状态为「不足」的模具', '查询名称含 M3 的螺丝规格', '最近有哪些冲头入库？']
const messages = ref<Message[]>([])
// ===== 多会话管理 =====
const SESSIONS_STORAGE_KEY = 'mold-agent-sessions-v1'
const LEGACY_STORAGE_KEY = 'mold-agent-chat-v1'
// 仅用于区分「本次应用运行首次进入 AI」与「页面切换后返回 AI」。
// sessionStorage 在应用进程内保留、重启应用后清空。
const AI_VISITED_SESSION_KEY = 'mold-agent-visited-this-run'
const sessions = ref<ChatSession[]>([])
const activeSessionId = ref('')
const renamingId = ref('')
const renameValue = ref('')
// 会话列表按最近使用排序（最新置顶），与主流 AI 一致
const sortedSessions = computed(() => [...sessions.value].sort((a, b) => b.updatedAt - a.updatedAt))
const sanitizeMessage = (item: unknown): Message | null => {
  if (!item || typeof item !== 'object' || !('role' in item) || !('content' in item)) return null
  const role = (item as Message).role
  if (role !== 'user' && role !== 'assistant') return null
  if (typeof (item as Message).content !== 'string') return null
  const legacy = item as Message & { change?: AgentChange | null }
  if (!legacy.changes && legacy.change) legacy.changes = [legacy.change]
  delete legacy.change
  return legacy
}
const loadSessions = () => {
  try {
    const raw = localStorage.getItem(SESSIONS_STORAGE_KEY)
    if (raw) {
      const parsed: unknown = JSON.parse(raw)
      if (parsed && typeof parsed === 'object' && 'sessions' in parsed) {
        const data = parsed as { sessions: ChatSession[]; activeId?: string }
        sessions.value = (data.sessions ?? []).map(s => ({ ...s, messages: (s.messages ?? []).map(sanitizeMessage).filter(Boolean) as Message[] }))
        activeSessionId.value = data.activeId && sessions.value.some(s => s.id === data.activeId) ? data.activeId : (sessions.value[0]?.id ?? '')
      }
    }
    if (sessions.value.length === 0) {
      // 旧版单会话迁移
      try {
        const legacyRaw = localStorage.getItem(LEGACY_STORAGE_KEY)
        if (legacyRaw) {
          const parsed: unknown = JSON.parse(legacyRaw)
          if (Array.isArray(parsed)) {
            const msgs = parsed.map(sanitizeMessage).filter(Boolean) as Message[]
            if (msgs.length > 0) {
              sessions.value = [{ id: 'legacy-1', title: msgs[0].role === 'user' ? msgs[0].content.slice(0, 20) : '历史对话', messages: msgs, updatedAt: Date.now() }]
              activeSessionId.value = 'legacy-1'
            }
          }
        }
      } catch { /* 旧数据损坏则忽略 */ }
    }
    if (sessions.value.length === 0) {
      sessions.value = [{ id: 'session-1', title: '新对话', messages: [], updatedAt: Date.now() }]
    }
    const visitedThisRun = sessionStorage.getItem(AI_VISITED_SESSION_KEY) === '1'
    const savedActive = sessions.value.find(s => s.id === activeSessionId.value)
    if (visitedThisRun && savedActive) {
      // 应用内页面切换后回来：恢复刚才正在使用的会话，不创建/切换新会话。
      messages.value = [...savedActive.messages]
    } else {
      // 本次应用运行第一次进入 AI：默认进入空白新对话（复用已有空白，避免列表膨胀）。
      const blank = [...sessions.value].sort((a, b) => b.updatedAt - a.updatedAt).find(s => s.messages.length === 0)
      if (blank) {
        activeSessionId.value = blank.id
        messages.value = []
      } else {
        const id = `session-${Date.now()}`
        sessions.value.unshift({ id, title: '新对话', messages: [], updatedAt: Date.now() })
        activeSessionId.value = id
        messages.value = []
      }
      sessionStorage.setItem(AI_VISITED_SESSION_KEY, '1')
    }
    persistSessions()
  } catch {
    sessions.value = [{ id: 'session-1', title: '新对话', messages: [], updatedAt: Date.now() }]
    activeSessionId.value = 'session-1'
  }
}
const persistSessions = () => {
  try {
    localStorage.setItem(SESSIONS_STORAGE_KEY, JSON.stringify({ sessions: sessions.value, activeId: activeSessionId.value }))
  } catch { /* 忽略存储失败 */ }
}
const saveCurrentSession = () => {
  const session = sessions.value.find(s => s.id === activeSessionId.value)
  if (!session) return
  session.messages = messages.value
  session.updatedAt = Date.now()
  const firstUser = messages.value.find(m => m.role === 'user')
  if (firstUser && (session.title === '新对话' || !session.title)) session.title = firstUser.content.slice(0, 20)
}
// ===== 云端共享会话（PC/移动端共用同一会话，agent_chat_messages 表） =====
// 云端是「单条共享会话」，PC 端把「当前活跃会话」与它同步：
//   - 进入页面时：若云端有消息，载入当前活跃会话；
//   - 每次问答后：user 消息与 assistant 回复追加到云端；
//   - 清空对话时：同步清空云端。
const loadCloudConversation = async () => {
  try {
    const result = await agentApi.getConversation(activeSessionId.value)
    const cloud = result.messages ?? []
    if (cloud.length === 0) return
    const mapped: Message[] = cloud.map((m, index) => ({
      id: Date.now() + index,
      role: (m.role === 'user' ? 'user' : 'assistant') as 'user' | 'assistant',
      content: m.content ?? '',
      reasoning: m.reasoning ?? null,
    }))
    // 载入当前活跃会话（若为空则直接使用；非空则忽略，避免覆盖本地已有会话）
    const session = sessions.value.find(s => s.id === activeSessionId.value)
    if (session && session.messages.length === 0) {
      session.messages = mapped
      session.updatedAt = Date.now()
      const firstUser = mapped.find(m => m.role === 'user')
      if (firstUser) session.title = firstUser.content.slice(0, 20)
    }
    messages.value = session?.messages ?? mapped
    persistSessions()
    scrollBottom()
  } catch { /* 云端不可用时忽略（本地会话继续可用） */ }
}
const pushCloudMessage = (msg: { role: string; content: string; reasoning?: string | null }) => {
  agentApi.appendConversation(activeSessionId.value, msg).catch(() => { /* 同步失败不阻断聊天 */ })
}
const saveChat = () => { saveCurrentSession(); persistSessions() }
watch(messages, saveChat, { deep: true })
watch(messages, async () => { await scrollBottom() }, { deep: true })
const newSession = () => {
  saveCurrentSession()
  const id = `session-${Date.now()}`
  sessions.value.unshift({ id, title: '新对话', messages: [], updatedAt: Date.now() })
  activeSessionId.value = id
  messages.value = []
  persistSessions()
  streamReasoning.value = ''
  streamText.value = ''
  scrollBottom()
}
const switchSession = (id: string) => {
  if (id === activeSessionId.value) return
  saveCurrentSession()
  activeSessionId.value = id
  const target = sessions.value.find(s => s.id === id)
  if (target) target.updatedAt = Date.now()
  messages.value = target ? [...target.messages] : []
  persistSessions()
  scrollBottom()
}
const removeSession = async (id: string) => {
  if (sessions.value.length <= 1) return MessagePlugin.warning('至少保留一个对话')
  try {
    await confirmDialog({ body: '删除该对话（不影响已保存的业务数据）。', header: '删除对话', confirmText: '删除', cancelText: '取消' })
  } catch { return }
  sessions.value = sessions.value.filter(s => s.id !== id)
  if (activeSessionId.value === id) {
    const next = sessions.value[0]
    activeSessionId.value = next?.id ?? ''
    messages.value = next ? [...next.messages] : []
  }
  persistSessions()
}
const startRename = (session: ChatSession) => { renamingId.value = session.id; renameValue.value = session.title }
const finishRename = () => {
  const session = sessions.value.find(s => s.id === renamingId.value)
  if (session) { session.title = renameValue.value.trim() || '新对话'; persistSessions() }
  renamingId.value = ''
}
const question = ref('')
const loading = ref(false)
const applyingId = ref<string | null>(null)
const messagesRef = ref<HTMLElement>()
// 页面联动：从业务页面（如冲头管理）跳转进入时带上的当前页面上下文
const route = useRoute()
const pageContext = ref('')
const buildPageContext = () => {
  const from = String(route.query.from ?? '')
  const filter = String(route.query.filter ?? '')
  const tab = String(route.query.tab ?? '')
  if (!from && !filter) { pageContext.value = ''; return }
  const parts: string[] = []
  if (from) parts.push(`页面：${from}`)
  if (tab && tab !== 'info') parts.push(`页签：${tab}`)
  if (filter) parts.push(`当前筛选：${filter}`)
  pageContext.value = parts.join('，')
}
// 流式输出状态：等待 AI 响应期间实时展示思考过程与回答增量
const streamReasoning = ref('')
const streamText = ref('')
let unlistenStream: (() => void) | null = null
const configVisible = ref(false)
const saving = ref(false)
const profiles = ref<AgentProfileView[]>([])
const active = ref('')
const builtins = ref<AgentBuiltinView[]>([])
const zenFreeModels = ref<ZenModelView[]>([...ZEN_FREE_MODEL_PRESETS])
const zenModels = ref<ZenModelView[]>([...ZEN_MODEL_PRESETS])
const currentProfile = computed(() => profiles.value.find(p => p.id === active.value) ?? profiles.value[0] ?? null)

// 添加/编辑配置弹窗
const editVisible = ref(false)
const editingId = ref('')
const editingKeyConfigured = ref(false)
const editForm = reactive({ name: '', kind: 'builtin' as 'builtin' | 'custom', provider: 'opencode-zen', format: 'openai', endpoint: '', model: 'deepseek-v4-flash-free', apiKey: '' })
const pendingKeys = new Map<string, string>()

const builtinLabel = (value: string) => builtins.value.find(b => b.value === value)?.label ?? value
const builtinDefaultModel = (value: string) => builtins.value.find(b => b.value === value)?.model ?? ''
const currentZenModels = computed(() => editForm.provider === 'opencode-zen-free' ? zenFreeModels.value : zenModels.value)
/** 内置服务商是否需要 API Key（免费版 opencode Zen 为 false，与模型选择无关） */
const builtinNeedsKey = (value: string) => {
  const builtin = builtins.value.find(b => b.value === value)
  return builtin ? builtin.needsApiKey !== false : true
}
const profileKeyText = (p: AgentProfileView) => {
  if (p.apiKeyRequired === false) return '免费服务'
  return p.apiKeyConfigured ? 'Key：已配置' : 'Key：未配置'
}
const profileLabel = (p: AgentProfileView) => {
  if (p.name.trim()) return p.name.trim()
  if (p.kind === 'builtin') return builtinLabel(p.provider)
  return p.format === 'cc' ? 'Anthropic' : 'OpenAI'
}

const openAdd = () => {
  editingId.value = ''
  editingKeyConfigured.value = false
  const defaultProvider = 'opencode-zen-free'
  Object.assign(editForm, {
    name: builtinLabel(defaultProvider),
    kind: 'builtin',
    provider: defaultProvider,
    format: 'openai',
    endpoint: '',
    model: zenFreeModels.value[0]?.id || 'deepseek-v4-flash-free',
    apiKey: '',
  })
  editVisible.value = true
}
const openEdit = (p: AgentProfileView) => {
  editingId.value = p.id
  editingKeyConfigured.value = p.apiKeyConfigured
  Object.assign(editForm, { name: p.name, kind: p.kind, provider: p.provider, format: p.format, endpoint: p.endpoint, model: p.model, apiKey: '' })
  if (p.kind === 'builtin' && !builtinNeedsKey(p.provider)) {
    // 免费服务无需 Key：不显示 Key 输入，也不保留旧的 Key 状态
    editingKeyConfigured.value = false
  }
  editVisible.value = true
}
const onKindChange = () => {
  if (editForm.kind === 'builtin') {
    editForm.provider = 'opencode-zen-free'
    editForm.model = zenFreeModels.value[0]?.id || 'deepseek-v4-flash-free'
    editForm.format = 'openai'
    editForm.apiKey = ''
  } else {
    editForm.format = 'openai'
  }
}
const onBuiltinChange = () => {
  editForm.model = builtinDefaultModel(editForm.provider)
  if (!builtinNeedsKey(editForm.provider)) editForm.apiKey = ''
}

const saveEdit = async () => {
  const kind = editForm.kind
  const profile: AgentProfileInput = {
    id: editingId.value || String(Date.now()),
    name: editForm.name.trim(),
    kind,
    provider: kind === 'builtin' ? editForm.provider : (editForm.format === 'cc' ? 'custom-anthropic' : 'custom-openai'),
    format: kind === 'builtin' ? 'openai' : editForm.format,
    endpoint: kind === 'builtin' ? '' : editForm.endpoint.trim(),
    model: editForm.model.trim(),
  }
  if (kind === 'custom') {
    if (!profile.endpoint) return MessagePlugin.warning('请填写 API 地址')
    if (!profile.model) return MessagePlugin.warning('请填写模型名称')
  }
  if (editForm.apiKey.trim()) pendingKeys.set(profile.id, editForm.apiKey.trim())
  const idx = profiles.value.findIndex(p => p.id === profile.id)
  const view: AgentProfileView = {
    ...profile,
    apiKeyConfigured: editingKeyConfigured.value || !!editForm.apiKey.trim(),
    apiKeyRequired: profile.kind === 'builtin' ? builtinNeedsKey(profile.provider) : true,
  }
  if (idx >= 0) profiles.value[idx] = view
  else profiles.value.push(view)
  if (!active.value || active.value === editingId.value) active.value = profile.id
  editVisible.value = false
  await saveConfig()
}

const saveConfig = async () => {
  saving.value = true
  try {
    const payload: AgentProfileInput[] = profiles.value.map(p => ({
      id: p.id, name: p.name, kind: p.kind, provider: p.provider, format: p.format,
      endpoint: p.endpoint, model: p.model,
      apiKey: pendingKeys.get(p.id) || undefined,
    }))
    await agentApi.setConfig({ profiles: payload, active: active.value })
    pendingKeys.clear()
    await loadConfig()
    MessagePlugin.success('AI 配置已保存')
  } catch (error) {
    MessagePlugin.error(error instanceof Error ? error.message : String(error))
  } finally { saving.value = false }
}
const activateProfile = async (id: string) => { active.value = id; await saveConfig() }
const removeProfile = async (id: string) => {
  if (profiles.value.length <= 1) return MessagePlugin.warning('至少需要保留一个 AI 配置')
  try {
    await confirmDialog({ body: '删除该配置后其 API Key 将不再使用。确认删除？', header: '删除 AI 配置', confirmText: '删除', cancelText: '取消' })
  } catch { return }
  profiles.value = profiles.value.filter(p => p.id !== id)
  if (active.value === id) active.value = profiles.value[0]?.id || ''
  pendingKeys.delete(id)
  await saveConfig()
}
const operationLabel = (operation: AgentChange['operation']) => ({ add: '新增记录', update: '修改记录', delete: '删除记录', set_setting: '系统设置', import: '导入数据', add_knowledge: '知识库', remove_knowledge: '知识库' }[operation])
const riskyKeys = ['file_path', 'backup_path', 'path', 'endpoint', 'url']
const needsConfirm = (change: AgentChange) => {
  if (change.operation === 'delete' || change.operation === 'import') return true
  return Object.keys(change.fields).some(key => riskyKeys.includes(key))
}
const tableLabel = (change: AgentChange) => change.operation === 'set_setting' ? '系统设置' : change.operation === 'import' ? '导入' : (change.operation === 'add_knowledge' || change.operation === 'remove_knowledge') ? '知识库' : change.table
const themeLabel = (mode: string) => ({ light: '浅色', dark: '深色', system: '跟随系统' }[mode] ?? mode)
const { setTheme } = useTheme()
const executeChange = async (change: AgentChange): Promise<string> => {
  if (change.operation === 'set_setting') {
    const theme = change.fields.theme
    if (theme === 'light' || theme === 'dark' || theme === 'system') {
      setTheme(theme)
      return `已切换主题为「${themeLabel(theme)}」`
    }
    const result = await agentApi.applyChange(change)
    if (result && result.success === false) throw new Error('配置变更执行失败')
    const applied = Array.isArray(result?.result) ? (result.result as string[]).join('、') : ''
    return applied ? `系统配置已更新：${applied}` : '系统配置已更新'
  }
  if (change.operation === 'add_knowledge') {
    const entry = String(change.fields.entry ?? '').trim()
    if (!entry) throw new Error('知识库条目为空')
    const result = await agentApi.addKnowledge(entry)
    await loadKnowledge()
    return `已添加到知识库（共 ${result.count ?? knowledgeItems.value.length} 条）：「${entry}」`
  }
  if (change.operation === 'remove_knowledge') {
    const entry = String(change.fields.entry ?? '').trim()
    if (!entry) throw new Error('知识库条目为空')
    const result = await agentApi.removeKnowledgeByEntry(entry)
    await loadKnowledge()
    return `已从知识库删除：「${result.removed ?? entry}」`
  }
  if (change.operation === 'import') {
    const filePath = change.fields.file_path
    return `导入操作需在界面手动完成（AI 无文件系统访问权限）。文件路径：${String(filePath ?? '未提供')}`
  }
  const result = await agentApi.applyChange(change)
  if (result && result.success === false) throw new Error('变更执行失败')
  const fields = change.fields as Record<string, unknown>
  const idLabel = change.id ? ` ${change.id}` : ''
  if (Object.keys(fields).length === 0) {
    return `已${operationLabel(change.operation)}${idLabel}（⚠️ 未指定要修改的字段）`
  }
  const fieldDescs = Object.entries(fields).map(([key, value]) => `${key} = ${String(value)}`).join('、')
  return `已${operationLabel(change.operation)}${idLabel}：${fieldDescs}`
}
// 批量执行结果 → 中文摘要（与 executeChange 的单条摘要格式一致）
const summaryOfApplied = (change: AgentChange, _applied: { operation: string; table: string }): string => {
  if (change.operation === 'set_setting') {
    const fields = change.fields as Record<string, unknown>
    const applied = Object.entries(fields).map(([key, value]) => `${key} = ${String(value)}`).join('、')
    return `系统配置已更新：${applied}`
  }
  if (change.operation === 'add_knowledge') {
    const entry = String(change.fields?.entry ?? '').trim()
    return entry ? `已添加到知识库：「${entry}」` : '已添加到知识库'
  }
  if (change.operation === 'remove_knowledge') {
    const entry = String(change.fields?.entry ?? '').trim()
    return entry ? `已从知识库删除：「${entry}」` : '已从知识库删除条目'
  }
  const fields = change.fields as Record<string, unknown>
  const idLabel = change.id ? ` ${change.id}` : ''
  const fieldDescs = Object.entries(fields).map(([key, value]) => `${key} = ${String(value)}`).join('、')
  return `已${operationLabel(change.operation)}${idLabel}：${fieldDescs}`
}
const scrollBottom = async () => { await nextTick(); if (messagesRef.value) messagesRef.value.scrollTop = messagesRef.value.scrollHeight }
const askSuggestion = (text: string) => { question.value = text; send() }
// 重新生成：删除该条回复及其后的消息（含对应提问），按原请求类型重新发起。
// Excel 附件必须重新走 analyzeExcel（读取文件→JSON→专用命令），不能退化成只发路径的普通聊天。
const retryMessage = async (message: Message) => {
  if (loading.value) return
  const idx = messages.value.findIndex(m => m.id === message.id)
  if (idx < 0) return
  let userIdx = -1
  let userMessage: Message | null = null
  for (let i = idx - 1; i >= 0; i--) {
    if (messages.value[i].role === 'user') { userIdx = i; userMessage = messages.value[i]; break }
  }
  if (!userMessage) return
  const q = userMessage.content
  const attachment = userMessage.attachment
  messages.value = messages.value.slice(0, userIdx)
  if (attachment?.kind === 'excel') {
    await analyzeExcel(attachment.path)
    return
  }
  // 兼容旧版已保存的 Excel 消息（当时只有绝对路径，没有 attachment metadata）
  const legacyMatch = q.match(/^📎\s*分析 Excel 文件：([A-Za-z]:[\\/].+\.(?:xlsx|xls))$/i)
  if (legacyMatch?.[1]) {
    await analyzeExcel(legacyMatch[1])
    return
  }
  question.value = q
  await send()
}
// 对话历史传给后端前做字符预算裁剪：总字符超过 8000 时从最旧开始丢弃（至少保留最后一轮），
// 避免小上下文模型被历史撑爆。
const buildHistory = (): { role: 'user' | 'assistant'; content: string }[] => {
  const items = messages.value
    .filter((m) => m.role === 'user' || m.role === 'assistant')
    .map((m) => ({ role: m.role, content: m.content }))
  // 本次发送的用户消息在 sendWith 里已 push 到 messages，且后端会把
  // user_prompt 单独作为本条 user 消息。若 history 保留最后一条 user 消息，
  // 会导致同一条用户消息被传给 AI 两次（AI 误以为「用户强调了两次」）。
  // 因此去掉 history 末尾的 user 消息（若存在）。
  if (items.length > 0 && items[items.length - 1].role === 'user') {
    items.pop()
  }
  const MAX_CHARS = 8000
  let total = items.reduce((sum, m) => sum + m.content.length, 0)
  let start = 0
  while (start < items.length - 1 && total > MAX_CHARS) {
    total -= items[start].content.length
    start += 1
  }
  return items.slice(start)
}
// 公共发送骨架：push user 消息 → 流式 → 处理结果（changes 自动执行/待确认）
const sendWith = async (
  apiCall: () => Promise<AgentChatResult>,
  userContent: string,
  attachment?: Message['attachment'],
) => {
  if (loading.value) return
  messages.value.push({ id: Date.now(), role: 'user', content: userContent, attachment })
  pushCloudMessage({ role: 'user', content: userContent })
  loading.value = true
  streamReasoning.value = ''
  streamText.value = ''
  await scrollBottom()
  try {
    const result = await apiCall()
    const incoming = result.changes ?? null
    const msg: Message = { id: Date.now() + 1, role: 'assistant', content: result.answer, changes: null, reasoning: result.reasoning ?? null }
    messages.value.push(msg)
    pushCloudMessage({ role: 'assistant', content: result.answer, reasoning: result.reasoning ?? null })
    const last = messages.value[messages.value.length - 1]
    if (incoming && incoming.length > 0) {
      await scrollBottom()
      const pending: AgentChange[] = []
      const summaries: string[] = []
      // 主题切换只能由界面执行，单独走单条逻辑；其余不需要确认的变更走后端批量接口
      // （一次备份 + 一次清理，避免大量变更逐条备份刷掉旧备份）。
      const auto = incoming.filter(c => !needsConfirm(c) && !(c.operation === 'set_setting' && typeof c.fields.theme === 'string'))
      const manual = incoming.filter(c => needsConfirm(c) || (c.operation === 'set_setting' && typeof c.fields.theme === 'string'))
      if (auto.length > 0) {
        try {
          const result = await agentApi.applyChanges(auto)
          // 后端在每条成功结果中携带 changeIndex，与 auto 精确对应；
          // 兼容旧后端（无 changeIndex）时按顺序回退。
          for (const applied of result.applied ?? []) {
            const changeIndex = typeof (applied as any)?.changeIndex === 'number' ? (applied as any).changeIndex : summaries.length
            const change = auto[changeIndex]
            if (change) summaries.push(summaryOfApplied(change, applied))
          }
          for (const failed of result.failed ?? []) {
            last.content += `\n\n自动执行失败：${failed.error}。如需执行请点击下方确认。`
            if (failed.change) pending.push(failed.change)
          }
          // 知识库条目变更后刷新弹窗（若打开）
          if (knowledgeVisible.value && auto.some(c => c.operation === 'add_knowledge')) {
            await loadKnowledge()
          }
        } catch (error) {
          last.content += `\n\n批量自动执行失败：${error instanceof Error ? error.message : String(error)}。如需执行请点击下方确认。`
          pending.push(...auto)
        }
      }
      for (const change of manual) {
        if (needsConfirm(change)) {
          pending.push(change)
        } else {
          try {
            summaries.push(await executeChange(change))
          } catch (error) {
            last.content += `\n\n自动执行失败：${error instanceof Error ? error.message : String(error)}。如需执行请点击下方确认。`
            pending.push(change)
          }
        }
      }
      if (summaries.length > 0) {
        last.content += `\n\n已批量自动执行 ${summaries.length} 条：\n${summaries.join('\n')}`
      }
      last.changes = pending.length > 0 ? pending : null
    } else {
      // 模型可能只在回答文字中声称“已修改/已更新”，但未提交任何可执行变更。
      // 明确提示用户：系统未修改任何数据，避免“假设置”误导。
      if (/已(?:修改|更新|执行|删除|新增|添加|设置)|已改为|已改成为/.test(result.answer)) {
        last.content += '\n\n⚠️ 本次回答没有附带任何可执行变更，系统未修改数据。若你认为修改未生效，请重新明确指示。'
      }
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    messages.value.push({ id: Date.now() + 1, role: 'assistant', content: `请求失败：${message}\n\n可以稍后重试，或检查「API 配置」中的服务商、模型名称与 API Key。` })
  } finally { loading.value = false; await scrollBottom() }
}
const send = async () => {
  const text = question.value.trim()
  if (!text || loading.value) return
  question.value = ''
  // 把当前对话历史（裁剪后）传给后端，让模型记住上下文
  await sendWith(() => agentApi.chat(text, buildHistory(), pageContext.value), text)
}
// 上传 Excel：仅把 Excel 完整转换为 JSON 后交给 AI（不预处理差异、不导入数据库）
const analyzeExcel = async (path: string) => {
  const name = path.split(/[\\/]/).pop() || 'Excel 文件'
  await sendWith(
    () => agentApi.analyzeExcel(path, buildHistory(), pageContext.value),
    `📎 分析 Excel 文件：${name}`,
    { kind: 'excel', path, name },
  )
}
const applyChange = async (message: Message, change: AgentChange, index: number) => {
  if (!change) return
  if (needsConfirm(change)) {
    const riskText = change.operation === 'import'
      ? '确认要导入该文件吗？导入将按表替换现有数据，请确认文件与目标表正确。'
      : '确认将此变更写入系统？执行前会自动备份当前数据。'
    try {
      await confirmDialog({ body: riskText, header: '确认 AI 变更', confirmText: '确认执行', cancelText: '取消' })
    } catch { return }
  }
  applyingId.value = `${message.id}-${index}`
  try {
    const summary = await executeChange(change)
    MessagePlugin.success(summary)
    message.changes?.splice(index, 1)
    if (!message.changes || message.changes.length === 0) message.changes = null
    message.content += `\n\n${summary}。`
  } catch (error) { MessagePlugin.error(error instanceof Error ? error.message : String(error)) }
  finally { applyingId.value = null }
}
const discardChange = (message: Message, _change: AgentChange, index: number) => {
  message.changes?.splice(index, 1)
  if (!message.changes || message.changes.length === 0) message.changes = null
  message.content += '\n\n已取消这项变更。'
}
const clearChat = async () => {
  try {
    await confirmDialog({ body: '将清空当前对话的消息（不影响已保存的业务数据）。', header: '清空对话', confirmText: '清空', cancelText: '取消' })
  } catch { return }
  messages.value = []
  agentApi.clearConversation(activeSessionId.value).catch(() => { /* 清空云端失败忽略 */ })
  await scrollBottom()
}
// ===== AI 知识库（跨电脑同步、注入 AI 上下文） =====
const knowledgeVisible = ref(false)
const knowledgeItems = ref<string[]>([])
const knowledgeInput = ref('')
const knowledgeSaving = ref(false)
const openKnowledge = async () => {
  knowledgeVisible.value = true
  await loadKnowledge()
}
const loadKnowledge = async () => {
  try {
    const result = await agentApi.getKnowledge()
    knowledgeItems.value = result.items ?? []
  } catch (error) {
    MessagePlugin.error(error instanceof Error ? error.message : String(error))
  }
}
const addKnowledge = async () => {
  const entry = knowledgeInput.value.trim()
  if (!entry || knowledgeSaving.value) return
  knowledgeSaving.value = true
  try {
    const result = await agentApi.addKnowledge(entry)
    MessagePlugin.success(`已添加到知识库（共 ${result.count ?? knowledgeItems.value.length + 1} 条），之后每次回答都会参考`)
    knowledgeInput.value = ''
    await loadKnowledge()
  } catch (error) {
    MessagePlugin.error(error instanceof Error ? error.message : String(error))
  } finally { knowledgeSaving.value = false }
}
const removeKnowledge = async (index: number) => {
  try {
    await confirmDialog({ body: '删除这条知识条目？删除后 AI 将不再参考它。', header: '删除知识条目', confirmText: '删除', cancelText: '取消' })
  } catch { return }
  try {
    await agentApi.removeKnowledge(index)
    MessagePlugin.success('已删除')
    await loadKnowledge()
  } catch (error) {
    MessagePlugin.error(error instanceof Error ? error.message : String(error))
  }
}
const loadConfig = async () => {
  const result = await agentApi.getConfig()
  profiles.value = result.profiles ?? []
  active.value = result.active || (profiles.value[0]?.id ?? '')
  if (result.builtins && result.builtins.length > 0) builtins.value = result.builtins
  const backendAll = normalizeZenModels(result.zenModels ?? result.ccModels)
  const backendFree = normalizeZenModels(result.zenFreeModels)
  // 新后端返回完整对象列表时优先使用；旧后端只有少量字符串候选时，用前端完整预设兜底。
  zenModels.value = backendAll.length >= ZEN_MODEL_PRESETS.length / 2 ? backendAll : [...ZEN_MODEL_PRESETS]
  zenFreeModels.value = backendFree.length ? backendFree : [...ZEN_FREE_MODEL_PRESETS]
}
// ===== 上传 Excel 直接交给 AI 分析（不做差异预处理） =====
const uploadExcel = async () => {
  try {
    const filePath = await open({ title: '选择要分析的 Excel 文件', filters: [{ name: 'Excel', extensions: ['xlsx', 'xls'] }], multiple: false })
    if (!filePath) return
    await analyzeExcel(String(filePath))
  } catch { /* 取消选择 */ }
}
onMounted(() => {
  loadSessions()
  loadConfig()
  buildPageContext()
  // 云端共享会话：拉取 PC/移动端共用会话载入当前活跃会话
  loadCloudConversation()
  setTimeout(() => scrollBottom(), 50)
  // 监听后端流式输出："r:" 前缀为思考过程增量，其余为回答正文增量
  listen<string>('agent-stream', (event) => {
    const chunk = event.payload ?? ''
    if (chunk.startsWith('r:')) {
      streamReasoning.value += chunk.slice(2)
    } else if (chunk) {
      streamText.value += chunk
    }
    scrollBottom()
  }).then((unlisten) => { unlistenStream = unlisten }).catch(() => { /* 非 Tauri 环境忽略 */ })
})
// keep-alive 缓存下从其它路由切回：不会重新触发 onMounted，须在 onActivated 中滚动到最新，
// 并延迟一次等 Markdown/图片渲染完成后再滚，避免停在最旧位置。
onActivated(() => {
  scrollBottom()
  setTimeout(() => scrollBottom(), 80)
  setTimeout(() => scrollBottom(), 400)
})
onUnmounted(() => { if (unlistenStream) { unlistenStream(); unlistenStream = null } })
</script>

<style scoped>
.agent-page { height:100%; overflow:hidden; padding:4px 4px 0; box-sizing:border-box; display:flex; flex-direction:column; flex:1; min-height:0; }
.agent-header { display:flex; justify-content:space-between; align-items:flex-start; gap:20px; margin-bottom:16px; flex-shrink:0; }
.eyebrow { color:var(--primary); font-size:11px; font-weight:700; letter-spacing:2px; margin-bottom:6px; }
h1 { display:flex; align-items:center; gap:10px; margin:0; color:var(--text-primary); font-size:26px; }
.agent-header p { margin:8px 0 0; color:var(--text-secondary); }
.agent-header-actions { display:flex; gap:10px; }
.agent-grid { display:grid; grid-template-columns:minmax(0, 1fr); gap:18px; flex:1; min-height:0; }
.agent-grid.has-sidebar { grid-template-columns:220px minmax(0, 1fr); }
.session-sidebar { height:100%; min-height:0; display:flex; flex-direction:column; }
.session-sidebar :deep(.t-card__body) { display:flex; flex-direction:column; min-height:0; flex:1; padding:14px; }
.session-toolbar { margin-bottom:10px; }
.new-session-btn { width:100%; }
.session-list { flex:1; min-height:0; overflow-y:auto; display:flex; flex-direction:column; gap:4px; }
.session-item { display:flex; align-items:center; gap:4px; padding:8px 10px; border-radius:8px; cursor:pointer; color:var(--text-primary); }
.session-item:hover { background:var(--surface-muted); }
.session-item.is-active { background:var(--primary-faint, var(--surface-muted)); color:var(--primary); font-weight:600; }
.session-title { flex:1; min-width:0; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; font-size:13px; }
.session-del { flex-shrink:0; }
.session-empty { color:var(--text-muted); font-size:12px; text-align:center; padding:14px 0; }
.session-hint { margin-top:8px; color:var(--text-muted); font-size:11px; text-align:center; }
.compare-dialog :deep(.t-dialog__body) { max-height:60vh; overflow-y:auto; }
.compare-loading { color:var(--text-secondary); padding:20px 0; text-align:center; }
.compare-empty { color:var(--text-muted); padding:20px 0; text-align:center; }
.compare-table { border:1px solid var(--border); border-radius:10px; padding:12px 14px; margin-bottom:12px; }
.compare-table-head { display:flex; align-items:center; gap:8px; flex-wrap:wrap; margin-bottom:8px; }
.compare-table-name { font-weight:650; color:var(--text-primary); margin-right:4px; }
.compare-skip { color:var(--text-muted); font-size:12px; }
.compare-same { color:var(--success); font-size:12px; }
.compare-detail { font-size:12px; color:var(--text-secondary); }
.compare-section-title { font-weight:600; color:var(--text-primary); margin:10px 0 6px; }
.compare-row { padding:3px 0; word-break:break-all; }
.compare-mod-key { font-weight:600; color:var(--text-primary); margin-bottom:2px; }
.compare-mod-field span { color:var(--text-muted); }
.compare-mod-field b.old { color:var(--danger); font-weight:500; }
.compare-mod-field b.new { color:var(--success); font-weight:500; }
.chat-card { height:100%; min-height:0; }
.chat-card { display:flex; flex-direction:column; }
/* TDesign t-card 内部有 .t-loading__parent wrapper 层，必须也设为 flex 才能传递高度 */
.chat-card :deep(.t-loading__parent),
.chat-card :deep(.t-card__body) { display:flex; flex-direction:column; min-height:0; flex:1; padding:0; }
.card-header { display:flex; justify-content:space-between; align-items:center; font-weight:650; color:var(--text-primary); }
.card-header span { display:flex; align-items:center; gap:8px; }
.card-header-actions { display:flex; align-items:center; gap:10px; }
.messages { flex:1; min-height:0; overflow-y:auto; padding:24px; }
.empty-chat { display:flex; flex-direction:column; align-items:center; justify-content:center; min-height:330px; gap:10px; color:var(--text-muted); text-align:center; }
.empty-chat strong { color:var(--text-primary); font-size:17px; }
.suggestions { display:flex; gap:8px; flex-wrap:wrap; justify-content:center; margin-top:8px; }
.message-row { display:flex; gap:10px; margin-bottom:18px; align-items:flex-start; }
.message-row.user { flex-direction:row-reverse; }
.message-avatar { flex:0 0 30px; width:30px; height:30px; display:grid; place-items:center; border-radius:9px; color:#fff; background:var(--primary); }
.message-row.user .message-avatar { background:#64748b; }
.message-bubble { max-width:min(78%, 720px); padding:12px 15px; border-radius:12px; background:var(--surface-muted); color:var(--text-primary); line-height:1.65; white-space:pre-wrap; }
.message-row.user .message-bubble { background:var(--primary); color:#fff; }
.loading-bubble { color:var(--text-secondary); }
/* Markdown 渲染内容（AI 消息正文） */
.message-text { white-space:normal; word-break:break-word; }
.message-text :deep(p) { margin:0.35em 0; }
.message-text :deep(p:first-child) { margin-top:0; }
.message-text :deep(p:last-child) { margin-bottom:0; }
.message-text :deep(h1), .message-text :deep(h2), .message-text :deep(h3), .message-text :deep(h4) { margin:0.8em 0 0.4em; font-weight:650; line-height:1.4; }
.message-text :deep(ul), .message-text :deep(ol) { margin:0.35em 0; padding-left:1.6em; }
.message-text :deep(li) { margin:0.15em 0; }
.message-text :deep(code) { background:var(--surface-muted); padding:0.12em 0.4em; border-radius:4px; font-size:0.92em; font-family:Consolas, Monaco, 'Courier New', monospace; }
.message-text :deep(pre) { background:var(--card-bg); padding:10px 12px; border-radius:8px; overflow-x:auto; margin:0.5em 0; border:1px solid var(--border); }
.message-text :deep(pre code) { background:transparent; padding:0; border-radius:0; }
.message-text :deep(table) { border-collapse:collapse; margin:0.5em 0; width:100%; font-size:0.95em; }
.message-text :deep(th), .message-text :deep(td) { border:1px solid var(--border); padding:5px 10px; text-align:left; }
.message-text :deep(th) { background:var(--surface-muted); font-weight:600; }
.message-text :deep(blockquote) { margin:0.5em 0; padding:0.2em 1em; border-left:3px solid var(--border-strong); color:var(--text-secondary); }
.message-text :deep(a) { color:var(--primary); text-decoration:underline; }
.message-text :deep(hr) { border:none; border-top:1px solid var(--border); margin:0.8em 0; }
.message-text :deep(img) { max-width:100%; border-radius:8px; }
.reasoning-block { margin-bottom:10px; border:1px solid var(--border); border-radius:8px; background:var(--surface-muted); padding:8px 12px; }
.reasoning-live { margin-bottom:10px; border:1px solid var(--border); border-radius:8px; background:var(--surface-muted); padding:8px 12px; }
.reasoning-live-title { display:flex; align-items:center; gap:6px; font-size:12px; color:var(--text-secondary); margin-bottom:6px; }
.reasoning-live-title .t-icon { color:var(--primary); }
.stream-text { white-space:pre-wrap; word-break:break-word; }
.stream-text::after { content: '▍'; color:var(--primary); animation:blink 1s step-start infinite; }
@keyframes blink { 50% { opacity:0; } }
.message-actions { margin-top:8px; display:flex; justify-content:flex-end; }
.message-actions :deep(.t-button) { font-size:12px; }
.reasoning-block summary { cursor:pointer; display:flex; align-items:center; gap:6px; font-size:12px; color:var(--text-secondary); user-select:none; }
.reasoning-block summary .t-icon { color:var(--primary); }
.reasoning-text { margin-top:8px; font-size:12px; line-height:1.7; color:var(--text-secondary); white-space:pre-wrap; max-height:200px; overflow:auto; }
.composer { padding:14px 18px 18px; border-top:1px solid var(--border); background:var(--surface-muted); }
.composer-footer { display:flex; justify-content:space-between; align-items:center; gap:12px; margin-top:10px; color:var(--text-muted); font-size:12px; }
.change-card { margin-top:12px; padding:12px; border:1px solid var(--border-strong); border-radius:10px; background:var(--card-bg); color:var(--text-primary); }
.change-title { display:flex; align-items:center; gap:7px; font-weight:650; margin-bottom:10px; }
.field-change { display:flex; justify-content:space-between; gap:18px; }
.change-actions { display:flex; justify-content:flex-end; gap:8px; margin-top:10px; }
.provider-select { width:100%; }
.provider-alert { margin:0 0 18px 100px; width:calc(100% - 100px); box-sizing:border-box; }
.free-key-hint { color:var(--text-muted); font-size:12px; }
.model-id { float:right; margin-left:16px; color:var(--text-muted); font-size:12px; }
.profile-list { display:flex; flex-direction:column; gap:10px; max-height:320px; overflow-y:auto; padding-right:4px; }
.profile-item { display:flex; align-items:center; justify-content:space-between; gap:12px; padding:12px 14px; border:1px solid var(--border); border-radius:10px; background:var(--surface-muted); }
.profile-item.is-active { border-color:var(--primary); background:var(--primary-faint, transparent); }
.profile-main { display:flex; align-items:center; gap:8px; }
.profile-name { font-weight:650; color:var(--text-primary); }
.profile-meta { flex:1; min-width:0; color:var(--text-secondary); font-size:12px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.profile-actions { display:flex; gap:6px; flex-shrink:0; }
.profile-empty { color:var(--text-muted); font-size:13px; text-align:center; padding:16px 0; }
.add-profile-btn { align-self:flex-start; }
.knowledge-alert { margin-bottom:12px; }
.knowledge-list { display:flex; flex-direction:column; gap:8px; max-height:300px; overflow-y:auto; padding-right:4px; margin-bottom:14px; }
.knowledge-item { display:flex; align-items:flex-start; gap:10px; padding:10px 12px; border:1px solid var(--border); border-radius:10px; background:var(--surface-muted); color:var(--text-primary); }
.knowledge-idx { flex:0 0 auto; min-width:22px; height:22px; display:grid; place-items:center; border-radius:6px; background:var(--primary); color:#fff; font-size:12px; font-weight:600; }
.knowledge-text { flex:1; min-width:0; font-size:13px; line-height:1.6; word-break:break-word; }
.knowledge-empty { color:var(--text-muted); font-size:13px; text-align:center; padding:22px 0; }
.knowledge-add { border-top:1px solid var(--border); padding-top:12px; }
.knowledge-add-footer { display:flex; justify-content:space-between; align-items:center; margin-top:10px; }
.knowledge-hint { color:var(--text-muted); font-size:12px; }
</style>
