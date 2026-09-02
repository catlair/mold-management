<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin, DialogPlugin } from 'tdesign-vue-next'
import { EditIcon, DeleteIcon, FileIcon, ImageIcon, ChevronRightIcon, UploadIcon, DownloadIcon } from 'tdesign-icons-vue-next'
import { webGetById, webGetAll, webDelete, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
import {
  webListAttachments,
  webUploadAttachment,
  webDownloadAttachment,
  webDeleteAttachment,
  webAttachmentObjectUrl,
  webThumbObjectUrl,
  validateAttachmentFile,
  resolveFileMime,
  type WebAttachmentMeta,
} from '../api/attachments'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import ToleranceText from '../components/ToleranceText.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'
import AttachmentViewer from '../components/AttachmentViewer.vue'
import ImageEditor from '../components/ImageEditor.vue'

const route = useRoute()
const router = useRouter()
let id = String(route.params.id ?? '')
// 加载序号：快速切换规格/同步触发重载时，旧的异步加载（关联/附件）不得覆盖新结果
let loadSeq = 0

const row = ref<any>(null)
const punches = ref<any[]>([])
const dies = ref<any[]>([])
const attachments = ref<WebAttachmentMeta[]>([])
const attachmentUrls = ref<Record<string, string>>({})
const attachmentFailed = ref<Record<string, boolean>>({})
const loading = ref(true)
const relsLoading = ref(false)
const attLoading = ref(false)

// 规格名称展示：无名称时回退 #id
const title = computed(() => (row.value?.name ? String(row.value.name) : `规格 ${id}`))

// 主表 punch/die 列跨端语义：「无」= 无需冲头/牙板；空 = 未选择（真源在关联表）
function isNone(v: unknown): boolean {
  return String(v ?? '').trim() === '无'
}

// 公差参数区（名称 → 字段）
const specParams = computed(() => {
  if (!row.value) return []
  const list = [
    ['头/垫片大小', 'headSize'],
    ['头高', 'headHeight'],
    ['长度', 'length'],
    ['牙径', 'threadDiameter'],
    ['光钉长度', 'shankLength'],
  ] as const
  return list.filter(([, key]) => row.value[key] !== '' && row.value[key] !== null && row.value[key] !== undefined)
})

// 基本信息区（名称 → 字段）
const baseFields = computed(() => {
  if (!row.value) return []
  const list = [
    ['头型', 'headType'],
    ['牙型', 'threadType'],
    ['线材', 'wireMaterial'],
    ['电镀', 'plating'],
    ['客户名', 'customer'],
    ['外部ID', 'externalId'],
    ['备注', 'remark'],
  ] as const
  return list.filter(([, key]) => row.value[key] !== '' && row.value[key] !== null && row.value[key] !== undefined)
})

async function loadData() {
  const seq = ++loadSeq
  try {
    const r = await webGetById('螺丝规格表', id)
    if (seq !== loadSeq) return
    // 离线新增的规格会在后台同步补推时换发正式 ID（OL- → 正式号）并删除本地 OL- 行，
    // 本页若仍持有旧 OL- id，按换号映射跳转到新地址，避免后续编辑/删除落到幽灵行。
    if (!r) {
      const mapped = loadIdMap()[id]
      if (mapped) {
        router.replace(`/screw-spec/${encodeURIComponent(mapped)}`)
        return
      }
    }
    row.value = r
    if (r) {
      // 三段独立加载：主数据就绪即渲染首屏；关联（本地）与附件（云端）各自后台加载、分区显示加载态
      loadRels(String(r.id), seq)
      loadAttachments(String(r.id), seq)
    }
  } catch (e) {
    console.error('[screw-detail] 加载失败', e)
    MessagePlugin.error('加载失败，请重试')
  } finally {
    loading.value = false
  }
}

async function loadRels(screwId: string, seq: number) {
  try {
    relsLoading.value = true
    const [punchRels, dieRels, punchInfos, dieInfos] = await Promise.all([
      webGetAll('冲头-螺丝规格关联'),
      webGetAll('牙板-螺丝规格关联'),
      webGetAll('冲头信息表'),
      webGetAll('牙板信息表'),
    ])
    if (seq !== loadSeq) return
    const punchMap = new Map(punchInfos.map((p) => [String(p.id), p]))
    const dieMap = new Map(dieInfos.map((d) => [String(d.id), d]))
    // 关联行去重后映射，避免重复关联渲染出重复 <li>（重复 key）
    const punchIds = [...new Set(punchRels.filter((x) => String(x.screwSpecId) === screwId).map((x) => String(x.punchId)))]
    const dieIds = [...new Set(dieRels.filter((x) => String(x.screwSpecId) === screwId).map((x) => String(x.dieId)))]
    punches.value = punchIds.map((pid) => punchMap.get(pid)).filter(Boolean) as any[]
    dies.value = dieIds.map((did) => dieMap.get(did)).filter(Boolean) as any[]
  } catch (e) {
    console.error('[screw-detail] 关联加载失败', e)
  } finally {
    relsLoading.value = false
  }
}

async function loadAttachments(screwId: string, seq: number) {
  try {
    // 断网时直接跳过云端附件查询（附件元数据不进本地持库，本地无数据可读），
    // 避免 20s 请求超时期间附件区一直停在加载态
    if (typeof navigator !== 'undefined' && navigator.onLine === false) return
    attachmentsDisposed = false
    attLoading.value = true
    attachmentFailed.value = {}
    const metas = await webListAttachments(screwId)
    if (seq !== loadSeq) return
    attachments.value = metas
    // 释放旧 objectURL，避免长列表反复加载时内存泄漏
    for (const url of Object.values(attachmentUrls.value)) URL.revokeObjectURL(url)
    attachmentUrls.value = {}
    // 逐个就绪逐个显示：每张图的 t-image 各自转圈（谁先加载完谁先显示）
    const tasks = metas.map(async (a): Promise<[string, string] | null> => {
      try {
        // 图片：经 CF 代理取原图 objectURL；PDF：有缩略图取缩略图（省流量）
        if (a.mimeType.startsWith('image/')) return [a.id, await webAttachmentObjectUrl(a)]
        if (a.thumbPath) return [a.id, await webThumbObjectUrl(a)]
        return null
      } catch {
        // 单个加载失败标记后回退图标，不影响其余
        attachmentFailed.value[a.id] = true
        return null
      }
    })
    for (const task of tasks) {
      const e = await task
      if (!e) continue
      if (attachmentsDisposed) {
        // 组件已卸载：立即回收，不入 ref
        URL.revokeObjectURL(e[1])
        continue
      }
      attachmentUrls.value = { ...attachmentUrls.value, [e[0]]: e[1] }
    }
  } catch (e) {
    console.warn('[screw-detail] 附件加载失败', e)
  } finally {
    attLoading.value = false
  }
}

// 卸载时回收全部附件 blob URL（P2：此前只在下次加载时释放，长会话 PWA 泄漏内存）
let attachmentsDisposed = false
onBeforeUnmount(() => {
  attachmentsDisposed = true
  for (const url of Object.values(attachmentUrls.value)) URL.revokeObjectURL(url)
  attachmentUrls.value = {}
})

// ---- 附件查看 / 编辑 / 上传 / 下载 / 删除 ----
const viewerOpen = ref(false)
const viewerIndex = ref(0)
const editorOpen = ref(false)
const editorSrc = ref('')
const editingId = ref('')
const uploading = ref(false)
const fileInput = ref<HTMLInputElement | null>(null)

const imageItems = computed(() =>
  attachments.value
    .filter((a) => a.mimeType.startsWith('image/') && attachmentUrls.value[a.id])
    .map((a) => ({ id: a.id, name: a.displayName, url: attachmentUrls.value[a.id] })),
)

function onAttClick(a: WebAttachmentMeta) {
  if (a.mimeType.startsWith('image/')) {
    const idx = imageItems.value.findIndex((x) => x.id === a.id)
    if (idx >= 0) {
      viewerIndex.value = idx
      viewerOpen.value = true
    }
    return
  }
  if (a.mimeType === 'application/pdf') {
    router.push(`/pdf-preview?screwSpecId=${encodeURIComponent(id)}&attachmentId=${encodeURIComponent(a.id)}`)
  }
}

function onEditAtt(a: WebAttachmentMeta) {
  const url = attachmentUrls.value[a.id]
  if (!url) {
    MessagePlugin.warning('图片尚未加载完成，请稍后再试')
    return
  }
  editingId.value = a.id
  editorSrc.value = url
  editorOpen.value = true
}

function onEditAttById(attachmentId: string) {
  const a = attachments.value.find((x) => x.id === attachmentId)
  if (a) onEditAtt(a)
}

async function onEditorSave(payload: { blob: Blob; displayName: string }) {
  try {
    // 派生版本：新唯一 id 上传，derived_from 指向原图；原图永不覆盖
    await webUploadAttachment({
      screwSpecId: id,
      bytes: payload.blob,
      fileName: `${payload.displayName}.jpg`,
      mimeType: 'image/jpeg',
      displayName: payload.displayName,
      derivedFrom: editingId.value,
    })
    editorOpen.value = false
    MessagePlugin.success('已保存为新图，原图保留')
    await loadAttachments(id, loadSeq)
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '保存失败')
  }
}

function onPickFiles() {
  fileInput.value?.click()
}

/** 附件大小展示：KB / MB */
function formatSize(bytes: number): string {
  if (!bytes || bytes <= 0) return ''
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

async function onFilesChosen(event: Event) {
  const input = event.target as HTMLInputElement
  const files = [...(input.files ?? [])]
  input.value = ''
  if (!files.length) return
  for (const f of files) {
    const err = validateAttachmentFile(f)
    if (err) {
      MessagePlugin.error(`${f.name}：${err}`)
      return
    }
  }
  uploading.value = true
  try {
    for (const f of files) {
      await webUploadAttachment({ screwSpecId: id, bytes: f, fileName: f.name, mimeType: resolveFileMime(f) })
    }
    MessagePlugin.success(`已上传 ${files.length} 个附件`)
    await loadAttachments(id, loadSeq)
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '上传失败')
  } finally {
    uploading.value = false
  }
}

async function onDownloadAtt(a: WebAttachmentMeta) {
  try {
    const blob = await webDownloadAttachment(a)
    const url = URL.createObjectURL(blob)
    const el = document.createElement('a')
    el.href = url
    el.download = a.displayName
    el.click()
    setTimeout(() => URL.revokeObjectURL(url), 5000)
  } catch {
    MessagePlugin.error('下载失败')
  }
}

function onDeleteAtt(a: WebAttachmentMeta) {
  const dialog = DialogPlugin.confirm({
    header: '删除附件',
    body: `确定删除「${a.displayName}」？此操作不可恢复。`,
    confirmBtn: { content: '删除', theme: 'danger' },
    cancelBtn: '取消',
    onConfirm: async () => {
      try {
        await webDeleteAttachment(a)
        MessagePlugin.success('已删除')
        dialog.destroy()
        await loadAttachments(id, loadSeq)
      } catch {
        MessagePlugin.error('删除失败')
      }
    },
    onClose: () => dialog.destroy(),
  })
}

function goEdit() {
  router.push(`/screw-spec/new?id=${encodeURIComponent(id)}`)
}

// 关联冲头/牙板跳转到对应详情页
function goPunch(p: any) {
  router.push(`/punch/detail/${encodeURIComponent(p.id)}`)
}

function goDie(d: any) {
  router.push(`/die/detail/${encodeURIComponent(d.id)}`)
}

function onDelete() {
  const name = row.value?.name ?? id
  let deleting = false
  const dialog = DialogPlugin.confirm({
    header: '删除确认',
    body: `确定删除螺丝规格「${name}」吗？关联的冲头/牙板关联与附件将一并清理。`,
    confirmBtn: { content: '删除', theme: 'danger' },
    cancelBtn: '取消',
    onConfirm: async () => {
      if (deleting) return
      deleting = true
      // 云端删除期间确认按钮转 loading，防连点重复提交（级联清理关联与附件耗时更长）
      dialog.setConfirmLoading(true)
      try {
        const ok = await webDelete('螺丝规格表', id)
        if (!ok) {
          // 云端拒绝（401/403 权限等）：本地数据未动，提示而非假装成功
          MessagePlugin.error('删除失败：云端拒绝该操作，请检查登录状态后重试')
          return
        }
        webLogOperation({ table_name: '螺丝规格表', operation: 'delete', record_id: id, summary: `删除螺丝规格：${name}` }).catch(() => {})
        MessagePlugin.success('已删除')
        router.replace('/screw-spec')
      } catch (e) {
        MessagePlugin.error(e instanceof Error ? e.message : '删除失败')
      } finally {
        dialog.destroy()
      }
    },
    onClose: () => dialog.destroy(),
  })
}

onMounted(loadData)
// 同步落定后刷新（换号跳转由 loadData 内的映射逻辑处理）
useSyncRefresh(loadData)
// 路由参数变化（含换号 replace）时组件被复用，需手动重载
watch(() => route.params.id, (v) => {
  if (typeof v === 'string' && v && v !== id) {
    id = v
    loadData()
  }
})
</script>

<template>
  <div class="m-page detail">
    <AppNavBar :title="title" show-back>
      <template #right>
        <button class="detail__edit" @click="goEdit"><EditIcon /> 编辑</button>
      </template>
    </AppNavBar>

    <AppSkeleton v-if="loading" kind="detail" />
    <AppEmpty v-else-if="!row" text="记录不存在" />

    <template v-else>
      <!-- 名称与库存码 -->
      <section class="detail__head">
        <h2 class="detail__name">{{ row.name }}</h2>
        <div class="detail__tags">
          <span v-if="row.customerInventoryCode" class="tag tag--brand">库存码 {{ row.customerInventoryCode }}</span>
          <span v-if="row.externalId" class="tag tag--muted">{{ row.externalId }}</span>
          <span v-if="row.customer" class="tag tag--outline">{{ row.customer }}</span>
        </div>
      </section>

      <!-- 公差参数 -->
      <section v-if="specParams.length" class="detail__card">
        <h3 class="detail__card-title">规格参数</h3>
        <div class="param-grid">
          <div v-for="[label, key] in specParams" :key="key" class="param-cell">
            <span class="param-cell__label">{{ label }}</span>
            <span class="param-cell__value"><ToleranceText :value="row[key]" /></span>
          </div>
        </div>
      </section>

      <!-- 基本信息 -->
      <section v-if="baseFields.length" class="detail__card">
        <h3 class="detail__card-title">基本信息</h3>
        <dl class="kv">
          <div v-for="[label, key] in baseFields" :key="key" class="kv__row">
            <dt>{{ label }}</dt>
            <dd :class="key === 'headType' ? 'val--head' : key === 'threadType' ? 'val--thread' : ''">{{ row[key] }}</dd>
          </div>
        </dl>
      </section>

      <!-- 关联冲头 -->
      <section class="detail__card">
        <h3 class="detail__card-title">关联冲头 <span v-if="!relsLoading" class="count">{{ punches.length }}</span></h3>
        <!-- 三态：加载中 / 已关联或无需（主表 punch=无）/ 未关联（空） -->
        <div v-if="relsLoading" class="rel-empty is-none"><span>加载中…</span></div>
        <div
          v-else-if="!punches.length"
          class="rel-empty"
          :class="{ 'is-none': isNone(row.punch) }"
          @click="!isNone(row.punch) && goEdit()"
        >
          <span>{{ isNone(row.punch) ? '无需冲头' : '未关联冲头' }}</span>
          <span v-if="!isNone(row.punch)" class="rel-empty__action">去关联 ›</span>
        </div>
        <ul v-else class="rel-list">
          <li v-for="p in punches" :key="p.id" class="rel-item rel-item--link" @click="goPunch(p)">
            <span class="rel-item__name">{{ p.name }}</span>
            <span v-if="p.spec" class="tag tag--outline">{{ p.spec }}</span>
            <span v-if="p.material" class="rel-item__dim">{{ p.material }}</span>
            <span v-if="String(p.id) === row.punch" class="tag tag--brand">外显</span>
            <ChevronRightIcon class="rel-item__arrow" />
          </li>
        </ul>
      </section>

      <!-- 关联牙板 -->
      <section class="detail__card">
        <h3 class="detail__card-title">关联牙板 <span v-if="!relsLoading" class="count">{{ dies.length }}</span></h3>
        <div v-if="relsLoading" class="rel-empty is-none"><span>加载中…</span></div>
        <div
          v-else-if="!dies.length"
          class="rel-empty"
          :class="{ 'is-none': isNone(row.die) }"
          @click="!isNone(row.die) && goEdit()"
        >
          <span>{{ isNone(row.die) ? '无需牙板' : '未关联牙板' }}</span>
          <span v-if="!isNone(row.die)" class="rel-empty__action">去关联 ›</span>
        </div>
        <ul v-else class="rel-list">
          <li v-for="d in dies" :key="d.id" class="rel-item rel-item--link" @click="goDie(d)">
            <span class="rel-item__name">{{ d.name }}</span>
            <span v-if="d.machineType" class="rel-item__dim">{{ d.machineType }}</span>
            <span v-if="String(d.id) === row.die" class="tag tag--brand">外显</span>
            <ChevronRightIcon class="rel-item__arrow" />
          </li>
        </ul>
      </section>

      <!-- 附件 -->
      <section class="detail__card">
        <div class="att-head">
          <h3 class="detail__card-title">附件 <span v-if="!attLoading" class="count">{{ attachments.length }}</span></h3>
          <button class="att-upload" :disabled="uploading" @click="onPickFiles">
            <UploadIcon /> {{ uploading ? '上传中…' : '上传' }}
          </button>
          <!-- 不设 accept：部分安卓机带图片类 accept 会弹「媒体/相册」选择器选不了 PDF 等文件，
               改为不限制类型由系统文件选择器选择，类型/大小在代码里校验 -->
          <input
            ref="fileInput"
            type="file"
            multiple
            hidden
            @change="onFilesChosen"
          />
        </div>
        <p v-if="attLoading" class="att-empty">附件加载中…</p>
        <p v-else-if="!attachments.length" class="att-empty">暂无附件，点右上角「上传」添加图纸 / 图片 / PDF</p>
        <div v-else class="att-list">
          <div
            v-for="a in attachments"
            :key="a.id"
            class="att-item"
            :class="{ 'is-clickable': a.mimeType.startsWith('image/') || a.mimeType === 'application/pdf' }"
            @click="onAttClick(a)"
          >
            <!-- 已就绪：真实缩略图；未就绪：t-image 各自的加载动画；失败：回退图标 -->
            <img v-if="attachmentUrls[a.id]" :src="attachmentUrls[a.id]" class="att-item__thumb" alt="" />
            <t-image
              v-else-if="!attachmentFailed[a.id] && (a.mimeType.startsWith('image/') || a.thumbPath)"
              class="att-item__thumb att-item__thumb--td"
              fit="cover"
            >
              <template #loading>
                <t-loading size="small" />
              </template>
            </t-image>
            <span v-else class="att-item__icon"><FileIcon v-if="a.mimeType === 'application/pdf'" /><ImageIcon v-else /></span>
            <span class="att-item__name">
              {{ a.displayName }}
              <i v-if="a.derivedFrom" class="att-item__badge">编辑版</i>
            </span>
            <span v-if="a.size" class="att-item__size">{{ formatSize(a.size) }}</span>
            <span class="att-item__ops">
              <button v-if="a.mimeType.startsWith('image/')" title="编辑" @click.stop="onEditAtt(a)"><EditIcon /></button>
              <button title="下载" @click.stop="onDownloadAtt(a)"><DownloadIcon /></button>
              <button title="删除" class="is-danger" @click.stop="onDeleteAtt(a)"><DeleteIcon /></button>
            </span>
          </div>
        </div>
      </section>

      <div class="detail__footer">
        <button class="detail__delete" @click="onDelete"><DeleteIcon /> 删除规格</button>
      </div>
    </template>

    <!-- 全屏图片查看器 / 图片编辑器 -->
    <AttachmentViewer
      v-if="viewerOpen"
      :items="imageItems"
      :start-index="viewerIndex"
      @close="viewerOpen = false"
      @edit="onEditAttById"
    />
    <ImageEditor
      v-if="editorOpen"
      :src="editorSrc"
      :display-name="attachments.find((a) => a.id === editingId)?.displayName ?? '图片'"
      @cancel="editorOpen = false"
      @save="onEditorSave"
    />
  </div>
</template>

<style scoped>
.detail {
  /* 底部 Tab 常驻（约 4.5rem）+ 删除按钮区，需留足空间避免按钮被截断 */
  padding-bottom: calc(6rem + var(--safe-bottom));
}

.detail__edit {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  padding: 0.4rem 0.85rem;
  border: none;
  border-radius: 999px;
  background: var(--brand-lighter);
  color: var(--brand);
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.detail__head {
  margin: 0 1rem;
  margin-top: 1rem;
  padding: 1.1rem 1.15rem;
  border-radius: 16px;
  background: var(--card);
  border: 1px solid var(--border);
}

.detail__name {
  font-size: 1.45rem;
  font-weight: 700;
  color: var(--text-primary);
  word-break: break-all;
}

.detail__tags {
  display: flex;
  flex-wrap: wrap;
  gap: 0.4rem;
  margin-top: 0.6rem;
}

.tag {
  display: inline-flex;
  align-items: center;
  padding: 0.18rem 0.6rem;
  border-radius: 6px;
  font-size: 0.82rem;
  font-weight: 500;
}

.tag--brand {
  background: var(--brand-lighter);
  color: var(--brand);
}

.tag--muted {
  background: var(--bg);
  color: var(--text-secondary);
}

.tag--outline {
  border: 1px solid var(--border);
  color: var(--text-secondary);
}

.detail__card {
  margin: 0.8rem 1rem;
  padding: 1rem 1.1rem;
  border-radius: 16px;
  background: var(--card);
  border: 1px solid var(--border);
}

.detail__card-title {
  display: flex;
  align-items: center;
  gap: 0.4rem;
  margin-bottom: 0.7rem;
  font-size: 1rem;
  font-weight: 600;
  color: var(--text-primary);
}

.count {
  font-size: 0.8rem;
  font-weight: 500;
  color: var(--text-muted);
}

.param-grid {
  display: grid;
  grid-template-columns: repeat(2, 1fr);
  gap: 0.75rem;
}

.param-cell {
  display: flex;
  flex-direction: column;
  gap: 0.2rem;
  padding: 0.65rem 0.8rem;
  border-radius: 10px;
  background: var(--bg);
}

.param-cell__label {
  font-size: 0.78rem;
  color: var(--text-muted);
}

.param-cell__value {
  font-size: 1.15rem;
  font-weight: 600;
  color: var(--text-primary);
}

.kv {
  display: flex;
  flex-direction: column;
}

.kv__row {
  display: flex;
  align-items: flex-start;
  gap: 0.9rem;
  padding: 0.5rem 0;
}

.kv__row + .kv__row {
  border-top: 1px solid var(--border);
}

.kv__row dt {
  flex-shrink: 0;
  width: 4.5rem;
  font-size: 0.9rem;
  color: var(--text-muted);
}

.kv__row dd {
  flex: 1;
  font-size: 1rem;
  color: var(--text-primary);
  word-break: break-all;
}

/* 头型紫（冲头成形）/ 牙型绿（牙板成形），与列表卡片、关联标签同色系 */
.kv__row dd.val--head {
  color: #7c5ce0;
  font-weight: 600;
}

.kv__row dd.val--thread {
  color: var(--success);
  font-weight: 600;
}

.rel-list {
  list-style: none;
  display: flex;
  flex-direction: column;
  gap: 0.5rem;
}

/* 空关联占位：细窄一行。未关联 → 虚线+去关联入口；无需 → 灰底实线不可点，明显区分 */
.rel-empty {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
  padding: 0.55rem 0.75rem;
  border: 1px dashed var(--border);
  border-radius: 10px;
  font-size: 0.85rem;
  color: var(--text-muted);
  cursor: pointer;
}

.rel-empty.is-none {
  border-style: solid;
  background: var(--bg);
  cursor: default;
}

.rel-empty__action {
  flex-shrink: 0;
  color: var(--brand);
  font-weight: 600;
}

.att-empty {
  padding: 0.3rem 0;
  font-size: 0.85rem;
  color: var(--text-muted);
}

.rel-item {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  padding: 0.6rem 0.75rem;
  border-radius: 10px;
  background: var(--bg);
}

.rel-item--link {
  cursor: pointer;
  transition: background 0.15s;
}

.rel-item--link:active {
  background: var(--border);
}

.rel-item__arrow {
  flex-shrink: 0;
  color: var(--text-muted);
  font-size: 1rem;
}

.rel-item__name {
  flex: 1;
  min-width: 0;
  font-size: 1rem;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.rel-item__dim {
  font-size: 0.82rem;
  color: var(--text-muted);
}

.att-list {
  display: flex;
  gap: 0.6rem;
  overflow-x: auto;
  padding-bottom: 0.3rem;
}

.att-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.6rem;
  margin-bottom: 0.7rem;
}

.att-head .detail__card-title {
  margin-bottom: 0;
}

.att-upload {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  padding: 0.4rem 0.85rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.85rem;
  font-weight: 600;
  cursor: pointer;
}

.att-upload:disabled {
  opacity: 0.6;
}

.att-item__ops {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  flex-shrink: 0;
}

.att-item__ops button {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.7rem;
  height: 1.7rem;
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--card);
  color: var(--text-secondary);
  font-size: 0.85rem;
  cursor: pointer;
}

.att-item__ops button.is-danger {
  color: var(--danger);
  border-color: var(--danger-light);
}

.att-item__badge {
  font-style: normal;
  margin-left: 0.25rem;
  padding: 0.05rem 0.3rem;
  border-radius: 4px;
  font-size: 0.68rem;
  color: var(--brand);
  background: var(--brand-lighter);
}

.att-item {
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.3rem;
  min-width: 4.6rem;
  max-width: 7rem;
}

.att-item__thumb {
  width: 4.6rem;
  height: 4.6rem;
  border-radius: 10px;
  object-fit: cover;
  border: 1px solid var(--border);
}

.att-item__icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 4.6rem;
  height: 4.6rem;
  border-radius: 10px;
  background: var(--bg);
  color: var(--text-muted);
  font-size: 1.6rem;
}

.att-item__name {
  width: 100%;
  font-size: 0.75rem;
  color: var(--text-secondary);
  text-align: center;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.att-item__size {
  font-size: 0.68rem;
  color: var(--text-muted);
  margin-top: -0.15rem;
}

.att-item__thumb--td {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  background: var(--bg);
}

.att-item__thumb--td .t-loading {
  color: var(--brand);
}

.att-item.is-clickable {
  cursor: pointer;
}

.att-item.is-clickable .att-item__icon {
  color: var(--danger);
}

.detail__footer {
  padding: 0.5rem 1rem;
}

.detail__delete {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.4rem;
  width: 100%;
  height: 3rem;
  border: 1px solid var(--danger);
  border-radius: 12px;
  background: transparent;
  color: var(--danger);
  font-size: 1.05rem;
  font-weight: 600;
  cursor: pointer;
}
</style>
