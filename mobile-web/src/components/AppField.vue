<script setup lang="ts">
withDefaults(defineProps<{ label?: string; required?: boolean; tip?: string }>(), { required: false })
</script>

<template>
  <div class="app-field">
    <div v-if="label" class="app-field__label">
      <span v-if="required" class="app-field__star">*</span>
      <span class="app-field__text">{{ label }}</span>
    </div>
    <div class="app-field__body">
      <slot />
    </div>
    <p v-if="tip" class="app-field__tip">{{ tip }}</p>
  </div>
</template>

<style scoped>
.app-field {
  display: flex;
  flex-direction: column;
  gap: 0.4rem;
}

.app-field__label {
  display: inline-flex;
  align-items: center;
  gap: 0.15rem;
}

.app-field__star {
  color: var(--danger);
  font-weight: 600;
}

.app-field__text {
  font-size: 1rem;
  font-weight: 500;
  color: var(--text-primary);
}

.app-field__body {
  width: 100%;
}

.app-field__tip {
  font-size: 0.8rem;
  color: var(--text-muted);
}
</style>
