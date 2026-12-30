<template>
  <Teleport to="body">
    <Transition name="workspace-fade" @after-leave="resetWorkspace">
      <div
        v-if="visible"
        class="attachment-workspace-overlay"
        :style="{ left: isFullscreen ? '0px' : `${sidebarWidth}px` }"
        role="dialog"
        aria-modal="true"
        :aria-label="mode === 'edit' ? '附件编辑与标注' : '附件预览'"
      >
        <header class="workspace-header">
          <div class="workspace-title-mark"><t-icon name="file-attachment" /></div>
          <div class="workspace-heading">
            <strong>{{ mode === 'edit' ? '附件编辑与标注' : '附件预览' }}</strong>
            <span>{{ screwName || '螺丝规格' }} · {{ attachments.length }} 个附件</span>
          </div>
          <t-tag v-if="currentAttachment" :theme="isPdf ? 'danger' : 'success'" variant="light" shape="round">
            {{ isPdf ? 'PDF 文档' : '图片' }}
          </t-tag>
          <button type="button" class="workspace-close" aria-label="关闭" @click="requestClose">
            <t-icon name="close" />
          </button>
        </header>

        <div class="workspace-layout" :class="{ 'is-preview': mode === 'preview' }">
          <aside class="attachment-sidebar">
            <div class="sidebar-header">
              <div><strong>附件</strong><span>{{ attachments.length }} 个文件</span></div>
              <t-button v-if="mode === 'edit'" theme="primary" size="small" :loading="importing" @click="selectFiles">
                <template #icon><t-icon name="add" /></template>添加
              </t-button>
              <input
                ref="browserFileInputRef"
                class="browser-file-input"
                type="file"
                multiple
                accept=".png,.jpg,.jpeg,.webp,.gif,.pdf,image/png,image/jpeg,image/webp,image/gif,application/pdf"
                @change="handleBrowserFiles"
              />
            </div>

            <div v-if="loadingList" class="attachment-loading"><t-skeleton :rows="5" animation="gradient" /></div>
            <t-empty v-else-if="!attachments.length" :description="mode === 'edit' ? '暂无附件，点击右上角添加' : '这条规格暂无附件'" :image-size="72" />
            <div v-else class="attachment-list">
              <button
                v-for="item in attachments"
                :key="item.id"
                type="button"
                class="attachment-item"
                :class="{ 'is-active': item.id === currentAttachment?.id }"
                @click="selectAttachment(item)"
              >
                <span class="attachment-type" :class="item.mimeType === 'application/pdf' ? 'is-pdf' : 'is-image'">
                  <t-icon :name="item.mimeType === 'application/pdf' ? 'file-pdf' : 'image'" />
                </span>
                <span class="attachment-meta">
                  <strong>{{ item.displayName }}</strong>
                  <span>{{ formatBytes(item.size) }} · {{ item.annotations.length }} 个标注</span>
                </span>
                <t-icon name="chevron-right" />
              </button>
            </div>

            <div v-if="mode === 'edit' && currentAttachment" class="attachment-properties">
              <span class="section-label">附件信息</span>
              <t-input v-model="displayNameInput" placeholder="附件名称" @blur="saveDisplayName" @enter="saveDisplayName">
                <template #suffix><span class="display-name-ext">{{ displayNameExt }}</span></template>
              </t-input>
              <div class="property-row"><span>原文件名</span><strong :title="currentAttachment.fileName">{{ currentAttachment.fileName }}</strong></div>
              <div class="property-row"><span>添加时间</span><strong>{{ currentAttachment.createdAt }}</strong></div>
              <t-button theme="danger" variant="outline" :disabled="saving" @click="removeCurrent"><template #icon><t-icon name="delete" /></template>删除附件</t-button>
            </div>
          </aside>

          <main class="attachment-main">
            <div v-if="!currentAttachment" class="workspace-empty">
              <div class="empty-mark"><t-icon name="file" /></div>
              <strong>选择附件开始{{ mode === 'edit' ? '标注' : '查看' }}</strong>
              <span>支持 PNG、JPG、WEBP、GIF 和 PDF</span>
            </div>
            <div v-else-if="loadingContent" class="workspace-loading" role="status" aria-live="polite">
              <t-loading size="large" />
              <strong>正在加载附件，请稍候…</strong>
              <span>大文件首次打开需要从云端下载，视网络情况可能较慢；期间可以继续等待，无需重启程序</span>
            </div>
            <AttachmentCanvas
              v-else
              ref="attachmentCanvasRef"
              v-model="annotations"
              :content="currentContent"
              :readonly="mode === 'preview'"
              @change="markDirty"
            />
          </main>
        </div>

        <footer class="workspace-footer">
          <span v-if="mode === 'edit'" class="save-state" :class="{ 'is-dirty': annotationsDirty }">
            <t-icon :name="!annotationsDirty ? 'check-circle' : 'edit'" />
            {{ annotationsDirty ? '标注有未保存修改' : '所有修改已保存' }}
          </span>
          <span v-else class="preview-tip">预览模式不会修改原附件</span>
          <div class="footer-actions">
            <t-button v-if="mode === 'edit' && currentAttachment" :loading="exporting" @click="exportAnnotatedCopy">
              <template #icon><t-icon name="download" /></template>导出标注副本
            </t-button>
            <t-button v-else-if="currentAttachment" :loading="exporting" @click="exportAnnotatedCopy">
              <template #icon><t-icon name="download" /></template>导出标注
            </t-button>
            <t-button v-if="currentAttachment" :loading="printingAttachment" @click="printAttachment">
              <template #icon><t-icon name="print" /></template>打印
            </t-button>
            <t-button @click="requestClose">关闭</t-button>
            <t-button v-if="mode === 'edit'" theme="primary" :loading="saving" :disabled="!annotationsDirty" @click="saveAnnotations">
              保存标注
            </t-button>
          </div>
        </footer>
      </div>
    </Transition>
  </Teleport>
</template>

<script setup lang="ts">
import { computed, inject, nextTick, onMounted, onUnmounted, ref, watch, type Ref } from 'vue'
import { invoke } from '@tauri-apps/api/core'
import { open, save } from '@tauri-apps/plugin-dialog'
import { writeFile } from '@tauri-apps/plugin-fs'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog } from '../utils/dialog'
import AttachmentCanvas from './AttachmentCanvas.vue'
import { isTauriEnvironment, screwAttachmentApi, type AttachmentAnnotation, type AttachmentContent, type ScrewAttachment } from '../api'
import { isUserCancellation, showDetailedError } from '../utils/errorFeedback'



// 关闭原因：'cancel' 表示点取消按钮（走"放弃"分支），其他表示点 X/蒙层/ESC（走"中止"分支）
function isCancelClose(reason: unknown): boolean {
  return reason === 'cancel'
}

const props = withDefaults(defineProps<{
  modelValue: boolean
  screwSpecId: string
  screwName?: string
  mode?: 'preview' | 'edit'
}>(), { screwName: '', mode: 'preview' })

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  changed: [count: number]
}>()

// 应用侧栏宽度：覆盖层从侧栏右侧开始铺满主内容区
const sidebarWidth = inject<Ref<number>>('appSidebarWidth', ref(180))
const fullscreenState = inject<{ isFullscreen: Ref<boolean> }>('fullscreen', { isFullscreen: ref(false) })
const isFullscreen = fullscreenState.isFullscreen

const visible = computed({ get: () => props.modelValue, set: value => emit('update:modelValue', value) })
const attachments = ref<ScrewAttachment[]>([])
const currentAttachment = ref<ScrewAttachment | null>(null)
const browserFileInputRef = ref<HTMLInputElement | null>(null)
const currentContent = ref<AttachmentContent | null>(null)
const attachmentCanvasRef = ref<InstanceType<typeof AttachmentCanvas> | null>(null)
const annotations = ref<AttachmentAnnotation[]>([])
const displayName = ref('')
// 输入框只改「不含后缀的名称」；后缀固定显示、不可改
const displayNameInput = ref('')
const displayNameExt = computed(() => {
  const name = currentAttachment.value?.displayName || ''
  const i = name.lastIndexOf('.')
  return i > 0 ? name.slice(i) : ''
})
function stripDisplayExt(name: string): string {
  const i = name.lastIndexOf('.')
  return i > 0 ? name.slice(0, i) : name
}
const loadingList = ref(false)
const loadingContent = ref(false)
const importing = ref(false)
const saving = ref(false)
const exporting = ref(false)
const printingAttachment = ref(false)
const annotationsDirty = ref(false)
const isPdf = computed(() => currentAttachment.value?.mimeType === 'application/pdf')

function formatBytes(bytes: number) {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

async function loadList(preferredId = '') {
  if (!props.screwSpecId) return
  loadingList.value = true
  try {
    attachments.value = await screwAttachmentApi.list(props.screwSpecId)
    emit('changed', attachments.value.length)
    const target = attachments.value.find(item => item.id === preferredId)
      || attachments.value.find(item => item.id === currentAttachment.value?.id)
      || attachments.value[0]
    if (target) await selectAttachment(target)
    else resetSelection()
  } catch (error) {
    showDetailedError('加载螺丝规格附件列表', error)
  } finally {
    loadingList.value = false
  }
}

async function selectAttachment(item: ScrewAttachment) {
  if (annotationsDirty.value && currentAttachment.value?.id !== item.id) {
    try {
      await confirmDialog({ body: '当前标注尚未保存，是否先保存再切换？', header: '未保存的标注', confirmText: '保存并切换', cancelText: '放弃修改' })
      await saveAnnotations()
    } catch (reason) {
      if (!isCancelClose(reason)) return
    }
  }
  currentAttachment.value = item
  displayName.value = item.displayName
  displayNameInput.value = stripDisplayExt(item.displayName)
  annotations.value = item.annotations.map(annotation => ({ ...annotation }))
  annotationsDirty.value = false
  currentContent.value = null
  // 显式加载提示：大文件/云端懒下载可能耗时较长，加载期间主区域必须明确显示"正在加载"
  loadingContent.value = true
  await nextTick()
  try {
    const content = await screwAttachmentApi.read(item.id)
    // 用户在加载期间切换到其他附件：丢弃过期结果，避免旧内容覆盖新选择
    if (currentAttachment.value?.id !== item.id) return
    currentContent.value = content
  } catch (error) {
    if (currentAttachment.value?.id === item.id) showDetailedError('读取螺丝规格附件', error)
  } finally {
    if (currentAttachment.value?.id === item.id) loadingContent.value = false
  }
}

async function selectFiles() {
  if (!props.screwSpecId) return
  if (!isTauriEnvironment()) {
    browserFileInputRef.value?.click()
    return
  }
  const result = await open({
    multiple: true,
    directory: false,
    filters: [
      { name: '图片和 PDF', extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'pdf'] },
    ],
  })
  const files = Array.isArray(result) ? result : result ? [result] : []
  if (!files.length) return
  importing.value = true
  let latestId = ''
  try {
    for (const path of files) {
      const item = await screwAttachmentApi.import(props.screwSpecId, path)
      latestId = item.id
    }
    await loadList(latestId)
    MessagePlugin.success(`已添加 ${files.length} 个附件`)
  } catch (error) {
    showDetailedError('添加螺丝规格附件', error)
  } finally {
    importing.value = false
  }
}

async function handleBrowserFiles(event: Event) {
  const input = event.target as HTMLInputElement
  const files = [...(input.files || [])]
  input.value = ''
  if (!files.length) return
  importing.value = true
  let latestId = ''
  try {
    for (const file of files) {
      const item = await screwAttachmentApi.importFile(props.screwSpecId, file)
      latestId = item.id
    }
    await loadList(latestId)
    MessagePlugin.success(`已添加 ${files.length} 个附件`)
  } catch (error) {
    showDetailedError('添加螺丝规格附件', error)
  } finally {
    importing.value = false
  }
}

// 改名只在失焦 / 回车时保存：之前绑 @change，每敲一个字就调一次接口、弹一条提示，
// 打字过程中输入框还会被返回值覆盖（出现 .pdf 之类）。
async function saveDisplayName() {
  const target = currentAttachment.value
  if (!target) return
  const base = displayNameInput.value.trim()
  if (!base) { displayNameInput.value = stripDisplayExt(target.displayName); return }
  // 后缀固定：只改基础名，始终拼回原扩展名（.pdf/.jpg…）
  const next = base + displayNameExt.value
  if (next === target.displayName) { displayNameInput.value = base; return }
  saving.value = true
  try {
    const updated = await screwAttachmentApi.update(target.id, { displayName: next })
    Object.assign(target, updated)
    const listItem = attachments.value.find(item => item.id === updated.id)
    if (listItem) Object.assign(listItem, updated)
    displayName.value = updated.displayName
    displayNameInput.value = stripDisplayExt(updated.displayName)
    MessagePlugin.success('附件名称已更新')
  } catch (error) {
    showDetailedError('重命名螺丝规格附件', error)
  } finally { saving.value = false }
}

function markDirty() { annotationsDirty.value = true }

async function saveAnnotations() {
  if (!currentAttachment.value) return
  saving.value = true
  try {
    const updated = await screwAttachmentApi.update(currentAttachment.value.id, { annotations: annotations.value })
    Object.assign(currentAttachment.value, updated)
    const listItem = attachments.value.find(item => item.id === updated.id)
    if (listItem) Object.assign(listItem, updated)
    annotationsDirty.value = false
    MessagePlugin.success('标注已保存')
  } catch (error) {
    showDetailedError('保存附件标注', error)
  } finally { saving.value = false }
}

function safeExportName(value: string) {
  return value.replace(/[\\/:*?"<>|]+/g, '_').replace(/\.[^.]+$/, '').trim() || '附件'
}

async function exportAnnotatedCopy() {
  if (!currentAttachment.value || !attachmentCanvasRef.value) return
  exporting.value = true
  try {
    const rendered = await attachmentCanvasRef.value.exportRenderedPng()
    const suffix = rendered.isPdf ? `-第${rendered.pageNumber}页-标注` : '-标注'
    const filename = `${safeExportName(currentAttachment.value.displayName)}${suffix}.png`
    if (isTauriEnvironment()) {
      const target = await save({ defaultPath: filename, filters: [{ name: 'PNG 图片', extensions: ['png'] }] })
      if (!target) return
      await writeFile(target, rendered.bytes)
    } else {
      const blob = new Blob([rendered.bytes as BlobPart], { type: 'image/png' })
      const url = URL.createObjectURL(blob)
      const anchor = document.createElement('a')
      anchor.href = url
      anchor.download = filename
      anchor.click()
      URL.revokeObjectURL(url)
    }
    MessagePlugin.success(rendered.isPdf ? '已导出当前 PDF 页的标注副本' : '已导出标注副本')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('导出附件标注副本', error)
  } finally {
    exporting.value = false
  }
}

/** 打印当前显示的附件页（PDF 当前页 / 图片，含当前显示的标注）→ 调起系统打印窗口。 */
function buildAttachmentPrintHtml(dataUrl: string): string {
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>打印附件</title><style>
    * { box-sizing: border-box; }
    @page { size: A4 portrait; margin: 0; }
    html, body { margin: 0; padding: 0; background: #fff; }
    .sheet { width: 210mm; height: 297mm; display: flex; align-items: center; justify-content: center; overflow: hidden; }
    .sheet img { display: block; max-width: 210mm; max-height: 297mm; width: auto; height: auto; object-fit: contain; }
  </style></head><body><div class="sheet"><img src="${dataUrl}" alt=""></div></body></html>`
}

async function printAttachment() {
  if (!currentAttachment.value || !attachmentCanvasRef.value) return
  printingAttachment.value = true
  try {
    const rendered = await attachmentCanvasRef.value.exportRenderedPng()
    const bytes = rendered.bytes
    let binary = ''
    const chunk = 0x8000
    for (let i = 0; i < bytes.length; i += chunk) {
      binary += String.fromCharCode(...bytes.subarray(i, i + chunk))
    }
    const dataUrl = `data:image/png;base64,${btoa(binary)}`
    const html = buildAttachmentPrintHtml(dataUrl)
    // macOS WKWebView 不支持 window.print()：走 Tauri 原生打印（和包装标签/螺丝规格打印一致）
    if (/Mac/i.test(navigator.platform || navigator.userAgent)) {
      await invoke('print_html_window', { html })
      return
    }
    const iframe = document.createElement('iframe')
    iframe.style.position = 'fixed'
    iframe.style.right = '0'
    iframe.style.bottom = '0'
    iframe.style.width = '0'
    iframe.style.height = '0'
    iframe.style.border = '0'
    document.body.appendChild(iframe)
    const doc = iframe.contentWindow!.document
    doc.write(html)
    doc.close()
    iframe.contentWindow!.focus()
    await new Promise(resolve => setTimeout(resolve, 300))
    iframe.contentWindow!.print()
    setTimeout(() => iframe.remove(), 500)
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('打印附件', error)
  } finally {
    printingAttachment.value = false
  }
}

async function removeCurrent() {
  // 确认弹窗期间工作区可能被用户关闭（列表重置为空）：
  // 必须先捕获目标，确认返回后判空，否则读到 null.id 崩溃
  const target = currentAttachment.value
  if (!target) return
  try {
    await confirmDialog({ body: `确定删除附件“${target.displayName}”吗？此操作无法撤销。`, header: '删除附件' })
    await screwAttachmentApi.remove(target.id)
    if (!currentAttachment.value) return
    await loadList()
    MessagePlugin.success('附件已删除')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('删除螺丝规格附件', error)
  }
}

async function handleBeforeClose(done: () => void) {
  if (props.mode !== 'edit' || !annotationsDirty.value) {
    done()
    return
  }
  try {
    await confirmDialog({ body: '当前标注尚未保存，是否保存后关闭？', header: '未保存的标注', confirmText: '保存并关闭', cancelText: '放弃修改' })
    await saveAnnotations()
    if (!annotationsDirty.value) done()
  } catch (reason) {
    if (isCancelClose(reason)) done()
  }
}

function resetSelection() {
  currentAttachment.value = null
  currentContent.value = null
  loadingContent.value = false
  annotations.value = []
  annotationsDirty.value = false
  displayName.value = ''
  displayNameInput.value = ''
}

function resetWorkspace() {
  attachments.value = []
  resetSelection()
}

// 关闭请求统一走确认逻辑（编辑模式存在未保存标注时先询问）
function requestClose() {
  handleBeforeClose(() => { visible.value = false })
}

function handleKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape' && props.modelValue) {
    event.preventDefault()
    requestClose()
  }
}

watch(() => props.modelValue, (opened) => {
  if (opened) {
    window.addEventListener('keydown', handleKeydown)
  } else {
    window.removeEventListener('keydown', handleKeydown)
  }
})

onMounted(() => {
  if (props.modelValue) window.addEventListener('keydown', handleKeydown)
})
onUnmounted(() => window.removeEventListener('keydown', handleKeydown))

watch(() => [props.modelValue, props.screwSpecId] as const, ([opened, id]) => {
  if (opened && id) loadList()
}, { immediate: true })
</script>

<style scoped>
.attachment-workspace-overlay {
  position: fixed;
  top: 0;
  right: 0;
  bottom: 0;
  z-index: 3000;
  display: flex;
  flex-direction: column;
  min-width: 0;
  background: var(--card-bg);
  border-left: 1px solid var(--border);
  box-shadow: -10px 0 32px rgba(15, 23, 42, 0.16);
  transition: left 180ms ease, border-color 180ms ease, background-color 180ms ease;
}
.workspace-header { display: flex; align-items: center; gap: 12px; padding: 12px 18px; flex-shrink: 0; border-bottom: 1px solid var(--border); }
.workspace-title-mark { width: 40px; height: 40px; display: grid; place-items: center; flex-shrink: 0; border-radius: 12px; color: white; background: var(--primary); box-shadow: 0 8px 18px color-mix(in srgb, var(--primary) 26%, transparent); }
.workspace-title-mark .t-icon { font-size: 20px; }
.workspace-heading { min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.workspace-heading strong { color: var(--text-primary); font-size: 17px; }
.workspace-heading span { overflow: hidden; color: var(--text-muted); font-size: 12px; text-overflow: ellipsis; white-space: nowrap; }
.workspace-header > .t-tag { margin-left: auto; }
.workspace-close { width: 34px; height: 34px; display: grid; place-items: center; flex-shrink: 0; margin-left: 4px; border: 1px solid transparent; border-radius: 9px; color: var(--text-secondary); background: transparent; cursor: pointer; transition: 160ms ease; }
.workspace-close:hover { color: var(--text-primary); border-color: var(--border); background: var(--surface-hover); }
.workspace-close:focus-visible { outline: 2px solid var(--focus-ring); outline-offset: 2px; }
.workspace-layout { flex: 1; min-height: 0; display: grid; grid-template-columns: 300px minmax(0, 1fr); overflow: hidden; background: var(--bg); }
.workspace-layout.is-preview { grid-template-columns: 200px minmax(0, 1fr); }
.attachment-sidebar { min-height: 0; display: flex; flex-direction: column; border-right: 1px solid var(--border); background: var(--surface-muted); }
.sidebar-header { min-height: 48px; padding: 10px 12px; display: flex; align-items: center; justify-content: space-between; gap: 8px; border-bottom: 1px solid var(--border); }
.sidebar-header > div { min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.sidebar-header strong { color: var(--text-primary); font-size: 14px; }
.sidebar-header span { color: var(--text-muted); font-size: 11px; }
.browser-file-input { display: none; }
.attachment-loading, .attachment-list { flex: 1; min-height: 0; padding: 8px; overflow: auto; }
.attachment-list { display: flex; flex-direction: column; gap: 4px; }
.attachment-item { width: 100%; padding: 7px 9px; display: grid; grid-template-columns: 28px minmax(0, 1fr) 14px; align-items: center; gap: 8px; border: 1px solid transparent; border-radius: 8px; color: var(--text-secondary); background: transparent; text-align: left; cursor: pointer; transition: 160ms ease; }
.attachment-item:hover { border-color: var(--border); background: var(--card-bg); }
.attachment-item.is-active { border-color: color-mix(in srgb, var(--primary) 35%, var(--border)); background: var(--card-bg); box-shadow: 0 6px 14px rgba(15, 23, 42, 0.06); }
.attachment-type { width: 28px; height: 28px; display: grid; place-items: center; border-radius: 7px; }
.attachment-type.is-image { color: #2f855a; background: color-mix(in srgb, #48bb78 13%, var(--card-bg)); }
.attachment-type.is-pdf { color: #c53030; background: color-mix(in srgb, #e53e3e 12%, var(--card-bg)); }
.attachment-meta { min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.attachment-meta strong { overflow: hidden; color: var(--text-primary); font-size: 12px; text-overflow: ellipsis; white-space: nowrap; }
.attachment-meta span { color: var(--text-muted); font-size: 10px; }
.workspace-layout.is-preview .attachment-properties { display: none; }
.attachment-properties { padding: 14px; display: flex; flex-direction: column; gap: 10px; border-top: 1px solid var(--border); background: var(--card-bg); }
.section-label { color: var(--text-muted); font-size: 11px; font-weight: 600; letter-spacing: 0.08em; text-transform: uppercase; }
.property-row { display: grid; grid-template-columns: 66px minmax(0, 1fr); gap: 8px; color: var(--text-muted); font-size: 11px; }
.property-row strong { overflow: hidden; color: var(--text-secondary); font-weight: 500; text-overflow: ellipsis; white-space: nowrap; }
.attachment-main { min-width: 0; min-height: 0; overflow: hidden; background: var(--bg); }
.workspace-loading { height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; padding: 24px; text-align: center; }
.workspace-loading strong { color: var(--text-primary); font-size: 16px; }
.workspace-loading span { max-width: 420px; color: var(--text-muted); font-size: 12px; line-height: 1.6; }
.workspace-empty { height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px; color: var(--text-muted); }
.workspace-empty strong { color: var(--text-primary); font-size: 16px; }
.workspace-empty span { font-size: 12px; }
.empty-mark { width: 72px; height: 72px; margin-bottom: 4px; display: grid; place-items: center; border: 1px solid var(--border); border-radius: 22px; background: var(--card-bg); box-shadow: var(--shadow-card); }
.empty-mark .t-icon { color: var(--primary); font-size: 30px; }
.workspace-footer { width: 100%; padding: 10px 18px; display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-shrink: 0; border-top: 1px solid var(--border); background: var(--card-bg); }
.save-state, .preview-tip { display: flex; align-items: center; gap: 6px; color: var(--text-muted); font-size: 12px; }
.save-state.is-dirty { color: var(--td-warning-color); }
.footer-actions { display: flex; gap: 8px; }
@media (max-width: 900px) { .workspace-layout, .workspace-layout.is-preview { grid-template-columns: 220px minmax(600px, 1fr); overflow: auto; } }
@media (prefers-reduced-motion: reduce) {
  .attachment-workspace-overlay { transition: none; }
}
</style>

<style>
.workspace-fade-enter-active,
.workspace-fade-leave-active {
  transition: opacity 180ms ease, transform 180ms ease;
}
.workspace-fade-enter-from,
.workspace-fade-leave-to {
  opacity: 0;
  transform: translateX(24px);
}
@media (prefers-reduced-motion: reduce) {
  .workspace-fade-enter-active,
  .workspace-fade-leave-active {
    transition: none;
  }
}

.display-name-ext { color: var(--text-muted); }
</style>
