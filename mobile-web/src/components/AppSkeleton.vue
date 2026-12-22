<script setup lang="ts">
// 页面加载骨架屏：列表页（若干卡片条）与详情页（导航占位 + 分区卡片）两种形态。
// 仅做 shimmer 动画；跟随系统「减弱动态效果」时停止动画。
withDefaults(defineProps<{ kind?: 'list' | 'detail'; count?: number }>(), {
  kind: 'list',
  count: 4,
})
</script>

<template>
  <div class="sk" :class="`sk--${kind}`" aria-hidden="true">
    <template v-if="kind === 'detail'">
      <div class="sk__card">
        <div class="sk__bar sk__bar--lg" style="width: 52%"></div>
        <div class="sk__bar" style="width: 86%"></div>
        <div class="sk__bar" style="width: 72%"></div>
        <div class="sk__bar" style="width: 80%"></div>
      </div>
      <div v-for="i in 2" :key="i" class="sk__card">
        <div class="sk__bar" style="width: 34%"></div>
        <div class="sk__bar" style="width: 90%"></div>
        <div class="sk__bar" style="width: 62%"></div>
      </div>
    </template>
    <template v-else>
      <div v-for="i in count" :key="i" class="sk__card">
        <div class="sk__bar sk__bar--lg" style="width: 46%"></div>
        <div class="sk__bar" style="width: 68%"></div>
        <div class="sk__bar" style="width: 82%"></div>
      </div>
    </template>
  </div>
</template>

<style scoped>
.sk {
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
  padding: 0.75rem 1rem 1rem;
}

.sk__card {
  padding: 0.95rem 1.05rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  display: flex;
  flex-direction: column;
  gap: 0.7rem;
}

.sk__bar {
  height: 0.9rem;
  border-radius: 6px;
  background: linear-gradient(90deg, var(--bg) 25%, var(--border) 50%, var(--bg) 75%);
  background-size: 200% 100%;
  animation: sk-shimmer 1.3s ease-in-out infinite;
}

.sk__bar--lg {
  height: 1.25rem;
}

@keyframes sk-shimmer {
  from {
    background-position: 200% 0;
  }
  to {
    background-position: -200% 0;
  }
}

@media (prefers-reduced-motion: reduce) {
  .sk__bar {
    animation: none;
  }
}
</style>
