<template>
  <div class="page-container" :class="{ 'is-fullscreen': isFullscreen }">
    <t-card :header-bordered="true">
      <template #header>
        <div class="card-header">
          <span>{{ title }}</span>
          <div class="header-right">
            <slot name="header-extra" />
            <t-button variant="outline" @click="toggleFullscreen">
              <template #icon><t-icon :name="isFullscreen ? 'close' : 'fullscreen'" /></template>
              {{ isFullscreen ? '退出全屏' : '全屏' }}
            </t-button>
          </div>
        </div>
      </template>

      <t-tabs v-model="activeTab">
        <slot />
      </t-tabs>
    </t-card>

    <t-button v-if="isFullscreen" class="fullscreen-exit-btn" theme="danger" shape="circle" @click="toggleFullscreen">
      <template #icon><t-icon name="close" size="20px" /></template>
    </t-button>
  </div>
</template>

<script setup lang="ts">
import { ref, provide, onMounted, onUnmounted } from 'vue'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { showDetailedError } from '../utils/errorFeedback'
import { isTauriEnvironment } from '../api'

defineProps<{ title: string }>()

const isFullscreen = ref(false)
const activeTab = ref('info')
const isTauri = isTauriEnvironment()

provide('isFullscreen', isFullscreen)

async function toggleFullscreen() {
  if (!isTauri) return
  const next = !isFullscreen.value
  isFullscreen.value = next
  try {
    await getCurrentWindow().setFullscreen(next)
  } catch (error) {
    isFullscreen.value = !next
    showDetailedError(next ? '进入全屏' : '退出全屏', error)
  }
}

onMounted(async () => {
  if (isTauri) {
    try {
      isFullscreen.value = await getCurrentWindow().isFullscreen()
    } catch (error) {
      showDetailedError('读取全屏状态', error)
    }
  }
  document.addEventListener('keydown', onKeydown)
})
onUnmounted(() => { document.removeEventListener('keydown', onKeydown) })

function onKeydown(e: KeyboardEvent) {
  if (e.key === 'Escape' && isFullscreen.value) toggleFullscreen()
}

defineExpose({ isFullscreen, activeTab })
</script>

<style scoped>
.fullscreen-exit-btn {
  position: fixed;
  top: 12px;
  right: 12px;
  z-index: 2001;
  box-shadow: 0 2px 12px rgba(0, 0, 0, 0.15);
}
</style>
