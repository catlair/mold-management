<template>
  <div class="attachment-canvas">
    <div class="canvas-toolbar" :class="{ 'is-readonly': readonly }">
      <div class="toolbar-group" v-if="!readonly">
        <t-tooltip content="自由画笔"><t-button :theme="tool === 'pen' ? 'primary' : 'default'" shape="square" @click="tool = 'pen'"><template #icon><t-icon name="pen-brush" /></template></t-button></t-tooltip>
        <t-tooltip content="矩形框"><t-button :theme="tool === 'rectangle' ? 'primary' : 'default'" shape="square" @click="tool = 'rectangle'"><template #icon><t-icon name="rectangle" /></template></t-button></t-tooltip>
        <t-tooltip content="箭头"><t-button :theme="tool === 'arrow' ? 'primary' : 'default'" shape="square" @click="tool = 'arrow'"><template #icon><t-icon name="arrow-right-up" /></template></t-button></t-tooltip>
        <t-tooltip content="文字"><t-button :theme="tool === 'text' ? 'primary' : 'default'" shape="square" @click="tool = 'text'"><template #icon><t-icon name="edit" /></template></t-button></t-tooltip>
        <label class="color-control" title="标注颜色"><input v-model="color" type="color" /></label>
        <t-select v-model="strokeWidth" class="stroke-select" aria-label="线条粗细">
          <t-option :value="2" label="细线" /><t-option :value="4" label="中线" /><t-option :value="6" label="粗线" />
        </t-select>
        <t-button :disabled="!canUndo" @click="undo"><template #icon><t-icon name="refresh" /></template>撤销</t-button>
        <t-button :disabled="!pageAnnotations.length" @click="clearPage"><template #icon><t-icon name="delete" /></template>清除本页</t-button>
      </div>
      <div class="toolbar-group viewer-controls">
        <t-tooltip content="平移：按住拖动画布（预览模式直接拖；编辑模式点此切换，或按住鼠标中键拖）"><t-button :theme="panMode ? 'primary' : 'default'" shape="square" @click="panMode = !panMode"><template #icon><t-icon name="move" /></template></t-button></t-tooltip>
        <t-button shape="square" :disabled="zoom === 1" title="复位缩放与平移（双击画布区亦可）" @click="resetView"><template #icon><t-icon name="focus" /></template></t-button>
        <t-button shape="square" @click="zoom = Math.max(MIN_ZOOM, zoom - 0.15)"><template #icon><t-icon name="zoom-out" /></template></t-button>
        <span class="zoom-value">{{ Math.round(zoom * 100) }}%</span>
        <t-button shape="square" @click="zoom = Math.min(MAX_ZOOM, zoom + 0.15)"><template #icon><t-icon name="zoom-in" /></template></t-button>
        <template v-if="isPdf">
          <t-divider layout="vertical" />
          <t-button shape="square" :disabled="pageNumber <= 1" @click="pageNumber--"><template #icon><t-icon name="arrow-left" /></template></t-button>
          <span class="page-value">第 {{ pageNumber }} / {{ pageCount }} 页</span>
          <t-button shape="square" :disabled="pageNumber >= pageCount" @click="pageNumber++"><template #icon><t-icon name="arrow-right" /></template></t-button>
        </template>
        <t-switch v-model="showAnnotations" :label="['标注', '原图']" />
      </div>
    </div>

    <div
      ref="viewportRef"
      class="canvas-viewport"
      :class="{ 'is-drawing': !readonly, 'is-pan-mode': panMode || readonly }"
      @wheel.prevent="handleWheel"
      @pointerdown="handleViewportPointerDown"
      @pointermove="handleViewportPointerMove"
      @pointerup="handleViewportPointerUp"
      @pointercancel="handleViewportPointerUp"
      @dblclick="resetView"
    >
      <div v-if="loading" class="canvas-state"><t-icon class="is-loading" name="loading" /><span>正在加载附件</span></div>
      <div v-else-if="error" class="canvas-state is-error"><t-icon name="error-circle-filled" /><span>{{ error }}</span></div>
      <div v-show="!error" ref="stageRef" class="canvas-stage" :style="stageStyle" :aria-busy="loading">
        <canvas ref="contentCanvasRef" class="content-canvas" />
        <canvas
          ref="annotationCanvasRef"
          class="annotation-canvas"
          :class="{ 'is-readonly': readonly || !showAnnotations, 'is-pan': panMode }"
          @pointerdown="handlePointerDown"
          @pointermove="handlePointerMove"
          @pointerup="handlePointerUp"
          @pointerleave="handlePointerUp"
        />
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import { promptDialog } from '../utils/dialog'
import type { AttachmentAnnotation, AttachmentContent, AnnotationTool } from '../api'

// pdfjs 预热：模块与 worker 提前加载。首次打开 PDF 时才 dynamic import 的话，
// 大模块的解析会阻塞主线程，加载动画根本画不出来（表现为容器白屏无提示）。
let pdfjsPromise: Promise<any> | null = null
function ensurePdfjs(): Promise<any> {
  if (!pdfjsPromise) {
    pdfjsPromise = (async () => {
      const pdfjs = await import('pdfjs-dist')
      const worker = await import('pdfjs-dist/build/pdf.worker.min.mjs?url')
      pdfjs.GlobalWorkerOptions.workerSrc = worker.default
      return pdfjs
    })()
  }
  return pdfjsPromise
}
void ensurePdfjs().catch(() => {})



const props = withDefaults(defineProps<{
  content: AttachmentContent | null
  modelValue: AttachmentAnnotation[]
  readonly?: boolean
}>(), { readonly: false })

const emit = defineEmits<{
  'update:modelValue': [value: AttachmentAnnotation[]]
  change: [value: AttachmentAnnotation[]]
}>()

const contentCanvasRef = ref<HTMLCanvasElement | null>(null)
const annotationCanvasRef = ref<HTMLCanvasElement | null>(null)
const loading = ref(false)
const error = ref('')
const tool = ref<AnnotationTool>('pen')
const color = ref('#ef4444')
const strokeWidth = ref(4)
const zoom = ref(1)
const panMode = ref(false)
const viewportRef = ref<HTMLDivElement | null>(null)
const stageRef = ref<HTMLDivElement | null>(null)
const MIN_ZOOM = 0.2
const MAX_ZOOM = 5
const pageNumber = ref(1)
const pageCount = ref(1)
const showAnnotations = ref(true)
const baseWidth = ref(900)
const baseHeight = ref(600)
let pdfDocument: any = null
let currentRenderTask: any = null
let loadSeq = 0
let currentDraft: AttachmentAnnotation | null = null

/** 取消进行中的 pdfjs 页面渲染：切换附件/页码时立即释放主线程，避免新旧渲染并发卡死。 */
function cancelRender() {
  try {
    currentRenderTask?.cancel()
  } catch {
    /* 已完成/已取消 */
  }
  currentRenderTask = null
}

const isPdf = computed(() => props.content?.attachment.mimeType === 'application/pdf')
const pageAnnotations = computed(() => props.modelValue.filter(item => item.page === pageNumber.value))
const canUndo = computed(() => pageAnnotations.value.length > 0)
const stageStyle = computed(() => ({
  width: `${baseWidth.value * zoom.value}px`,
  height: `${baseHeight.value * zoom.value}px`,
}))

function resetView() {
  zoom.value = 1
  // 平移用滚动容器实现（不再用 transform），复位后把滚动位置也归零
  nextTick(() => {
    const el = viewportRef.value
    if (el) { el.scrollLeft = 0; el.scrollTop = 0 }
  })
}

function base64Bytes(value: string) {
  const binary = atob(value)
  return Uint8Array.from(binary, char => char.charCodeAt(0))
}

async function loadContent() {
  // 序号守卫：快速切换附件时，旧加载的所有后续步骤全部作废——
  // 否则旧渲染与新渲染并发写同一画布（主线程占死→程序无响应，最后写完的胜出→显示旧内容）
  const token = ++loadSeq
  cancelRender()
  error.value = ''
  pdfDocument = null
  pageNumber.value = 1
  pageCount.value = 1
  resetView()
  if (!props.content) return
  loading.value = true
  try {
    if (isPdf.value) {
      const pdfjs = await ensurePdfjs()
      if (token !== loadSeq) return
      // 桌面端：二进制 IPC 直传的原始字节（不经 base64 巨串）；Web 端回退 base64
      const bytes = props.content.rawBytes
        ? new Uint8Array(props.content.rawBytes)
        : base64Bytes(props.content.data)
      if (token !== loadSeq) return
      pdfDocument = await pdfjs.getDocument({ data: bytes }).promise
      if (token !== loadSeq) {
        pdfDocument?.destroy?.()
        pdfDocument = null
        return
      }
      pageCount.value = pdfDocument.numPages
      await renderPdfPage(token)
    } else {
      await renderImage(token)
    }
  } catch (cause) {
    if (token === loadSeq) error.value = cause instanceof Error ? cause.message : '附件加载失败'
  } finally {
    if (token === loadSeq) loading.value = false
  }
}

async function prepareCanvases(width: number, height: number) {
  baseWidth.value = Math.max(1, Math.round(width))
  baseHeight.value = Math.max(1, Math.round(height))
  await nextTick()
  for (const canvas of [contentCanvasRef.value, annotationCanvasRef.value]) {
    if (!canvas) continue
    canvas.width = baseWidth.value
    canvas.height = baseHeight.value
  }
}

async function renderImage(token = loadSeq) {
  if (!props.content) return
  const image = new Image()
  if (props.content.rawBytes) {
    // 桌面端：Blob URL 解码（浏览器异步解码，不经 base64 巨串）
    const blob = new Blob([props.content.rawBytes], {
      type: props.content.attachment.mimeType || 'application/octet-stream',
    })
    const url = URL.createObjectURL(blob)
    try {
      image.src = url
      await image.decode()
    } finally {
      URL.revokeObjectURL(url)
    }
  } else {
    image.src = `data:${props.content.attachment.mimeType};base64,${props.content.data}`
    await image.decode()
  }
  if (token !== loadSeq) return
  const maxWidth = 1100
  const scale = Math.min(1, maxWidth / image.naturalWidth)
  await prepareCanvases(image.naturalWidth * scale, image.naturalHeight * scale)
  if (token !== loadSeq) return
  contentCanvasRef.value?.getContext('2d')?.drawImage(image, 0, 0, baseWidth.value, baseHeight.value)
  drawAnnotations()
}

async function renderPdfPage(token = loadSeq) {
  if (!pdfDocument) return
  loading.value = true
  try {
    cancelRender()
    const page = await pdfDocument.getPage(pageNumber.value)
    if (token !== loadSeq) return
    const initial = page.getViewport({ scale: 1 })
    const scale = Math.min(1.6, 1000 / initial.width)
    const viewport = page.getViewport({ scale })
    await prepareCanvases(viewport.width, viewport.height)
    if (token !== loadSeq) return
    const canvas = contentCanvasRef.value
    const context = canvas?.getContext('2d')
    if (canvas && context) {
      const task = page.render({ canvasContext: context, viewport })
      currentRenderTask = task
      try {
        await task.promise
      } catch (renderError) {
        // 切换附件/页码触发的主动取消不是错误，静默吞掉
        const cancelled =
          (renderError as { name?: string })?.name === 'RenderingCancelledException' ||
          String((renderError as { message?: string })?.message ?? '').includes('cancel')
        if (!cancelled) throw renderError
        return
      } finally {
        if (currentRenderTask === task) currentRenderTask = null
      }
    }
    if (token !== loadSeq) return
    drawAnnotations()
  } finally {
    if (token === loadSeq) loading.value = false
  }
}

// ---------- 视图缩放 / 平移 ----------

let panSession: { pointerId: number; startX: number; startY: number; baseLeft: number; baseTop: number } | null = null
let wheelToken = 0

// 平移改成「滚动容器 scrollLeft/scrollTop」：天然有边界，不会把内容拖丢（无死角）。
// 预览模式（readonly）下直接按住左键拖即可；编辑模式用手型按钮或鼠标中键。
function handleViewportPointerDown(event: PointerEvent) {
  const wantsPan = event.button === 1 || (event.button === 0 && (panMode.value || props.readonly))
  if (!wantsPan) return
  const el = viewportRef.value
  if (!el) return
  el.setPointerCapture(event.pointerId)
  panSession = { pointerId: event.pointerId, startX: event.clientX, startY: event.clientY, baseLeft: el.scrollLeft, baseTop: el.scrollTop }
  event.preventDefault()
}

function handleViewportPointerMove(event: PointerEvent) {
  if (!panSession || event.pointerId !== panSession.pointerId) return
  const el = viewportRef.value
  if (!el) return
  el.scrollLeft = panSession.baseLeft - (event.clientX - panSession.startX)
  el.scrollTop = panSession.baseTop - (event.clientY - panSession.startY)
}

function handleViewportPointerUp(event: PointerEvent) {
  if (!panSession || event.pointerId !== panSession.pointerId) return
  viewportRef.value?.releasePointerCapture(event.pointerId)
  panSession = null
}

/** 滚轮缩放（以光标为锚点）：量测旧状态 → 应用新 zoom → 布局后用滚动位置把光标下的内容点拉回来。 */
async function handleWheel(event: WheelEvent) {
  const el = viewportRef.value
  const stage = stageRef.value
  if (!el || !stage || !props.content) return
  const factor = event.deltaY < 0 ? 1.15 : 1 / 1.15
  const next = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom.value * factor))
  if (next === zoom.value) return
  const prevZoom = zoom.value
  const rect = stage.getBoundingClientRect()
  const contentX = (event.clientX - rect.left) / prevZoom
  const contentY = (event.clientY - rect.top) / prevZoom
  zoom.value = next
  const token = ++wheelToken
  await nextTick()
  // 连续滚动时只应用最后一次的计算（旧事件结果作废）
  if (token !== wheelToken || !stage.isConnected) return
  const rect2 = stage.getBoundingClientRect()
  el.scrollLeft += rect2.left + contentX * next - event.clientX
  el.scrollTop += rect2.top + contentY * next - event.clientY
}

function normalizedPoint(event: PointerEvent) {
  const rect = annotationCanvasRef.value!.getBoundingClientRect()
  return {
    x: Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width)),
    y: Math.min(1, Math.max(0, (event.clientY - rect.top) / rect.height)),
  }
}

async function handlePointerDown(event: PointerEvent) {
  if (props.readonly || !showAnnotations.value || !annotationCanvasRef.value) return
  // 仅左键绘制；中键留给平移，右键留给浏览器菜单
  if (event.button !== 0) return
  annotationCanvasRef.value.setPointerCapture(event.pointerId)
  const point = normalizedPoint(event)
  if (tool.value === 'text') {
    try {
      const text = await promptDialog({ body: '输入标注文字', header: '添加文字标注', placeholder: '例如：此处尺寸需复核', confirmText: '添加' })
      const annotation: AttachmentAnnotation = {
        id: crypto.randomUUID(), page: pageNumber.value, tool: 'text', color: color.value,
        strokeWidth: strokeWidth.value, x: point.x, y: point.y, text,
      }
      commitAnnotation(annotation)
    } catch { /* 用户取消 */ }
    return
  }
  currentDraft = {
    id: crypto.randomUUID(), page: pageNumber.value, tool: tool.value, color: color.value,
    strokeWidth: strokeWidth.value, x: point.x, y: point.y, endX: point.x, endY: point.y,
    points: tool.value === 'pen' ? [point] : undefined,
  }
}

function handlePointerMove(event: PointerEvent) {
  if (!currentDraft) return
  const point = normalizedPoint(event)
  currentDraft.endX = point.x
  currentDraft.endY = point.y
  if (currentDraft.tool === 'pen') currentDraft.points?.push(point)
  drawAnnotations(currentDraft)
}

function handlePointerUp(event: PointerEvent) {
  if (!currentDraft) return
  if (annotationCanvasRef.value?.hasPointerCapture(event.pointerId)) annotationCanvasRef.value.releasePointerCapture(event.pointerId)
  commitAnnotation(currentDraft)
  currentDraft = null
}

function commitAnnotation(annotation: AttachmentAnnotation) {
  const next = [...props.modelValue, annotation]
  emit('update:modelValue', next)
  emit('change', next)
  nextTick(() => drawAnnotations())
}

function undo() {
  const index = props.modelValue.map(item => item.page).lastIndexOf(pageNumber.value)
  if (index < 0) return
  const next = [...props.modelValue]
  next.splice(index, 1)
  emit('update:modelValue', next)
  emit('change', next)
}

function clearPage() {
  const next = props.modelValue.filter(item => item.page !== pageNumber.value)
  emit('update:modelValue', next)
  emit('change', next)
}

function drawArrow(context: CanvasRenderingContext2D, startX: number, startY: number, endX: number, endY: number) {
  const angle = Math.atan2(endY - startY, endX - startX)
  const size = 12
  context.beginPath(); context.moveTo(startX, startY); context.lineTo(endX, endY); context.stroke()
  context.beginPath(); context.moveTo(endX, endY)
  context.lineTo(endX - size * Math.cos(angle - Math.PI / 6), endY - size * Math.sin(angle - Math.PI / 6))
  context.moveTo(endX, endY)
  context.lineTo(endX - size * Math.cos(angle + Math.PI / 6), endY - size * Math.sin(angle + Math.PI / 6))
  context.stroke()
}

function drawOne(context: CanvasRenderingContext2D, item: AttachmentAnnotation) {
  const width = baseWidth.value, height = baseHeight.value
  const x = item.x * width, y = item.y * height
  const endX = (item.endX ?? item.x) * width, endY = (item.endY ?? item.y) * height
  context.strokeStyle = item.color; context.fillStyle = item.color; context.lineWidth = item.strokeWidth
  context.lineCap = 'round'; context.lineJoin = 'round'
  if (item.tool === 'pen' && item.points?.length) {
    context.beginPath()
    item.points.forEach((point, index) => index ? context.lineTo(point.x * width, point.y * height) : context.moveTo(point.x * width, point.y * height))
    context.stroke()
  } else if (item.tool === 'rectangle') {
    context.strokeRect(x, y, endX - x, endY - y)
  } else if (item.tool === 'arrow') {
    drawArrow(context, x, y, endX, endY)
  } else if (item.tool === 'text' && item.text) {
    context.font = `600 ${Math.max(16, item.strokeWidth * 5)}px "Microsoft YaHei", sans-serif`
    context.fillText(item.text, x, y)
  }
}

function drawAnnotations(draft?: AttachmentAnnotation) {
  const canvas = annotationCanvasRef.value
  const context = canvas?.getContext('2d')
  if (!canvas || !context) return
  context.clearRect(0, 0, canvas.width, canvas.height)
  if (!showAnnotations.value) return
  pageAnnotations.value.forEach(item => drawOne(context, item))
  if (draft) drawOne(context, draft)
}

watch(() => props.content?.attachment.id, loadContent, { immediate: true })
watch(pageNumber, () => { if (isPdf.value) renderPdfPage(loadSeq) })
watch(() => props.modelValue, () => drawAnnotations(), { deep: true })
watch(showAnnotations, () => drawAnnotations())
watch(zoom, () => nextTick(() => drawAnnotations()))
async function exportRenderedPng() {
  const contentCanvas = contentCanvasRef.value
  const annotationCanvas = annotationCanvasRef.value
  if (!contentCanvas || !annotationCanvas || loading.value || error.value) {
    throw new Error('附件尚未完成渲染')
  }
  const output = document.createElement('canvas')
  output.width = contentCanvas.width
  output.height = contentCanvas.height
  const context = output.getContext('2d')
  if (!context) throw new Error('无法创建导出画布')
  context.fillStyle = '#ffffff'
  context.fillRect(0, 0, output.width, output.height)
  context.drawImage(contentCanvas, 0, 0)
  if (showAnnotations.value) context.drawImage(annotationCanvas, 0, 0)
  const blob = await new Promise<Blob | null>(resolve => output.toBlob(resolve, 'image/png'))
  if (!blob) throw new Error('生成标注副本失败')
  return {
    bytes: new Uint8Array(await blob.arrayBuffer()),
    pageNumber: pageNumber.value,
    isPdf: isPdf.value,
  }
}

defineExpose({ exportRenderedPng })
onBeforeUnmount(() => {
  loadSeq++
  cancelRender()
  pdfDocument?.destroy?.()
})
</script>

<style scoped>
.attachment-canvas { height: 100%; min-height: 0; display: flex; flex-direction: column; background: var(--bg); }
.canvas-toolbar { min-height: 54px; padding: 8px 12px; display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; border-bottom: 1px solid var(--border); background: var(--card-bg); }
.toolbar-group { display: flex; align-items: center; gap: 6px; }
.viewer-controls { margin-left: auto; }
.color-control { width: 32px; height: 32px; padding: 3px; display: grid; place-items: center; border: 1px solid var(--border); border-radius: 7px; background: var(--card-bg); }
.color-control input { width: 23px; height: 23px; padding: 0; border: 0; background: transparent; cursor: pointer; }
.stroke-select { width: 82px; }
.zoom-value, .page-value { min-width: 54px; color: var(--text-secondary); font-size: 12px; text-align: center; }
.page-value { min-width: 92px; }
/* 用 margin:auto 居中：内容比容器大时 auto 边距归零，左上角也能滚到（justify-content:center 会吃掉左侧/顶部滚动区） */
.canvas-viewport { position: relative; flex: 1; min-height: 0; padding: 24px; overflow: auto; display: flex; align-items: flex-start; background: color-mix(in srgb, var(--bg) 82%, #64748b); }
.canvas-stage { position: relative; flex: 0 0 auto; margin: auto; background: white; box-shadow: 0 18px 48px rgba(15, 23, 42, 0.22); transform-origin: top center; }
.canvas-stage[aria-busy="true"] { visibility: hidden; }
.content-canvas, .annotation-canvas { position: absolute; inset: 0; width: 100%; height: 100%; }
.annotation-canvas { touch-action: none; cursor: crosshair; }
.annotation-canvas.is-readonly { pointer-events: none; cursor: default; }
.annotation-canvas.is-pan { pointer-events: none; }
.canvas-viewport.is-pan-mode { cursor: grab; }
.canvas-viewport.is-pan-mode:active { cursor: grabbing; }
.canvas-state { position: absolute; inset: 0; z-index: 2; min-height: 320px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 10px; color: var(--text-muted); }
.canvas-state .t-icon { font-size: 28px; }
.canvas-state .is-loading { animation: canvas-spin 0.8s linear infinite; }
@keyframes canvas-spin { to { transform: rotate(360deg); } }
.canvas-state.is-error { color: var(--td-danger-color); }
@media (max-width: 900px) { .canvas-toolbar { align-items: flex-start; } .viewer-controls { margin-left: 0; } .canvas-viewport { padding: 12px; } }
</style>
