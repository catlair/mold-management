<script setup lang="ts">
// 全屏图片查看器：左右滑动切换、双指捏合/双击缩放、缩放后拖动平移，支持下载与跳转编辑。
import { computed, ref } from 'vue'
import { CloseIcon, EditIcon, DownloadIcon, ChevronLeftIcon, ChevronRightIcon } from 'tdesign-icons-vue-next'

const props = defineProps<{
  items: { id: string; name: string; url: string }[]
  startIndex: number
}>()

const emit = defineEmits<{
  (e: 'close'): void
  (e: 'edit', id: string): void
}>()

const index = ref(Math.max(0, Math.min(props.startIndex, props.items.length - 1)))
const scale = ref(1)
const tx = ref(0)
const ty = ref(0)

const current = computed(() => props.items[index.value])

function reset() {
  scale.value = 1
  tx.value = 0
  ty.value = 0
}

function go(delta: number) {
  const next = index.value + delta
  if (next < 0 || next >= props.items.length) return
  index.value = next
  reset()
}

function onEdit() {
  if (current.value) emit('edit', current.value.id)
}

function onDownload() {
  if (!current.value) return
  const a = document.createElement('a')
  a.href = current.value.url
  a.download = current.value.name
  a.click()
}

// ---- 手势 ----
let startX = 0
let lastX = 0
let lastY = 0
let pinchStartDist = 0
let pinchBaseScale = 1

function onTouchStart(e: TouchEvent) {
  startX = lastX = e.touches[0].clientX
  lastY = e.touches[0].clientY
  if (e.touches.length === 2) {
    pinchStartDist = Math.hypot(
      e.touches[0].clientX - e.touches[1].clientX,
      e.touches[0].clientY - e.touches[1].clientY,
    )
    pinchBaseScale = scale.value
  }
}

function onTouchMove(e: TouchEvent) {
  if (e.touches.length === 2 && pinchStartDist > 0) {
    const dist = Math.hypot(
      e.touches[0].clientX - e.touches[1].clientX,
      e.touches[0].clientY - e.touches[1].clientY,
    )
    scale.value = Math.min(5, Math.max(1, pinchBaseScale * (dist / pinchStartDist)))
    if (scale.value === 1) reset()
    return
  }
  if (scale.value > 1) {
    tx.value += e.touches[0].clientX - lastX
    ty.value += e.touches[0].clientY - lastY
  }
  lastX = e.touches[0].clientX
  lastY = e.touches[0].clientY
}

function onTouchEnd(e: TouchEvent) {
  pinchStartDist = 0
  if (scale.value > 1) return
  const dx = e.changedTouches[0].clientX - startX
  if (dx < -50) go(1)
  else if (dx > 50) go(-1)
  else reset()
}

function onDblClick(e: MouseEvent) {
  if (scale.value > 1) {
    reset()
    return
  }
  // 以点击点为中心放大
  const rect = (e.target as HTMLElement).getBoundingClientRect()
  const cx = e.clientX - rect.left - rect.width / 2
  const cy = e.clientY - rect.top - rect.height / 2
  scale.value = 2.5
  tx.value = -cx * 1.5
  ty.value = -cy * 1.5
}
</script>

<template>
  <div class="viewer" @touchstart.passive="onTouchStart" @touchmove.passive="onTouchMove" @touchend="onTouchEnd">
    <div class="viewer__bar">
      <span class="viewer__name">{{ current?.name }}</span>
      <span class="viewer__count">{{ index + 1 }}/{{ items.length }}</span>
      <button class="viewer__btn" @click="onEdit"><EditIcon /></button>
      <button class="viewer__btn" @click="onDownload"><DownloadIcon /></button>
      <button class="viewer__btn" @click="$emit('close')"><CloseIcon /></button>
    </div>

    <img
      v-if="current"
      :src="current.url"
      class="viewer__img"
      :style="{ transform: `translate(${tx}px, ${ty}px) scale(${scale})` }"
      @dblclick="onDblClick"
      alt=""
    />

    <button v-if="index > 0" class="viewer__nav viewer__nav--prev" @click="go(-1)"><ChevronLeftIcon /></button>
    <button v-if="index < items.length - 1" class="viewer__nav viewer__nav--next" @click="go(1)"><ChevronRightIcon /></button>
  </div>
</template>

<style scoped>
.viewer {
  position: fixed;
  inset: 0;
  z-index: 4000;
  background: rgba(0, 0, 0, 0.94);
  display: flex;
  align-items: center;
  justify-content: center;
  overflow: hidden;
  touch-action: none;
}

.viewer__bar {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  display: flex;
  align-items: center;
  gap: 0.6rem;
  padding: calc(0.6rem + var(--safe-top, 0px)) 0.9rem 0.6rem;
  background: linear-gradient(rgba(0, 0, 0, 0.6), transparent);
  color: #fff;
  z-index: 2;
}

.viewer__name {
  flex: 1;
  min-width: 0;
  font-size: 0.9rem;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.viewer__count {
  flex-shrink: 0;
  font-size: 0.8rem;
  opacity: 0.75;
}

.viewer__btn {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.2rem;
  height: 2.2rem;
  border: none;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.16);
  color: #fff;
  font-size: 1.1rem;
  cursor: pointer;
}

.viewer__img {
  max-width: 100vw;
  max-height: 100vh;
  object-fit: contain;
  transition: transform 0.12s ease-out;
  user-select: none;
  -webkit-user-drag: none;
}

.viewer__nav {
  position: absolute;
  top: 50%;
  transform: translateY(-50%);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.6rem;
  height: 2.6rem;
  border: none;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.16);
  color: #fff;
  font-size: 1.5rem;
  cursor: pointer;
}

.viewer__nav--prev {
  left: 0.6rem;
}

.viewer__nav--next {
  right: 0.6rem;
}
</style>
