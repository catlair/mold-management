<template>
  <t-button variant="outline" @click="toggleFullscreen">
    <template #icon><t-icon :name="isFullscreen ? 'close' : 'fullscreen'" /></template>
    {{ isFullscreen ? '退出全屏' : '全屏' }}
  </t-button>
</template>

<script setup lang="ts">
import { inject } from 'vue'
import type { Ref } from 'vue'

interface FullscreenContext {
  isFullscreen: Ref<boolean>
  toggleFullscreen: () => void
}

// 全屏能力由 App 布局层统一提供（useFullscreen），此处仅消费
const { isFullscreen, toggleFullscreen } = inject<FullscreenContext>('fullscreen')!
</script>
