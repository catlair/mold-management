<script setup lang="ts">
import { nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { SettingIcon, SendIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import {
  webAgentStream,
  webGetCurrentAgentConfig,
  webGetAgentConfigs,
  webSaveAgentConfigs,
  webSetCurrentAgentConfig,
  type WebAgentConfig,
  type WebAgentMessage,
} from '../api/agent'
import AppNavBar from '../components/AppNavBar.vue'

interface ChatMsg {
  role: 'user' | 'assistant'
  content: string
}

const messages = ref<ChatMsg[]>([])
const input = ref('')
const sending = ref(false)
const listRef = ref<HTMLElement | null>(null)
const config = ref<WebAgentConfig | null>(null)

// 配置弹窗
const cfgVisible = ref(false)
const cfg = ref({ name: '移动端 AI', endpoint: 'https://xdujtbamwdvayishwzqi.supabase.co/functions/v1/llm-proxy/v1', model: 'hy3-free', apiKey: '', provider: 'opencode', needsApiKey: true })
const PROVIDERS = ['opencode', 'deepseek', 'openai', 'glm', 'qwen']

function scrollBottom() {
  nextTick(() => {
    const el = listRef.value
    if (el) el.scrollTop = el.scrollHeight
  })
}

function ensureConfig(): WebAgentConfig | null {
  config.value = webGetCurrentAgentConfig()
  if (config.value) return config.value
  // 无配置时弹出配置面板
  cfgVisible.value = true
  return null
}

function saveConfig() {
  if (!cfg.value.model.trim()) {
    MessagePlugin.warning('请输入模型名称')
    return
  }
  const newCfg: WebAgentConfig = {
    id: `mobile-${Date.now()}`,
    name: cfg.value.name,
    endpoint: cfg.value.endpoint.trim() || 'https://xdujtbamwdvayishwzqi.supabase.co/functions/v1/llm-proxy/v1',
    model: cfg.value.model.trim(),
    apiKey: cfg.value.apiKey.trim(),
    needsApiKey: cfg.value.needsApiKey,
    provider: cfg.value.provider,
  }
  const all = webGetAgentConfigs()
  // 移除旧移动端配置，只保留最新一个
  const rest = all.filter((c) => !c.id.startsWith('mobile-'))
  webSaveAgentConfigs([...rest, newCfg])
  webSetCurrentAgentConfig(newCfg.id)
  config.value = newCfg
  cfgVisible.value = false
  MessagePlugin.success('AI 配置已保存')
}

async function send() {
  const q = input.value.trim()
  if (!q || sending.value) return
  const active = ensureConfig()
  if (!active) return

  input.value = ''
  messages.value.push({ role: 'user', content: q })
  messages.value.push({ role: 'assistant', content: '' })
  sending.value = true
  const last = messages.value[messages.value.length - 1]
  let acc = ''
  scrollBottom()

  // 离开页面时中止流式请求：否则后台继续跑且回调持续写已卸载组件的 ref
  const abort = new AbortController()
  activeStreams.add(abort)
  try {
    const history = messages.value
      .slice(0, -1)
      .map((m) => ({ role: m.role, content: m.content }) as WebAgentMessage)
    const answer = await webAgentStream(
      active,
      history,
      (chunk) => {
        // 思考过程（reasoning_content）不进正文气泡，只显示最终回答
        if (chunk.isReasoning) return
        acc += chunk.text
        last.content = acc
        scrollBottom()
      },
      abort.signal,
      '',
    )
    last.content = answer
  } catch (e) {
    if (abort.signal.aborted) return // 主动中止不算错误
    last.content = `出错了：${e instanceof Error ? e.message : String(e)}`
    console.error('[agent] 对话失败', e)
  } finally {
    activeStreams.delete(abort)
    sending.value = false
    scrollBottom()
  }
}

function newChat() {
  messages.value = []
}

// 中文输入法组合期间按 Enter 是「确认候选词」，不能当发送
function onInputKeydown(e: KeyboardEvent) {
  if (e.key !== 'Enter') return
  if ((e as unknown as { isComposing?: boolean }).isComposing) return
  e.preventDefault()
  void send()
}

// 进行中的流式请求：卸载时全部中止
const activeStreams = new Set<AbortController>()
onBeforeUnmount(() => {
  for (const s of activeStreams) s.abort()
  activeStreams.clear()
})

function openCfg() {
  if (config.value) {
    // 回显已保存的完整配置（密钥不回显），避免重开弹窗时模型/接口/服务商被重置为默认
    cfg.value = {
      ...cfg.value,
      name: config.value.name,
      endpoint: config.value.endpoint,
      model: config.value.model,
      provider: config.value.provider ?? cfg.value.provider,
      apiKey: '',
    }
  }
  cfgVisible.value = true
}

onMounted(() => {
  config.value = webGetCurrentAgentConfig()
  if (config.value) {
    cfg.value = {
      ...cfg.value,
      name: config.value.name,
      endpoint: config.value.endpoint,
      model: config.value.model,
      provider: config.value.provider ?? cfg.value.provider,
    }
  }
})
</script>

<template>
  <div class="agent">
    <AppNavBar title="AI 助手" show-back>
      <template #right>
        <button class="agent__cfg" @click="openCfg"><SettingIcon /></button>
        <button class="agent__new" @click="newChat">新会话</button>
      </template>
    </AppNavBar>

    <div ref="listRef" class="agent__list">
      <div v-if="!messages.length" class="agent__welcome">
        <div class="agent__welcome-icon">AI</div>
        <h2 class="agent__welcome-title">模具管理 AI 助手</h2>
        <p class="agent__welcome-desc">可以问我螺丝规格、冲头、牙板、库存相关的业务问题，支持自然语言查询与修改建议。</p>
        <div class="agent__welcome-tips">
          <span>「M3-24 的牙板有哪些？」</span>
          <span>「帮我查 4.2 X 13 的库存」</span>
        </div>
        <button v-if="!config" class="agent__welcome-btn" @click="cfgVisible = true">先配置 AI 接口</button>
      </div>

      <div v-for="(m, i) in messages" :key="i" class="msg" :class="`msg--${m.role}`">
        <div class="msg__bubble">{{ m.content }}</div>
      </div>
      <div v-if="sending" class="msg msg--assistant">
        <div class="msg__bubble msg__bubble--thinking">思考中…</div>
      </div>
    </div>

    <div class="agent__inputbar">
      <t-textarea
        v-model="input"
        :autosize="{ minRows: 1, maxRows: 4 }"
        placeholder="输入你的问题，回车发送"
        @keydown="onInputKeydown"
      />
      <button class="agent__send" :disabled="sending" @click="send">
        <LoadingIcon v-if="sending" class="spin" />
        <SendIcon v-else />
      </button>
    </div>

    <t-dialog v-model:visible="cfgVisible" header="AI 接口配置" :confirm-btn="null" :cancel-btn="null" placement="center">
      <div class="agent__cfg-body">
        <label class="agent__cfg-field">
          <span>服务商</span>
          <div class="seg">
            <button v-for="p in PROVIDERS" :key="p" class="seg__item" :class="{ 'is-active': cfg.provider === p }" @click="cfg.provider = p">
              {{ p }}
            </button>
          </div>
        </label>
        <label class="agent__cfg-field">
          <span>模型名称</span>
          <t-input v-model="cfg.model" size="large" placeholder="免费可用：hy3-free、mimo-v2.5-free 等" clearable />
        </label>
        <label class="agent__cfg-field">
          <span>接口地址</span>
          <t-input v-model="cfg.endpoint" size="large" placeholder="留空使用默认代理（Supabase）" clearable />
        </label>
        <label class="agent__cfg-field">
          <span>API Key</span>
          <t-input v-model="cfg.apiKey" size="large" type="password" placeholder="仅本次会话内保存" clearable />
        </label>
        <button class="agent__cfg-save" @click="saveConfig">保存配置</button>
      </div>
    </t-dialog>
  </div>
</template>

<style scoped>
.agent {
  display: flex;
  flex-direction: column;
  height: 100vh;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.agent__cfg {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.5rem;
  height: 2.5rem;
  border: none;
  background: transparent;
  color: var(--text-secondary);
  font-size: 1.25rem;
  cursor: pointer;
}

.agent__new {
  padding: 0.4rem 0.85rem;
  border: none;
  border-radius: 999px;
  background: var(--brand-lighter);
  color: var(--brand);
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.agent__list {
  flex: 1;
  overflow-y: auto;
  padding: 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.agent__welcome {
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 3rem 1.25rem 1rem;
  text-align: center;
}

.agent__welcome-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 3.6rem;
  height: 3.6rem;
  border-radius: 16px;
  font-size: 1.3rem;
  font-weight: 700;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, #7c5ce0 100%);
  box-shadow: 0 8px 20px rgba(61, 111, 224, 0.3);
  margin-bottom: 0.9rem;
}

.agent__welcome-title {
  font-size: 1.25rem;
  font-weight: 700;
  color: var(--text-primary);
}

.agent__welcome-desc {
  margin-top: 0.5rem;
  font-size: 0.95rem;
  line-height: 1.6;
  color: var(--text-secondary);
}

.agent__welcome-tips {
  display: flex;
  flex-direction: column;
  gap: 0.5rem;
  margin-top: 1.2rem;
  width: 100%;
}

.agent__welcome-tips span {
  padding: 0.65rem 0.9rem;
  border-radius: 10px;
  background: var(--card);
  border: 1px solid var(--border);
  font-size: 0.9rem;
  color: var(--text-secondary);
  text-align: left;
}

.agent__welcome-btn {
  margin-top: 1.4rem;
  padding: 0.85rem 1.6rem;
  border: none;
  border-radius: 12px;
  font-size: 1.05rem;
  font-weight: 600;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  cursor: pointer;
}

.msg {
  display: flex;
}

.msg--user {
  justify-content: flex-end;
}

.msg--assistant {
  justify-content: flex-start;
}

.msg__bubble {
  max-width: 85%;
  padding: 0.75rem 0.95rem;
  border-radius: 14px;
  font-size: 1rem;
  line-height: 1.6;
  white-space: pre-wrap;
  word-break: break-word;
}

.msg--user .msg__bubble {
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  color: #fff;
  border-bottom-right-radius: 4px;
}

.msg--assistant .msg__bubble {
  background: var(--card);
  border: 1px solid var(--border);
  color: var(--text-primary);
  border-bottom-left-radius: 4px;
}

.msg__bubble--thinking {
  color: var(--text-muted);
  font-style: italic;
}

.agent__inputbar {
  display: flex;
  align-items: flex-end;
  gap: 0.6rem;
  padding: 0.6rem 0.8rem calc(0.6rem + var(--safe-bottom));
  border-top: 1px solid var(--border);
  background: var(--card);
}

.agent__inputbar :deep(.t-textarea__inner) {
  font-size: 1rem;
}

.agent__send {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 3rem;
  height: 3rem;
  border: none;
  border-radius: 12px;
  font-size: 1.3rem;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  cursor: pointer;
}

.agent__send:disabled {
  opacity: 0.5;
}

.agent__cfg-body {
  display: flex;
  flex-direction: column;
  gap: 0.9rem;
  padding: 0.5rem 0 0.25rem;
}

.agent__cfg-field {
  display: flex;
  flex-direction: column;
  gap: 0.45rem;
}

.agent__cfg-field > span {
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-primary);
}

.seg {
  display: flex;
  flex-wrap: wrap;
  gap: 0.35rem;
}

.seg__item {
  flex: 1;
  min-width: 4.2rem;
  padding: 0.5rem 0.5rem;
  border: 1px solid var(--border);
  border-radius: 9px;
  font-size: 0.9rem;
  font-weight: 500;
  color: var(--text-secondary);
  background: var(--bg);
  cursor: pointer;
}

.seg__item.is-active {
  border-color: var(--brand);
  background: var(--brand-lighter);
  color: var(--brand);
  font-weight: 600;
}

.agent__cfg-save {
  margin-top: 0.5rem;
  height: 3.1rem;
  border: none;
  border-radius: 12px;
  font-size: 1.1rem;
  font-weight: 600;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  cursor: pointer;
}
</style>
