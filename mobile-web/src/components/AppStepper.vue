<script setup lang="ts">
import { PlusIcon, MinusIcon } from 'tdesign-icons-vue-next'

const props = withDefaults(defineProps<{ modelValue: number; min?: number; max?: number; step?: number }>(), {
  min: 0,
  max: 99999,
  step: 1,
})
const emit = defineEmits<{ (e: 'update:modelValue', v: number): void }>()

function set(v: number) {
  const clamped = Math.max(props.min, Math.min(props.max, v))
  emit('update:modelValue', clamped)
}
</script>

<template>
  <div class="app-stepper">
    <button class="app-stepper__btn" @click="set(modelValue - step)">
      <MinusIcon />
    </button>
    <span class="app-stepper__value">{{ modelValue }}</span>
    <button class="app-stepper__btn app-stepper__btn--plus" @click="set(modelValue + step)">
      <PlusIcon />
    </button>
  </div>
</template>

<style scoped>
.app-stepper {
  display: inline-flex;
  align-items: center;
  gap: 0.75rem;
  background: var(--card);
  border: 1px solid var(--border);
  border-radius: 12px;
  padding: 0.3rem;
}

.app-stepper__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.75rem;
  height: 2.75rem;
  border: none;
  border-radius: 10px;
  font-size: 1.4rem;
  background: var(--brand-lighter);
  color: var(--brand);
  cursor: pointer;
}

.app-stepper__btn--plus {
  background: var(--brand);
  color: #fff;
}

.app-stepper__value {
  min-width: 2.5rem;
  text-align: center;
  font-size: 1.25rem;
  font-weight: 600;
  color: var(--text-primary);
}
</style>
