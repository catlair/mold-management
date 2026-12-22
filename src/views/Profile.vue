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
        <!-- 运行模式 -->
        <div class="info-row">
          <div class="info-label">运行模式</div>
          <div class="info-value">
            <t-tag theme="success" variant="light">纯本地模式</t-tag>
          </div>
        </div>
        <div class="info-row">
          <div class="info-label">数据存储</div>
          <div class="info-value">
            <span>本机 SQLite 数据库（设置 → 数据与备份 可查看与切换）</span>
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
        <div class="info-row">
          <div class="info-label">构建信息</div>
          <div class="info-value">
            <span>{{ buildInfo }}</span>
          </div>
        </div>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { ref, onMounted } from 'vue'
import { getCurrentVersion } from '../utils/version'

// vite.config.ts 通过 define 注入的构建信息。
declare const __BUILD_TIME__: string
declare const __GIT_HASH__: string

const version = ref('…')
const buildInfo = `${__GIT_HASH__} · ${new Date(__BUILD_TIME__).toLocaleString('zh-CN')}`

onMounted(async () => {
  version.value = await getCurrentVersion()
})
</script>

<style scoped>
.profile-page {
  padding: 20px;
  display: flex;
  justify-content: center;
}
.profile-card {
  width: 100%;
  max-width: 640px;
}
.card-header {
  display: flex;
  align-items: center;
  gap: 8px;
  font-weight: 600;
}
.profile-body {
  display: flex;
  flex-direction: column;
}
.info-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 4px;
}
.info-label {
  color: var(--td-text-color-secondary);
  flex-shrink: 0;
}
.info-value {
  text-align: right;
  word-break: break-all;
}
.info-divider {
  height: 1px;
  background: var(--td-border-level-1-color);
  margin: 8px 0;
}
.text-muted {
  color: var(--td-text-color-placeholder);
}
</style>
