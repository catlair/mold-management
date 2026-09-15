<template>
  <div class="profile-page">
    <t-card class="profile-card">
      <template #header>
        <div class="card-header">
          <t-icon name="user" />
          <span>个人中心</span>
        </div>
      </template>
      <div class="profile-body">
        <!-- 账号信息 -->
        <div class="info-row">
          <div class="info-label">登录状态</div>
          <div class="info-value">
            <t-tag :theme="loggedIn ? 'success' : 'default'" variant="light">{{ loggedIn ? '已登录' : '未登录' }}</t-tag>
          </div>
        </div>
        <div class="info-row">
          <div class="info-label">账号</div>
          <div class="info-value">
            <span v-if="loggedIn && email">{{ email }}</span>
            <span v-else class="text-muted">未登录（仅本地数据可用，云端同步受限）</span>
          </div>
        </div>

        <div class="info-divider" />

        <!-- 版本信息 -->
        <div class="info-row">
          <div class="info-label">应用版本</div>
          <div class="info-value">
            <span>螺丝管理 v{{ version }}</span>
          </div>
        </div>
        <!-- 前端资源来源：embedded=安装包内置，ota=已生效的热更包（排查热更是否落地） -->
        <div v-if="frontendInfo" class="info-row">
          <div class="info-label">前端资源</div>
          <div class="info-value">
            <span class="text-muted">
              {{ frontendInfo.source === 'ota' ? '热更包' : '安装包内置' }} v{{ frontendInfo.version }}
            </span>
          </div>
        </div>
        <div class="info-row">
          <div class="info-label">自动更新</div>
          <div class="info-value">
            <t-button
              size="small"
              theme="primary"
              variant="outline"
              :loading="checkingUpdate"
              @click="handleCheckUpdate"
            >
              <template #icon><t-icon name="refresh" /></template>
              检查更新
            </t-button>
          </div>
        </div>

        <div class="info-divider" />

        <!-- Web 端：登录后手动下载最新安装包（桌面 exe / 移动 apk） -->
        <template v-if="isWeb && loggedIn">
          <div class="info-row">
            <div class="info-label">获取安装包</div>
            <div class="info-value download-row">
              <t-button
                size="small"
                theme="primary"
                variant="outline"
                :href="links.exeUrl || undefined"
                target="_blank"
                :disabled="!links.exeUrl"
              >
                <template #icon><t-icon name="desktop" /></template>
                桌面端{{ links.desktopVersion ? ` v${links.desktopVersion}` : '' }}
              </t-button>
              <t-button
                size="small"
                theme="primary"
                variant="outline"
                :href="links.apkUrl || undefined"
                target="_blank"
                :disabled="!links.apkUrl"
              >
                <template #icon><t-icon name="mobile" /></template>
                移动端{{ links.mobileVersion ? ` v${links.mobileVersion}` : '' }}
              </t-button>
              <t-loading v-if="loading" size="small" />
            </div>
          </div>
          <div class="info-divider" />
        </template>

        <!-- 操作 -->
        <div class="profile-actions">
          <t-button v-if="loggedIn" theme="danger" variant="outline" @click="handleLogout">
            <template #icon><t-icon name="logout" /></template>
            退出登录
          </t-button>
          <t-button v-else theme="primary" @click="handleLogin">
            <template #icon><t-icon name="login" /></template>
            登录
          </t-button>
        </div>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { ref, onMounted, computed } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { useAuthSession } from '../composables/useAuthSession'
import { checkAndPrompt } from '../composables/useUpdater'
import { getCurrentVersion } from '../utils/version'
import { isTauriEnvironment } from '../api'
import { useDownloadLinks } from '../composables/useDownloadLinks'

const router = useRouter()
const { loggedIn, email, logout } = useAuthSession()

const version = ref('…')
const checkingUpdate = ref(false)
// 当前前端资源来源与版本（embedded/ota）：热更是否真正生效的唯一可视依据。
const frontendInfo = ref<{ source: string; version: string } | null>(null)
const isWeb = computed(() => !isTauriEnvironment())
const { links, loading, load } = useDownloadLinks()

onMounted(async () => {
  version.value = await getCurrentVersion()
  // 仅 Web 端展示手动下载区，进入时拉取最新安装包直链。
  if (isWeb.value) load()
  else {
    const { currentBundleInfo } = await import('../utils/hotUpdate')
    frontendInfo.value = await currentBundleInfo()
  }
})

async function handleCheckUpdate() {
  checkingUpdate.value = true
  // 优先走前端热更通道（免重装，下载后重启即生效）；热更无可用的再查完整版安装包。
  // 注意：热更的每种结果都必须如实反馈 —— 之前只认 staged、其余静默落到
  // 「已是最新版本」，导致热更被拒或失败时完全不可见（表现为「收不到热更」）。
  let hotNote = ''
  if (isTauriEnvironment()) {
    let mod: typeof import('../utils/hotUpdate') | null = null
    try {
      mod = await import('../utils/hotUpdate')
      const outcome = await mod.checkAndApplyHotUpdate()
      if (outcome.status === 'staged' || outcome.status === 'alreadyStaged') {
        MessagePlugin.success(mod.describeHotUpdate(outcome))
        checkingUpdate.value = false
        return
      }
      hotNote = mod.describeHotUpdate(outcome)
      console.warn('[profile] 前端热更未提供可用更新:', outcome)
    } catch (error) {
      hotNote = mod
        ? `前端热更通道调用失败：${mod.hotUpdateErrorMessage(error)}`
        : `前端热更模块加载失败：${String(error)}`
      console.warn('[profile] 前端热更通道异常:', error)
    }
  }
  try {
    const has = await checkAndPrompt(false)
    if (!has) {
      MessagePlugin.info(hotNote ? `${hotNote}；完整安装包已是最新` : '当前已是最新版本')
    } else if (hotNote) {
      MessagePlugin.info(hotNote)
    }
  } catch (error) {
    console.warn('[profile] 检查更新失败', error)
    MessagePlugin.error(hotNote ? `${hotNote}；安装包检查失败` : '检查更新失败，请稍后重试')
  } finally {
    checkingUpdate.value = false
  }
}

async function handleLogout() {
  await logout()
  MessagePlugin.success('已退出登录')
  router.push('/login')
}

function handleLogin() {
  router.push('/login')
}
</script>

<style scoped>
.profile-page {
  max-width: 680px;
}

.profile-card .card-header {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 17px;
  font-weight: 600;
  color: var(--text-primary);
}

.profile-body {
  padding: 4px 0;
}

.info-row {
  display: flex;
  align-items: center;
  min-height: 44px;
  padding: 6px 4px;
  gap: 16px;
}

.info-label {
  width: 96px;
  flex-shrink: 0;
  font-size: 13px;
  color: var(--text-muted);
}

.info-value {
  flex: 1;
  font-size: 13px;
  color: var(--text-primary);
}

.info-value .text-muted {
  color: var(--text-muted);
}

.info-divider {
  height: 1px;
  margin: 8px 0;
  background: var(--border);
}

.profile-actions {
  margin-top: 16px;
  display: flex;
  gap: 12px;
}

.download-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}
</style>
