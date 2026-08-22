<template>
  <!-- 弹窗模式：实际输入时弹出。 -->
  <Teleport v-if="!inline && visible" to="body">
    <div
      class="tolerance-keyboard"
      :style="panelStyle"
      role="dialog"
      aria-label="公差输入虚拟键盘"
      @mousedown.prevent.stop
    >
      <div class="keyboard-head">
        <span>公差输入</span>
        <t-button variant="text" size="small" aria-label="关闭虚拟键盘" @click="$emit('close')">
          <template #icon><t-icon name="close" /></template>
        </t-button>
      </div>

      <div class="keyboard-main">
        <div class="number-grid">
          <button v-for="key in numberKeys" :key="key" type="button" class="vk-key vk-number" @click="$emit('insert', key)">{{ key }}</button>
        </div>
        <div class="quick-grid">
          <button v-for="key in quickKeys" :key="key" type="button" class="vk-key vk-quick" @click="$emit('insert', key)">{{ key }}</button>
        </div>
      </div>

      <div class="keyboard-actions">
        <button type="button" class="vk-key vk-action" @click="$emit('backspace')"><t-icon name="arrow-left" /> 退格</button>
        <button type="button" class="vk-key vk-action" @click="$emit('clear')">清空</button>
        <button type="button" class="vk-key vk-action vk-done" @click="$emit('done')">完成</button>
      </div>
    </div>
  </Teleport>

  <!-- 嵌入式预览模式：与真实弹窗 1:1 像素级一致，仅按钮禁用以防误触。 -->
  <div
    v-if="inline"
    class="tolerance-keyboard tolerance-keyboard-inline"
    role="region"
    aria-label="公差输入虚拟键盘预览"
  >
    <div class="keyboard-head">
      <span>公差输入</span>
      <t-button variant="text" size="small" aria-label="关闭虚拟键盘" disabled>
        <template #icon><t-icon name="close" /></template>
      </t-button>
    </div>
    <div class="keyboard-main">
      <div class="number-grid">
        <button v-for="key in numberKeys" :key="key" type="button" class="vk-key vk-number" disabled>{{ key }}</button>
      </div>
      <div class="quick-grid">
        <button v-for="key in quickKeys" :key="key" type="button" class="vk-key vk-quick" disabled>{{ key }}</button>
      </div>
    </div>
    <div class="keyboard-actions">
      <button type="button" class="vk-key vk-action" disabled>退格</button>
      <button type="button" class="vk-key vk-action" disabled>清空</button>
      <button type="button" class="vk-key vk-action vk-done" disabled>完成</button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed } from 'vue'

const props = withDefaults(defineProps<{
  visible: boolean
  quickKeys: string[]
  /**
   * 设为 true 时嵌入到当前页面静态展示，不 Teleport、不定位，按钮全部禁用。
   * 用于「系统与外观」设置页面的实时预览，保持与真实弹窗一致的布局与样式。
   */
  inline?: boolean
  anchorRect?: { left: number; top: number; bottom: number; width: number } | null
}>(), {
  inline: false,
  anchorRect: null,
})

defineEmits<{
  insert: [value: string]
  backspace: []
  clear: []
  done: []
  close: []
}>()

const numberKeys = ['7', '8', '9', '4', '5', '6', '1', '2', '3', '0', '00', '.']

const panelStyle = computed(() => {
  const rect = props.anchorRect
  if (!rect || typeof window === 'undefined') return {}
  const panelWidth = 420
  const left = Math.min(Math.max(8, rect.left), Math.max(8, window.innerWidth - panelWidth - 8))
  // 优先显示在输入框下方；下方空间不足时翻到上方。
  const estimatedHeight = 245
  const below = rect.bottom + 8
  const top = below + estimatedHeight <= window.innerHeight
    ? below
    : Math.max(8, rect.top - estimatedHeight - 8)
  return { left: `${left}px`, top: `${top}px` }
})
</script>

<style scoped>
.tolerance-keyboard {
  position: fixed;
  z-index: 5000;
  width: 420px;
  max-width: calc(100vw - 16px);
  padding: 10px;
  box-sizing: border-box;
  border: 1px solid var(--border-strong);
  border-radius: 12px;
  background: var(--card-bg);
  color: var(--text-primary);
  box-shadow: 0 14px 38px rgba(15, 23, 42, 0.22);
  user-select: none;
}
.keyboard-head {
  height: 30px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0 2px 7px 6px;
  border-bottom: 1px solid var(--border);
  font-size: 13px;
  font-weight: 600;
}
.keyboard-main { display: grid; grid-template-columns: 142px 1fr; gap: 9px; padding-top: 9px; }
.number-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 6px; }
.quick-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px; align-content: start; max-height: 170px; overflow-y: auto; }
.vk-key {
  min-height: 36px;
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--surface-muted);
  color: var(--text-primary);
  font-family: inherit;
  font-size: 14px;
  cursor: pointer;
  transition: background-color .14s ease, border-color .14s ease, transform .08s ease;
}
.vk-key:hover { background: var(--surface-hover); border-color: var(--primary); }
.vk-key:active { transform: scale(.96); }
.vk-number { font-size: 16px; font-variant-numeric: tabular-nums; }
.vk-quick { padding: 4px 6px; overflow-wrap: anywhere; }
.keyboard-actions { display: grid; grid-template-columns: 1fr 1fr 1.25fr; gap: 7px; padding-top: 9px; }
.vk-action { display: inline-flex; align-items: center; justify-content: center; gap: 5px; }
.vk-done { border-color: var(--primary); background: var(--primary); color: #fff; }
.vk-done:hover { background: var(--primary-light); color: #fff; }

/* 嵌入式预览模式：不脱离文档流，按钮全部 disabled，自适应容器宽度。 */
.tolerance-keyboard-inline {
  position: static;
  width: 100%;
  max-width: 420px;
}
.tolerance-keyboard-inline .vk-key {
  cursor: default;
}
.tolerance-keyboard-inline .vk-key:hover {
  background: var(--surface-muted);
  border-color: var(--border);
}
.tolerance-keyboard-inline .vk-key:active {
  transform: none;
}
</style>
