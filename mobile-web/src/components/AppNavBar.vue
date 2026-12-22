<script setup lang="ts">
import { useRouter } from 'vue-router'
import { ArrowLeftIcon } from 'tdesign-icons-vue-next'

withDefaults(defineProps<{ title: string; showBack?: boolean }>(), { showBack: false })
const router = useRouter()
</script>

<template>
  <header class="m-navbar">
    <div class="m-navbar__left">
      <button v-if="showBack" class="m-navbar__back" @click="router.back()">
        <ArrowLeftIcon />
      </button>
    </div>
    <h1 class="m-navbar__title">{{ title }}</h1>
    <div class="m-navbar__right">
      <slot name="right" />
    </div>
  </header>
</template>

<style scoped>
.m-navbar {
  position: sticky;
  top: 0;
  z-index: 50;
  display: grid;
  /* 中间列限宽让超长标题走省略号，不挤压右侧按钮（如 PDF 预览的长文件名） */
  grid-template-columns: 1fr minmax(0, 2fr) 1fr;
  align-items: center;
  gap: 0.25rem;
  height: 3rem;
  padding: 0 0.5rem;
  background: var(--card);
  border-bottom: 1px solid var(--border);
}

.m-navbar__left {
  display: inline-flex;
  align-items: center;
  min-width: 0;
}

.m-navbar__back {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  width: 2.5rem;
  height: 2.5rem;
  border: none;
  background: transparent;
  color: var(--text-primary);
  font-size: 1.4rem;
  cursor: pointer;
}

.m-navbar__title {
  min-width: 0;
  font-size: 1.15rem;
  font-weight: 600;
  color: var(--text-primary);
  text-align: center;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.m-navbar__right {
  display: inline-flex;
  align-items: center;
  justify-self: end;
  min-width: 0;
  gap: 0.25rem;
}
</style>
