<script setup lang="ts">
import { FolderIcon } from 'tdesign-icons-vue-next'

withDefaults(defineProps<{ text?: string }>(), { text: '暂无数据' })
</script>

<template>
  <div class="app-empty">
    <FolderIcon class="app-empty__icon" />
    <p class="app-empty__text">{{ text }}</p>
  </div>
</template>

<style scoped>
.app-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 0.6rem;
  padding: 3rem 1rem;
  color: var(--text-muted);
}

.app-empty__icon {
  font-size: 3rem;
  opacity: 0.5;
}

.app-empty__text {
  font-size: 1rem;
}
</style>
