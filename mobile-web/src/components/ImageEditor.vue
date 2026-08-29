<script setup lang="ts">
// 移动端图片编辑器：裁剪 / 旋转 / 画笔标记，保存导出为新图片（原图不动，走"新版本"机制）。
// 结构性操作（旋转/裁剪应用）会清除已画标记（标记坐标依附于当前工作图）。
import { computed, onMounted, ref } from 'vue'
import { CloseIcon, RollbackIcon, DiscountIcon, RotateIcon, Edit1Icon } from 'tdesign-icons-vue-next'

const props = defineProps<{
  /** 当前图片 object URL */
  src: string
  /** 附件显示名（保存时默认沿用） */
  displayName: string
}>()

const emit = defineEmits<{
  (e: 'cancel'): void
  (e: 'save', payload: { blob: Blob; displayName: string }): void
}>()

const canvasRef = ref<HTMLCanvasElement | null>(null)
const mode = ref<'view' | 'crop' | 'draw'>('view')
const strokeColor = ref('#e64c3c')
const strokeColors = ['#e64c3c', '#f5a623', '#2f9e57', '#3d6fe0', '#ffffff']
const saving = ref(false)

// 工作图（原图经旋转/裁剪后的当前画布数据）
let working: HTMLCanvasElement | null = null
// 标记笔画：坐标为工作图归一化坐标（0..1）
const strokes = ref<{ color: string; points: { x: number; y: number }[] }[]>([])
let drawing: { color: string; points: { x: number; y: number }[] } | null = null
// 裁剪框：画布显示坐标
const cropRect = ref<{ x: number; y: number; w: number; h: number } | null>(null)
let dragStart: { x: number; y: number } | null = null

const canUndo = computed(() => strokes.value.length > 0 || !!cropRect.value)

onMounted(() => {
  const img = new Image()
  img.onload = () => {
    working = document.createElement('canvas')
    working.width = img.naturalWidth
    working.height = img.naturalHeight
    working.getContext('2d')!.drawImage(img, 0, 0)
    render()
  }
  img.src = props.src
})

function render() {
  const canvas = canvasRef.value
  if (!canvas || !working) return
  // 适配视口：占满宽度（竖图）/高度（横图），留出上下工具栏空间
  const maxW = Math.min(window.innerWidth, 640)
  const maxH = window.innerHeight - 170
  const ratio = Math.min(maxW / working.width, maxH / working.height, 1)
  canvas.width = Math.round(working.width * ratio)
  canvas.height = Math.round(working.height * ratio)
  const ctx = canvas.getContext('2d')!
  ctx.clearRect(0, 0, canvas.width, canvas.height)
  ctx.drawImage(working, 0, 0, canvas.width, canvas.height)
  // 叠加标记
  ctx.lineCap = 'round'
  ctx.lineJoin = 'round'
  for (const s of strokes.value) drawStroke(ctx, s, canvas.width, canvas.height)
  if (drawing) drawStroke(ctx, drawing, canvas.width, canvas.height)
  // 裁剪框
  if (mode.value === 'crop' && cropRect.value) {
    const { x, y, w, h } = cropRect.value
    ctx.save()
    ctx.strokeStyle = '#3d6fe0'
    ctx.lineWidth = 2
    ctx.setLineDash([6, 4])
    ctx.strokeRect(x, y, w, h)
    ctx.fillStyle = 'rgba(0,0,0,0.45)'
    ctx.fillRect(0, 0, canvas.width, y)
    ctx.fillRect(0, y + h, canvas.width, canvas.height - y - h)
    ctx.fillRect(0, y, x, h)
    ctx.fillRect(x + w, y, canvas.width - x - w, h)
    ctx.restore()
  }
}

function drawStroke(ctx: CanvasRenderingContext2D, s: { color: string; points: { x: number; y: number }[] }, w: number, h: number) {
  if (s.points.length === 0) return
  ctx.strokeStyle = s.color
  ctx.lineWidth = Math.max(2, w * 0.008)
  ctx.beginPath()
  ctx.moveTo(s.points[0].x * w, s.points[0].y * h)
  for (const p of s.points.slice(1)) ctx.lineTo(p.x * w, p.y * h)
  ctx.stroke()
}

// ---- 结构性操作 ----
function rotate() {
  if (!working) return
  const out = document.createElement('canvas')
  out.width = working.height
  out.height = working.width
  const ctx = out.getContext('2d')!
  ctx.translate(out.width / 2, out.height / 2)
  ctx.rotate(Math.PI / 2)
  ctx.drawImage(working, -working.width / 2, -working.height / 2)
  working = out
  strokes.value = []
  cropRect.value = null
  render()
}

function applyCrop() {
  if (!working || !cropRect.value || cropRect.value.w < 8 || cropRect.value.h < 8) return
  const canvas = canvasRef.value!
  const ratio = working.width / canvas.width
  const { x, y, w, h } = cropRect.value
  const out = document.createElement('canvas')
  out.width = Math.round(w * ratio)
  out.height = Math.round(h * ratio)
  out.getContext('2d')!.drawImage(working, x * ratio, y * ratio, w * ratio, h * ratio, 0, 0, out.width, out.height)
  working = out
  strokes.value = []
  cropRect.value = null
  mode.value = 'view'
  render()
}

function undo() {
  if (strokes.value.length) {
    strokes.value.pop()
    render()
    return
  }
  cropRect.value = null
  render()
}

function toggleMode(m: 'crop' | 'draw') {
  mode.value = mode.value === m ? 'view' : m
  cropRect.value = null
  render()
}

// ---- 指针 ----
function canvasPos(e: PointerEvent) {
  const rect = canvasRef.value!.getBoundingClientRect()
  return { x: e.clientX - rect.left, y: e.clientY - rect.top }
}

function onPointerDown(e: PointerEvent) {
  const p = canvasPos(e)
  if (mode.value === 'draw') {
    drawing = { color: strokeColor.value, points: [{ x: p.x / canvasRef.value!.width, y: p.y / canvasRef.value!.height }] }
    render()
  } else if (mode.value === 'crop') {
    dragStart = p
    cropRect.value = { x: p.x, y: p.y, w: 0, h: 0 }
  }
}

function onPointerMove(e: PointerEvent) {
  if (mode.value === 'draw' && drawing) {
    const p = canvasPos(e)
    drawing.points.push({ x: p.x / canvasRef.value!.width, y: p.y / canvasRef.value!.height })
    render()
  } else if (mode.value === 'crop' && dragStart) {
    const p = canvasPos(e)
    cropRect.value = {
      x: Math.min(dragStart.x, p.x),
      y: Math.min(dragStart.y, p.y),
      w: Math.abs(p.x - dragStart.x),
      h: Math.abs(p.y - dragStart.y),
    }
    render()
  }
}

function onPointerUp() {
  if (drawing) {
    if (drawing.points.length > 1) strokes.value.push(drawing)
    drawing = null
    render()
  }
  dragStart = null
}

async function onSave() {
  if (saving.value || !working) return
  saving.value = true
  try {
    // 全分辨率导出：工作图 + 标记按归一化坐标还原
    const out = document.createElement('canvas')
    out.width = working.width
    out.height = working.height
    const ctx = out.getContext('2d')!
    ctx.drawImage(working, 0, 0)
    ctx.lineCap = 'round'
    ctx.lineJoin = 'round'
    for (const s of strokes.value) drawStroke(ctx, s, out.width, out.height)
    const blob = await new Promise<Blob | null>((resolve) => out.toBlob(resolve, 'image/jpeg', 0.92))
    if (!blob) throw new Error('导出失败')
    emit('save', { blob, displayName: `${props.displayName}（编辑）` })
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <div class="editor">
    <div class="editor__bar">
      <button class="editor__btn" @click="$emit('cancel')"><CloseIcon /></button>
      <span class="editor__title">编辑图片</span>
      <button class="editor__btn" :disabled="!canUndo" @click="undo"><RollbackIcon /></button>
      <button class="editor__btn editor__btn--primary" :disabled="saving" @click="onSave">
        {{ saving ? '保存中…' : '保存为新图' }}
      </button>
    </div>

    <div class="editor__stage">
      <canvas
        ref="canvasRef"
        class="editor__canvas"
        :class="{ 'is-cross': mode === 'crop', 'is-none': mode === 'draw' }"
        @pointerdown.prevent="onPointerDown"
        @pointermove.prevent="onPointerMove"
        @pointerup="onPointerUp"
        @pointerleave="onPointerUp"
      />
    </div>

    <div class="editor__tools">
      <button class="editor__tool" :class="{ 'is-active': mode === 'crop' }" @click="toggleMode('crop')">
        <DiscountIcon />
        <span>框选裁剪</span>
      </button>
      <button v-if="mode === 'crop'" class="editor__tool editor__tool--apply" :disabled="!cropRect" @click="applyCrop">
        应用裁剪
      </button>
      <button class="editor__tool" @click="rotate">
        <RotateIcon />
        <span>旋转</span>
      </button>
      <button class="editor__tool" :class="{ 'is-active': mode === 'draw' }" @click="toggleMode('draw')">
        <Edit1Icon />
        <span>画笔</span>
      </button>
    </div>
    <div v-if="mode === 'draw'" class="editor__colors">
      <button
        v-for="c in strokeColors"
        :key="c"
        class="editor__color"
        :style="{ background: c }"
        :class="{ 'is-active': strokeColor === c }"
        @click="strokeColor = c"
      />
    </div>
  </div>
</template>

<style scoped>
.editor {
  position: fixed;
  inset: 0;
  z-index: 4200;
  background: #16181d;
  display: flex;
  flex-direction: column;
}

.editor__bar {
  display: flex;
  align-items: center;
  gap: 0.6rem;
  padding: calc(0.6rem + var(--safe-top, 0px)) 0.9rem 0.6rem;
  color: #fff;
}

.editor__title {
  flex: 1;
  font-size: 0.95rem;
  font-weight: 600;
}

.editor__btn {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  padding: 0.45rem 0.8rem;
  border: none;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.14);
  color: #fff;
  font-size: 0.85rem;
  cursor: pointer;
}

.editor__btn:disabled {
  opacity: 0.5;
}

.editor__btn--primary {
  background: var(--brand);
  font-weight: 600;
}

.editor__stage {
  flex: 1;
  display: flex;
  align-items: center;
  justify-content: center;
  overflow: hidden;
}

.editor__canvas {
  max-width: 100%;
  max-height: 100%;
  touch-action: none;
}

.editor__canvas.is-cross {
  cursor: crosshair;
}

.editor__canvas.is-none {
  cursor: crosshair;
}

.editor__tools {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0.6rem;
  padding: 0.6rem 0.9rem calc(0.7rem + var(--safe-bottom));
}

.editor__tool {
  display: inline-flex;
  align-items: center;
  gap: 0.35rem;
  padding: 0.55rem 0.9rem;
  border: 1px solid rgba(255, 255, 255, 0.2);
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.08);
  color: #fff;
  font-size: 0.85rem;
  cursor: pointer;
}

.editor__tool.is-active {
  border-color: var(--brand);
  color: var(--brand);
}

.editor__tool--apply {
  border-color: var(--success);
  color: var(--success);
}

.editor__tool:disabled {
  opacity: 0.5;
}

.editor__colors {
  display: flex;
  justify-content: center;
  gap: 0.7rem;
  padding-bottom: calc(0.7rem + var(--safe-bottom));
}

.editor__color {
  width: 1.6rem;
  height: 1.6rem;
  border-radius: 50%;
  border: 2px solid transparent;
  cursor: pointer;
}

.editor__color.is-active {
  border-color: #fff;
}
</style>
