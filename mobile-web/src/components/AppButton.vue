<script setup lang="ts">
withDefaults(
  defineProps<{
    variant?: 'primary' | 'outline' | 'danger' | 'success' | 'text'
    block?: boolean
    disabled?: boolean
    size?: 'md' | 'lg'
  }>(),
  { variant: 'primary', block: true, disabled: false, size: 'lg' },
)
defineEmits<{ (e: 'click', ev: MouseEvent): void }>()
</script>

<template>
  <button
    class="app-btn"
    :class="[`app-btn--${variant}`, `app-btn--${size}`, { 'app-btn--block': block }]"
    :disabled="disabled"
    @click="$emit('click', $event)"
  >
    <slot />
  </button>
</template>

<style scoped>
.app-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.4rem;
  border: none;
  font-weight: 600;
  cursor: pointer;
  user-select: none;
  transition:
    opacity 0.15s,
    transform 0.08s;
}

.app-btn:active {
  transform: scale(0.98);
}

.app-btn:disabled {
  opacity: 0.5;
  cursor: not-allowed;
}

.app-btn--md {
  height: 2.6rem;
  padding: 0 1.2rem;
  font-size: 1rem;
  border-radius: 10px;
}

.app-btn--lg {
  height: 3.25rem;
  padding: 0 1.5rem;
  font-size: 1.1rem;
  border-radius: 12px;
}

.app-btn--block {
  width: 100%;
}

.app-btn--primary {
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  color: #fff;
  box-shadow: 0 4px 12px rgba(61, 111, 224, 0.25);
}

.app-btn--outline {
  background: transparent;
  border: 2px solid var(--brand);
  color: var(--brand);
}

.app-btn--danger {
  background: var(--danger);
  color: #fff;
}

.app-btn--success {
  background: var(--success);
  color: #fff;
}

.app-btn--text {
  background: transparent;
  color: var(--brand);
  height: auto;
  padding: 0.25rem 0.75rem;
}
</style>
