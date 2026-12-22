<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LockOnIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import { useAuthSession } from '../composables/useAuthSession'
import { isTauri } from '../utils/isTauri'
import { reportSyncError } from '../utils/syncError'

const route = useRoute()
const router = useRouter()
const { login, skipLogin } = useAuthSession()

const username = ref('')
const password = ref('')
const loading = ref(false)
// 记住账号密码：勾选后存入 localStorage，热更/重开自动回填，无需每次手输。
// 密码仅做 base64 混淆（个人设备内部工具；明文入库有风险，这里非安全边界）。
const remember = ref(false)
const REMEMBER_KEY = 'mold:login_remember'

function loadRemembered() {
  try {
    const raw = localStorage.getItem(REMEMBER_KEY)
    if (!raw) return
    const o = JSON.parse(raw) as { u?: unknown; p?: unknown; remember?: unknown }
    if (o?.remember) {
      if (typeof o.u === 'string') username.value = o.u
      if (typeof o.p === 'string') {
        try {
          password.value = atob(o.p)
        } catch {
          /* 旧格式/损坏忽略 */
        }
      }
      remember.value = true
    }
  } catch {
    /* 读取失败不阻塞 */
  }
}

function persistRemembered() {
  try {
    if (remember.value && username.value.trim() && password.value) {
      localStorage.setItem(
        REMEMBER_KEY,
        JSON.stringify({
          u: username.value.trim(),
          p: btoa(password.value),
          remember: true,
        }),
      )
    } else {
      localStorage.removeItem(REMEMBER_KEY)
    }
  } catch {
    /* 写入失败忽略 */
  }
}

// 真实版本：构建版本恒定；壳内再取热更运行版本/来源，避免「不知道跑的是哪个包」。
const buildVersion = __APP_VERSION__
const runningVersion = ref('')
const runningSource = ref('')

async function onSubmit() {
  if (loading.value) return // 防止连点/回车重复提交
  if (!username.value.trim() || !password.value) {
    MessagePlugin.warning('请输入账号和密码')
    return
  }
  // 无论登录成败都先记住输入的账号密码：登录失败（如网络原因）下次也能直接重试，不用重输
  persistRemembered()
  loading.value = true
  const err = await login(username.value.trim(), password.value)
  loading.value = false
  if (err) {
    reportSyncError(new Error(err), '登录失败')
    return
  }
  MessagePlugin.success('登录成功')
  router.replace('/home')
}

function onSkip() {
  skipLogin()
  router.replace('/home')
}

// 链接带 ?u=账号&p=密码 时自动登录（供扫码/收藏直达），成功后清掉地址栏明文参数。
onMounted(async () => {
  loadRemembered()
  const u = String(route.query.u ?? '').trim()
  const p = String(route.query.p ?? '')
  if (!u || !p || loading.value) return
  username.value = u
  password.value = p
  loading.value = true
  const err = await login(u, p)
  loading.value = false
  if (err) {
    MessagePlugin.error(`自动登录失败：${err}`)
    return
  }
  persistRemembered()
  MessagePlugin.success('登录成功')
  router.replace('/home')
})

// 壳内展示真实运行包版本（热更 OTA / 内置），便于排查「到底跑的是哪个」。
onMounted(async () => {
  if (!isTauri()) return
  try {
    const { currentBundle } = await import('tauri-plugin-hot-update-api')
    const b = await currentBundle()
    runningVersion.value = b.version
    runningSource.value = b.source === 'ota' ? '热更' : '内置'
  } catch {
    /* 非壳或插件不可用：仅显示构建版本 */
  }
})
</script>

<template>
  <div class="login">
    <div class="login__hero">
      <div class="login__brand">
        <LockOnIcon class="login__logo" />
      </div>
      <h1 class="login__title">模具管理</h1>
      <p class="login__subtitle">螺丝 · 冲头 · 牙板 · 库存</p>
    </div>

    <div class="login__form">
      <label class="login__field">
        <span class="login__label">账号</span>
        <t-input v-model="username" size="large" placeholder="请输入员工账号" clearable autocomplete="username" />
      </label>
      <label class="login__field">
        <span class="login__label">密码</span>
        <t-input
          v-model="password"
          size="large"
          type="password"
          placeholder="请输入密码"
          clearable
          autocomplete="current-password"
          @enter="onSubmit"
        />
      </label>

      <div class="login__remember">
        <t-checkbox v-model="remember" @change="persistRemembered">记住账号和密码</t-checkbox>
      </div>

      <button class="login__submit" :disabled="loading" @click="onSubmit">
        <LoadingIcon v-if="loading" class="spin" />
        {{ loading ? '登录中…' : '登 录' }}
      </button>
      <button class="login__skip" @click="onSkip">先不登录，仅查看本地数据</button>
    </div>

    <p class="login__version">
      模具管理 · 移动端 v{{ buildVersion }}<template v-if="runningVersion"> · 运行 v{{ runningVersion }}（{{ runningSource }}）</template>
    </p>
  </div>
</template>

<style scoped>
.login {
  min-height: 100%;
  display: flex;
  flex-direction: column;
  padding: 0 1.75rem;
  background:
    radial-gradient(120% 60% at 50% -10%, var(--brand-lighter) 0%, transparent 60%),
    var(--bg);
}

.login__hero {
  display: flex;
  flex-direction: column;
  align-items: center;
  margin-top: 4.5rem;
  margin-bottom: 2.75rem;
}

.login__brand {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 4.75rem;
  height: 4.75rem;
  border-radius: 22px;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  box-shadow: 0 10px 28px rgba(61, 111, 224, 0.35);
  color: #fff;
  margin-bottom: 1.1rem;
}

.login__logo {
  font-size: 2.5rem;
}

.login__title {
  font-size: 1.7rem;
  font-weight: 700;
  color: var(--text-primary);
  letter-spacing: 0.1em;
}

.login__subtitle {
  margin-top: 0.4rem;
  font-size: 0.95rem;
  color: var(--text-secondary);
  letter-spacing: 0.05em;
}

.login__form {
  display: flex;
  flex-direction: column;
  gap: 1.1rem;
}

.login__field {
  display: flex;
  flex-direction: column;
  gap: 0.45rem;
}

.login__label {
  font-size: 1rem;
  font-weight: 500;
  color: var(--text-primary);
}

.login__remember {
  align-self: flex-start;
  margin-top: -0.35rem;
  font-size: 0.95rem;
}

.login__submit {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.45rem;
  margin-top: 0.75rem;
  height: 3.4rem;
  border: none;
  border-radius: 14px;
  font-size: 1.2rem;
  font-weight: 600;
  letter-spacing: 0.4em;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  box-shadow: 0 6px 16px rgba(61, 111, 224, 0.3);
  cursor: pointer;
  transition:
    opacity 0.15s,
    transform 0.08s;
}

.login__submit:active {
  transform: scale(0.98);
}

.login__submit:disabled {
  opacity: 0.6;
}

.login__skip {
  align-self: center;
  border: none;
  background: transparent;
  font-size: 0.95rem;
  color: var(--text-secondary);
  padding: 0.5rem;
  cursor: pointer;
}

.login__version {
  margin-top: auto;
  margin-bottom: calc(1.5rem + var(--safe-bottom));
  text-align: center;
  font-size: 0.8rem;
  color: var(--text-muted);
}
</style>
