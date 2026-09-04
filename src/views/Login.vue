<template>
  <div class="login-page">
    <div class="login-card">
      <div class="login-icon">
        <t-icon name="tools" />
      </div>
      <div class="login-title">模具管理</div>
      <div class="login-subtitle">员工账号登录</div>

      <div class="login-form">
        <label class="login-label" for="login-username">账号</label>
        <t-input
          id="login-username"
          v-model="username"
          placeholder="请输入预设账号（如工号/姓名拼音）"
          size="large"
          :disabled="loading"
          clearable
          @enter="handleLogin"
        >
          <template #prefix-icon><t-icon name="user" /></template>
        </t-input>

        <label class="login-label" for="login-password">密码</label>
        <t-input
          id="login-password"
          v-model="password"
          type="password"
          placeholder="请输入密码"
          size="large"
          :disabled="loading"
          clearable
          @enter="handleLogin"
        >
          <template #prefix-icon><t-icon name="lock-on" /></template>
        </t-input>

        <t-checkbox v-model="remember" @change="persistRemembered">记住账号和密码</t-checkbox>
      </div>

      <div v-if="error" class="login-error" role="alert">
        <t-icon name="error-circle" />
        <span>{{ error }}</span>
      </div>

      <t-button
        class="login-submit"
        theme="primary"
        size="large"
        block
        :loading="loading"
        @click="handleLogin"
      >
        登 录
      </t-button>

      <button class="login-skip" type="button" @click="handleSkip">
        先不登录，进入本地模式
      </button>

      <div class="login-footer">仅限内部员工使用 · 账号由管理员预置</div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { supabaseApi } from '../api'
import { useAuthSession } from '../composables/useAuthSession'

const router = useRouter()
const { login, skipLogin } = useAuthSession()

const username = ref('')
const password = ref('')
const loading = ref(false)
const error = ref<string | null>(null)

// 记住账号密码：勾选后存 localStorage，点登录即保存（不依赖登录成功），下次自动回填。
// 密码仅 base64 混淆（个人设备内部工具，非安全边界）。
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
        JSON.stringify({ u: username.value.trim(), p: btoa(password.value), remember: true }),
      )
    } else {
      localStorage.removeItem(REMEMBER_KEY)
    }
  } catch {
    /* 写入失败忽略 */
  }
}

onMounted(loadRemembered)

async function handleLogin() {
  const name = username.value.trim()
  if (!name || !password.value) {
    error.value = '请输入账号和密码'
    return
  }
  // 无论登录成败都先记住输入的账号密码：登录失败（如网络原因）下次也能直接重试
  persistRemembered()
  loading.value = true
  error.value = null
  const failure = await login(name, password.value)
  loading.value = false
  if (failure) {
    error.value = failure
    return
  }
  MessagePlugin.success('登录成功')
  // 登录后立即恢复同步：先补推本地未上云改动，再拉取云端最新数据。
  // 后台异步执行、不阻塞跳转——outbox 补推/多表拉取可能耗时几十秒，
  // 若 await 会卡在登录窗口很久；同步进度由顶部 sync-bar 提示。
  void (async () => {
    try {
      await supabaseApi.retryOutbox()
      await supabaseApi.pull()
    } catch {
      // 云端暂不可用时忽略，本地数据不受影响。
    }
  })()
  router.push('/')
}

/** 先不登录：进入本地模式（仅本地数据可用，云端同步受限）。 */
function handleSkip() {
  skipLogin()
  router.push('/')
}
</script>

<style scoped>
.login-page {
  position: fixed;
  inset: 0;
  z-index: 3000;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px;
  background: linear-gradient(
    135deg,
    color-mix(in srgb, var(--primary) 16%, transparent),
    var(--bg) 50%,
    color-mix(in srgb, var(--primary) 6%, transparent)
  );
}

.login-card {
  width: 100%;
  max-width: 420px;
  background: var(--card-bg);
  border: 1px solid var(--border);
  border-radius: 20px;
  padding: 32px 28px;
  box-shadow: var(--shadow-card);
  display: flex;
  flex-direction: column;
  align-items: center;
}

.login-icon {
  width: 64px;
  height: 64px;
  border-radius: 18px;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 32px;
  color: #fff;
  background: linear-gradient(
    135deg,
    var(--primary),
    color-mix(in srgb, var(--primary) 70%, transparent)
  );
}

.login-title {
  margin-top: 16px;
  font-size: 22px;
  font-weight: 700;
  color: var(--text-primary);
}

.login-subtitle {
  margin-top: 6px;
  margin-bottom: 28px;
  font-size: 13px;
  color: var(--text-secondary);
}

.login-form {
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.login-label {
  font-size: 13px;
  color: var(--text-secondary);
}

.login-form :deep(.t-checkbox) {
  margin-top: 2px;
}

.login-error {
  width: 100%;
  margin-top: 14px;
  padding: 10px 12px;
  display: flex;
  align-items: center;
  gap: 6px;
  background: color-mix(in srgb, var(--td-warning-color) 12%, transparent);
  border: 1px solid color-mix(in srgb, var(--td-warning-color) 40%, transparent);
  border-radius: 10px;
  color: var(--td-warning-color);
  font-size: 12.5px;
  box-sizing: border-box;
}

.login-submit {
  width: 100%;
  margin-top: 20px;
}

.login-skip {
  margin-top: 14px;
  padding: 0;
  border: none;
  background: none;
  font-size: 12.5px;
  color: var(--primary);
  cursor: pointer;
  text-decoration: underline;
  text-underline-offset: 3px;
}

.login-skip:hover {
  opacity: 0.8;
}

.login-footer {
  margin-top: 16px;
  font-size: 11.5px;
  color: var(--text-muted);
}
</style>
