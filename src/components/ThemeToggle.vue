<template>
  <t-dropdown trigger="click" placement="top-start" @click="handleCommand">
    <button
      class="theme-toggle"
      type="button"
      :aria-label="`当前主题：${currentLabel}，点击切换`"
      :title="`主题：${currentLabel}`"
    >
      <t-icon :name="currentIcon" size="18px" />
      <span v-if="!collapsed" class="theme-label">{{ currentLabel }}</span>
      <t-icon v-if="!collapsed" name="chevron-up" class="theme-arrow" size="12px" />
    </button>
    <template #content>
      <t-dropdown-menu>
        <t-dropdown-item value="light" :active="themeMode === 'light'" @click="setTheme('light')">
          <template #prefix-icon><t-icon name="sunny" /></template>
          浅色
        </t-dropdown-item>
        <t-dropdown-item value="dark" :active="themeMode === 'dark'" @click="setTheme('dark')">
          <template #prefix-icon><t-icon name="moon" /></template>
          深色
        </t-dropdown-item>
        <t-dropdown-item value="system" :active="themeMode === 'system'" @click="setTheme('system')">
          <template #prefix-icon><t-icon name="computer" /></template>
          跟随系统
        </t-dropdown-item>
      </t-dropdown-menu>
    </template>
  </t-dropdown>
</template>

<script setup lang="ts">
import { computed } from 'vue'
import { useTheme, type ThemeMode } from '../composables/useTheme'

withDefaults(defineProps<{
  collapsed?: boolean
}>(), {
  collapsed: false,
})

const { themeMode, setTheme } = useTheme()

const currentLabel = computed(() => ({
  light: '浅色',
  dark: '深色',
  system: '跟随系统',
})[themeMode.value])

const currentIcon = computed(() => ({
  light: 'sunny',
  dark: 'moon',
  system: 'computer',
})[themeMode.value])

function handleCommand(data: { value?: ThemeMode }) {
  if (data.value) setTheme(data.value)
}
</script>

<style scoped>
.theme-toggle {
  width: calc(100% - 16px);
  min-height: 38px;
  margin: 0 8px 8px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 9px;
  color: var(--sidebar-text);
  background: transparent;
  border: 1px solid transparent;
  border-radius: 8px;
  cursor: pointer;
  transition: background-color 0.2s ease, border-color 0.2s ease, color 0.2s ease, transform 0.2s ease;
}

.theme-toggle:hover {
  color: var(--primary);
  background: var(--sidebar-hover);
  border-color: var(--border);
}

.theme-toggle:active {
  transform: scale(0.98);
}

.theme-toggle:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.theme-label {
  flex: 1;
  text-align: left;
  font-size: 13px;
  font-weight: 500;
}

.theme-arrow {
  opacity: 0.6;
}

.t-dropdown-item.t-is-active {
  color: var(--td-brand-color, var(--primary));
  font-weight: 600;
  background: var(--sidebar-active);
}

@media (prefers-reduced-motion: reduce) {
  .theme-toggle {
    transition: none;
  }
}
</style>
