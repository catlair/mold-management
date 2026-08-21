<template>
  <div class="theme-toggle-wrap" :class="{ 'is-collapsed': collapsed }">
    <t-popup
      v-model:visible="visible"
      placement="top"
      :attach="attachToBody"
      :offset="[0, 0]"
      :show-arrow="true"
      trigger="manual"
    >
      <!-- 默认 slot = 触发器（必须放在 t-popup 内部，否则 Popper 无法获取触发器位置） -->
      <button
        id="theme-toggle-trigger"
        class="theme-toggle"
        type="button"
        :aria-label="`当前主题：${currentLabel}`"
        :title="`主题：${currentLabel}`"
        :aria-expanded="visible"
        aria-haspopup="menu"
        @mouseenter="onEnter"
        @mouseleave="onLeave"
        @click.stop="toggle"
      >
        <t-icon :name="currentIcon" size="18px" />
        <span v-if="!collapsed" class="theme-label">{{ currentLabel }}</span>
        <t-icon v-if="!collapsed" name="chevron-up" class="theme-arrow" size="12px" />
      </button>

      <template #content>
        <div class="theme-popup" @click.stop @mouseenter="onEnter" @mouseleave="onLeave">
          <ul class="theme-popup-list" role="menu">
            <li
              v-for="opt in modeOptions"
              :key="opt.value"
              class="theme-popup-item"
              :class="{ 'is-active': themeMode === opt.value }"
              role="menuitemradio"
              :aria-checked="themeMode === opt.value"
              tabindex="0"
              @click="pickMode(opt.value)"
              @keydown.enter.prevent="pickMode(opt.value)"
              @keydown.space.prevent="pickMode(opt.value)"
            >
              <t-icon :name="opt.icon" class="theme-popup-item-icon" />
              <span class="theme-popup-item-label">{{ opt.label }}</span>
              <t-icon v-if="themeMode === opt.value" name="check" class="theme-popup-item-check" />
            </li>
          </ul>
          <div class="theme-hue-row" @click.stop>
            <span class="theme-hue-label">主色</span>
            <div class="theme-hue-swatches">
              <button
                v-for="opt in hueOptions"
                :key="opt.value"
                type="button"
                class="theme-hue-swatch"
                :class="{ 'is-active': hue === opt.value }"
                :style="{ background: isDark ? opt.previewDark : opt.preview }"
                :title="opt.label"
                :aria-label="`主色：${opt.label}`"
                @click="setHue(opt.value)"
              />
            </div>
          </div>
        </div>
      </template>
    </t-popup>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useTheme, type ThemeMode } from '../composables/useTheme'

withDefaults(defineProps<{
  collapsed?: boolean
}>(), {
  collapsed: false,
})

const { themeMode, hue, isDark, setTheme, setHue, hueOptions } = useTheme()

const visible = ref(false)
const pinned = ref(false)
const hovered = ref(false)
let hideTimer: number | null = null

function clearHideTimer() {
  if (hideTimer !== null) {
    clearTimeout(hideTimer)
    hideTimer = null
  }
}

function sync() {
  visible.value = pinned.value || hovered.value
}

function onEnter() {
  clearHideTimer()
  hovered.value = true
  sync()
}

function onLeave() {
  hovered.value = false
  clearHideTimer()
  // 悬停意图缓冲：移开时不立即关闭，给鼠标穿过间隙进入面板留时间，避免闪烁
  hideTimer = window.setTimeout(() => {
    hideTimer = null
    sync()
  }, 150)
}

function toggle() {
  pinned.value = !pinned.value
  sync()
}

const modeOptions: { value: ThemeMode; label: string; icon: string }[] = [
  { value: 'light', label: '浅色', icon: 'sunny' },
  { value: 'dark', label: '深色', icon: 'moon' },
  { value: 'system', label: '跟随系统', icon: 'system-2' },
]

const currentLabel = computed(() => modeOptions.find((m) => m.value === themeMode.value)?.label ?? '')
const currentIcon = computed(() => modeOptions.find((m) => m.value === themeMode.value)?.icon ?? 'computer')

/** t-popup attach 节点：渲染到 body，避开侧边栏 overflow 裁剪 */
function attachToBody(): HTMLElement {
  return document.body
}

function pickMode(mode: ThemeMode) {
  setTheme(mode)
  clearHideTimer()
  pinned.value = false
  sync()
}

function onDocPointerDown(ev: PointerEvent) {
  const t = ev.target as HTMLElement | null
  if (!t) return
  if (t.closest('#theme-toggle-trigger')) return
  if (t.closest('.theme-popup')) return
  clearHideTimer()
  pinned.value = false
  hovered.value = false
  sync()
}

onMounted(() => {
  // 鼠标外部点击关闭（兜底：避免 mousedown trigger 失效时无法关闭）
  document.addEventListener('pointerdown', onDocPointerDown, true)
})

onBeforeUnmount(() => {
  clearHideTimer()
  document.removeEventListener('pointerdown', onDocPointerDown, true)
})
</script>

<style scoped>
.theme-toggle-wrap {
  padding: 0 8px 8px;
}

/* 折叠态：紧凑图标按钮风格 */
.theme-toggle-wrap.is-collapsed {
  padding: 0 5px 4px;
}

.theme-toggle-wrap.is-collapsed .theme-toggle {
  min-height: 36px;
  padding: 0;
  border-radius: 8px;
}

.theme-toggle-wrap.is-collapsed .theme-toggle .t-icon {
  font-size: 20px;
}

.theme-toggle {
  width: 100%;
  min-height: 38px;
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

@media (prefers-reduced-motion: reduce) {
  .theme-toggle {
    transition: none;
  }
}
</style>

<style>
/* 弹层内容在 teleport 内渲染，使用 :deep() / scoped 样式无法触达。
   走全局样式；样式名空间用 .theme-popup 前缀避免污染。 */
.theme-popup {
  min-width: 168px;
  background: var(--td-bg-color-container, #fff);
  border-radius: 8px;
  padding: 6px 0;
  box-shadow: 0 6px 24px rgba(23, 34, 51, 0.12);
  border: 1px solid var(--td-border-level-1-color, #dfe4ea);
  user-select: none;
}

.theme-popup-list {
  list-style: none;
  margin: 0;
  padding: 0;
}

.theme-popup-item {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 7px 12px;
  font-size: 13px;
  color: var(--td-text-color-primary, #1d2735);
  cursor: pointer;
  transition: background-color 0.15s ease, color 0.15s ease;
}

.theme-popup-item:hover {
  background: var(--td-bg-color-container-hover, #f3f5fa);
}

.theme-popup-item.is-active {
  color: var(--td-brand-color, var(--primary));
  font-weight: 600;
  background: var(--td-brand-color-light, rgba(0, 82, 217, 0.08));
}

.theme-popup-item-icon {
  font-size: 16px;
  flex-shrink: 0;
}

.theme-popup-item-label {
  flex: 1;
}

.theme-popup-item-check {
  font-size: 14px;
  color: var(--td-brand-color, var(--primary));
}

.theme-hue-row {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px 12px 8px;
  margin-top: 4px;
  border-top: 1px solid var(--td-border-level-1-color, #dfe4ea);
  cursor: default;
}

.theme-hue-label {
  font-size: 12px;
  color: var(--td-text-color-placeholder, #8a94a6);
  white-space: nowrap;
}

.theme-hue-swatches {
  display: flex;
  gap: 6px;
  flex: 1;
  justify-content: flex-end;
}

.theme-hue-swatch {
  width: 18px;
  height: 18px;
  border-radius: 50%;
  border: 2px solid transparent;
  padding: 0;
  cursor: pointer;
  box-shadow: 0 0 0 1px var(--td-border-level-2-color, #cdd4dd);
  transition: transform 0.15s ease, box-shadow 0.15s ease;
}

.theme-hue-swatch:hover {
  transform: scale(1.12);
}

.theme-hue-swatch.is-active {
  border-color: var(--td-text-color-primary, #fff);
  box-shadow: 0 0 0 2px var(--td-brand-color, var(--primary));
}

@media (prefers-reduced-motion: reduce) {
  .theme-hue-swatch {
    transition: none;
  }
}
</style>
