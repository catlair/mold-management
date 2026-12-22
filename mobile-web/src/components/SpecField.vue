<script setup lang="ts">
// 移动端规格输入框（对齐桌面端 SpecInput 的核心行为 + Flutter PWA 的辅助输入键盘）：
// - 输入时实时解析预览「将保存为」，失焦统一为规范显示值（如 4.2 x 13 → 4.2 × 13）；
// - 聚焦时底部弹出公差快捷键条（± ~ × 等），点按在光标处插入，不抢输入框焦点。
import { computed, nextTick, ref, watch } from 'vue'
import { parseSpecText } from '../utils/specNormalize'

const props = withDefaults(defineProps<{
  modelValue?: string
  placeholder?: string
}>(), {
  modelValue: '',
  placeholder: '',
})

const emit = defineEmits<{
  (e: 'update:modelValue', value: string): void
}>()

const value = ref(props.modelValue ?? '')
watch(
  () => props.modelValue,
  (v) => {
    if (v !== value.value) value.value = v ?? ''
  },
)
watch(value, (v) => emit('update:modelValue', v))

const parsed = computed(() => parseSpecText(value.value))

const rootRef = ref<HTMLElement | null>(null)
const inputEl = ref<HTMLInputElement | null>(null)
const keyboardVisible = ref(false)
// 系统软键盘遮挡的像素高度：键条需从视口底部上抬同样距离（部分 WebView 不支持
// interactive-widget=resizes-content，fixed bottom:0 的键条会被软键盘盖住）
const keyboardOverlap = ref(0)

// 与桌面端公差键盘默认快捷键一致
const QUICK_KEYS = ['+', '-', '±', '/', '~', '×', '=', 'W', 'Φ', '介', '介厚', '垫', '束', '割尾']

function updateKeyboardOverlap() {
  const vv = window.visualViewport
  if (!vv) return
  const covered = Math.max(0, Math.round(window.innerHeight - vv.height - vv.offsetTop))
  keyboardOverlap.value = covered
}

function startOverlapTracking() {
  updateKeyboardOverlap()
  window.visualViewport?.addEventListener('resize', updateKeyboardOverlap)
  window.visualViewport?.addEventListener('scroll', updateKeyboardOverlap)
}

function stopOverlapTracking() {
  keyboardOverlap.value = 0
  window.visualViewport?.removeEventListener('resize', updateKeyboardOverlap)
  window.visualViewport?.removeEventListener('scroll', updateKeyboardOverlap)
}

function captureInput() {
  inputEl.value = rootRef.value?.querySelector('input') ?? null
}

function onFocus() {
  captureInput()
  keyboardVisible.value = true
  startOverlapTracking()
}

function onBlur() {
  // 点按快捷键条时 pointerdown 被 preventDefault，不会触发失焦；走到这里说明点了别处
  normalizeValue()
  keyboardVisible.value = false
  stopOverlapTracking()
}

/** 失焦/完成确认：把输入统一为规范显示值（未识别格式按原文保存）。不重新聚焦输入框。 */
function normalizeValue() {
  if (!value.value.trim()) return
  const normalized = parsed.value.display
  if (normalized && normalized !== value.value) value.value = normalized
}

async function restoreCursor(position: number) {
  await nextTick()
  const input = inputEl.value ?? rootRef.value?.querySelector('input') ?? null
  inputEl.value = input
  if (!input) return
  input.focus({ preventScroll: true })
  input.setSelectionRange(position, position)
}

function insertAtCursor(text: string) {
  const input = inputEl.value ?? rootRef.value?.querySelector('input') ?? null
  inputEl.value = input
  if (!input) {
    value.value += text
    return
  }
  const start = Math.min(input.selectionStart ?? value.value.length, value.value.length)
  const end = Math.min(input.selectionEnd ?? start, value.value.length)
  value.value = `${value.value.slice(0, start)}${text}${value.value.slice(end)}`
  restoreCursor(start + text.length)
}

/** 完成输入：规范化 + 收起键盘条。 */
function finishInput() {
  normalizeValue()
  keyboardVisible.value = false
  stopOverlapTracking()
  inputEl.value?.blur()
}
</script>

<template>
  <div ref="rootRef" class="spec-field">
    <t-input v-model="value" size="large" :placeholder="placeholder" clearable @focus="onFocus" @blur="onBlur" />
    <div v-if="value.trim()" class="spec-field__hint" :class="{ 'is-warn': !!parsed.warning }">
      <template v-if="parsed.warning">{{ parsed.warning }}</template>
      <template v-else-if="parsed.kind === 'text'">将以原文保存（未识别为尺寸/公差格式）</template>
      <template v-else-if="parsed.display !== value">将保存为 <b>{{ parsed.display }}</b></template>
      <template v-else>&nbsp;</template>
    </div>

    <!-- 公差辅助键盘：pointerdown 阻止默认以保持输入框焦点；被软键盘遮挡时整体上抬 -->
    <div
      v-if="keyboardVisible"
      class="spec-field__keyboard"
      :style="keyboardOverlap > 0 ? { bottom: `${keyboardOverlap}px` } : undefined"
    >
      <button
        v-for="key in QUICK_KEYS"
        :key="key"
        type="button"
        class="spec-field__key"
        @pointerdown.prevent
        @click="insertAtCursor(key)"
      >
        {{ key }}
      </button>
      <button type="button" class="spec-field__key spec-field__key--done" @pointerdown.prevent @click="finishInput">
        完成
      </button>
    </div>
  </div>
</template>

<style scoped>
.spec-field__hint {
  margin-top: 0.15rem;
  min-height: 1.1rem;
  font-size: 0.78rem;
  line-height: 1.1rem;
  color: var(--text-muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.spec-field__hint.is-warn {
  color: #e6a23c;
}

.spec-field__hint b {
  color: var(--brand);
  font-weight: 600;
  font-variant-numeric: tabular-nums;
}

/* 公差快捷键条：固定在视口底部（viewport interactive-widget=resizes-content，
   软键盘弹出时视口收缩，键条自然悬在软键盘上方） */
.spec-field__keyboard {
  position: fixed;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 3000;
  display: flex;
  align-items: center;
  gap: 0.4rem;
  padding: 0.5rem 0.6rem calc(0.5rem + var(--safe-bottom));
  background: var(--card);
  border-top: 1px solid var(--border);
  box-shadow: 0 -4px 16px rgba(15, 23, 42, 0.12);
  overflow-x: auto;
  user-select: none;
  -webkit-user-select: none;
}

.spec-field__key {
  flex-shrink: 0;
  min-width: 2.4rem;
  padding: 0.55rem 0.6rem;
  border: 1px solid var(--border);
  border-radius: 9px;
  background: var(--bg);
  color: var(--text-primary);
  font-size: 1rem;
  line-height: 1;
  cursor: pointer;
}

.spec-field__key:active {
  transform: scale(0.94);
  border-color: var(--brand);
  color: var(--brand);
}

.spec-field__key--done {
  margin-left: auto;
  border-color: var(--brand);
  background: var(--brand);
  color: #fff;
  font-weight: 600;
}
</style>
