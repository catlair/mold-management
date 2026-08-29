<script setup lang="ts">
// PDF 预览：pdf.js 逐页渲染到 canvas。
// 移动端 Chrome/WebView 无内置 PDF 查看器，blob: iframe 只会触发下载，必须自绘。
import { nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { useRoute } from 'vue-router'
import { DownloadIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import '../utils/polyfills'
import * as pdfjsLib from 'pdfjs-dist'
import type { PDFDocumentProxy } from 'pdfjs-dist'
// 用 ?url + workerSrc（pdf.js 自带 test 握手，worker 失败自动回退主线程假 worker）；
// 不要用 ?worker/workerPort——端口方式无握手校验，worker 挂了会永久卡住渲染
import workerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url'
import { webListAttachments, webDownloadAttachment } from '../api/attachments'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'

pdfjsLib.GlobalWorkerOptions.workerSrc = workerUrl

const route = useRoute()
const screwSpecId = String(route.query.screwSpecId ?? '')
const attachmentId = String(route.query.attachmentId ?? '')
const displayName = ref('PDF')
const error = ref('')
const loading = ref(true)
const pageCount = ref(0)
const rendered = reactive<Record<number, boolean>>({})
const rendering = new Set<number>()
const pagesEl = ref<HTMLElement | null>(null)
let pdfDoc: PDFDocumentProxy | null = null
let scrollRaf = 0

async function renderPage(n: number) {
  if (!pdfDoc || rendering.has(n)) return
  rendering.add(n)
  try {
    const page = await pdfDoc.getPage(n)
    const wrap = pagesEl.value?.querySelector<HTMLElement>(`[data-page="${n}"]`)
    if (!wrap) {
      rendering.delete(n)
      return
    }
    // 按容器宽度定标；渲染倍率取 dpr（下限 2 保放大后清晰，上限 3 控内存）
    const base = page.getViewport({ scale: 1 })
    const dpr = Math.min(Math.max(window.devicePixelRatio || 1, 2), 3)
    let scale = ((wrap.clientWidth - 24) / base.width) * dpr
    // 超大页加保护：canvas 单边超 4096 在 iOS 上会渲染失败/白屏
    if (Math.max(base.width, base.height) * scale > 4096) {
      scale = 4096 / Math.max(base.width, base.height)
    }
    const viewport = page.getViewport({ scale })
    const canvas = document.createElement('canvas')
    canvas.width = Math.floor(viewport.width)
    canvas.height = Math.floor(viewport.height)
    canvas.className = 'pdf__canvas'
    // 动态创建的 canvas 不带 scoped 属性标记，宽度必须写内联样式（否则按物理像素显示，高分屏上被放大数倍）
    canvas.style.width = '100%'
    canvas.style.height = 'auto'
    canvas.style.display = 'block'
    await page.render({ canvasContext: canvas.getContext('2d')!, viewport }).promise
    wrap.appendChild(canvas)
    // 画完才撤占位，渲染中途失败/挂起时该页保持转圈而不是空白
    rendered[n] = true
  } catch (e) {
    console.warn('[pdf] 页面渲染失败', e)
    rendering.delete(n)
  }
}

// 用 rect 检查做按页懒渲染，不用 IntersectionObserver——
// IO 回调依赖渲染帧，后台/不可见页面永远不派发，首屏会卡在加载占位
function renderVisiblePages() {
  const root = pagesEl.value
  if (!root || !pdfDoc) return
  const rootRect = root.getBoundingClientRect()
  root.querySelectorAll<HTMLElement>('.pdf__page').forEach((el) => {
    const r = el.getBoundingClientRect()
    // 上下各预渲染 600px，滚动临近时已就绪
    if (r.top < rootRect.bottom + 600 && r.bottom > rootRect.top - 600) {
      const n = Number(el.dataset.page)
      if (n) renderPage(n)
    }
  })
}

function onPagesScroll() {
  if (scrollRaf) return
  scrollRaf = requestAnimationFrame(() => {
    scrollRaf = 0
    renderVisiblePages()
  })
}

onMounted(async () => {
  try {
    const metas = await webListAttachments(screwSpecId)
    const meta = metas.find((m) => m.id === attachmentId)
    if (!meta) throw new Error('附件不存在')
    displayName.value = meta.displayName || '附件.pdf'
    const blob = await webDownloadAttachment(meta)
    const data = await blob.arrayBuffer()
    // cMap / 标准字体供 CJK PDF 正常显示文字（构建时从 pdfjs-dist 拷贝到 /pdfjs/）
    pdfDoc = await pdfjsLib.getDocument({
      data,
      cMapUrl: '/pdfjs/cmaps/',
      cMapPacked: true,
      standardFontDataUrl: '/pdfjs/standard_fonts/',
    }).promise
    pageCount.value = pdfDoc.numPages
    // 先关 loading 让 v-for 占位渲染出来（容器在 v-else 分支里），再触发首屏渲染
    loading.value = false
    await nextTick()
    renderVisiblePages()
    // 兜底：某些环境下首帧定时器/布局异常导致首刷未触发，稍后重试一次
    setTimeout(() => {
      if (pdfDoc) renderVisiblePages()
    }, 2500)
  } catch (e) {
    error.value = e instanceof Error ? e.message : '加载失败'
  } finally {
    loading.value = false
  }
})

onBeforeUnmount(() => {
  if (scrollRaf) cancelAnimationFrame(scrollRaf)
  scrollRaf = 0
  pdfDoc?.destroy()
  pdfDoc = null
})

function onDownload() {
  if (!pdfDoc) return
  pdfDoc.getData().then((data) => {
    const url = URL.createObjectURL(new Blob([data.slice().buffer as ArrayBuffer], { type: 'application/pdf' }))
    const a = document.createElement('a')
    a.href = url
    a.download = displayName.value
    a.click()
    setTimeout(() => URL.revokeObjectURL(url), 30000)
  })
}
</script>

<template>
  <div class="pdf">
    <AppNavBar :title="displayName" show-back>
      <template #right>
        <button class="pdf__download" :disabled="loading || !!error" @click="onDownload"><DownloadIcon /> 下载</button>
      </template>
    </AppNavBar>
    <AppEmpty v-if="error" :text="error" />
    <div v-else-if="loading" class="pdf__loading">
      <LoadingIcon class="spin pdf__loading-icon" />
      <span>正在加载 PDF…</span>
    </div>
    <div v-else ref="pagesEl" class="pdf__pages" @scroll.passive="onPagesScroll">
      <div v-for="n in pageCount" :key="n" class="pdf__page" :data-page="n">
        <div v-if="!rendered[n]" class="pdf__page-loading">
          <LoadingIcon class="spin pdf__loading-icon" />
          <span>第 {{ n }} 页</span>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.pdf {
  display: flex;
  flex-direction: column;
  height: 100vh;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.pdf__download {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  padding: 0.4rem 0.85rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.9rem;
  font-weight: 600;
  white-space: nowrap;
  cursor: pointer;
}

.pdf__download:disabled {
  opacity: 0.5;
}

.pdf__pages {
  flex: 1;
  overflow-y: auto;
  padding: 0.75rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.pdf__page {
  background: #fff;
  border-radius: 8px;
  box-shadow: 0 1px 4px rgb(0 0 0 / 8%);
  overflow: hidden;
}

.pdf__canvas {
  display: block;
  width: 100%;
  height: auto;
}

.pdf__page-loading {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 0.5rem;
  min-height: 60vh;
  color: var(--text-muted);
  font-size: 0.85rem;
}

.pdf__loading {
  flex: 1;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 0.7rem;
  color: var(--text-muted);
  font-size: 0.95rem;
}

.pdf__loading-icon {
  font-size: 1.8rem;
  color: var(--brand);
}
</style>
