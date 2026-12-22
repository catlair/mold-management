<script setup lang="ts">
withDefaults(
  defineProps<{ type?: 'brand' | 'success' | 'warning' | 'danger' | 'muted' | 'outline'; size?: 'sm' | 'md' }>(),
  { type: 'brand', size: 'md' },
)
</script>

<template>
  <span class="app-tag" :class="[`app-tag--${type}`, `app-tag--${size}`]">
    <slot />
  </span>
</template>

<style scoped>
.app-tag {
  display: inline-flex;
  align-items: center;
  gap: 0.2rem;
  border-radius: 6px;
  font-weight: 500;
  white-space: nowrap;
  line-height: 1.4;
}

.app-tag--sm {
  font-size: 0.75rem;
  padding: 0.08rem 0.45rem;
}

.app-tag--md {
  font-size: 0.85rem;
  padding: 0.2rem 0.6rem;
}

.app-tag--brand {
  background: var(--brand-lighter);
  color: var(--brand);
}

.app-tag--success {
  background: var(--success-light);
  color: var(--success);
}

.app-tag--warning {
  background: var(--warning-light);
  color: var(--warning);
}

.app-tag--danger {
  background: var(--danger-light);
  color: var(--danger);
}

.app-tag--muted {
  background: var(--bg);
  color: var(--text-secondary);
}

.app-tag--outline {
  background: transparent;
  border: 1px solid var(--border);
  color: var(--text-secondary);
}
</style>
