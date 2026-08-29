<script setup lang="ts">
// PDF 预览：经 CF 代理取二进制（objectURL 喂 iframe，无法带请求头的场景）+ 下载。
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useRoute } from 'vue-router'
import { DownloadIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import { webListAttachments, webDownloadAttachment } from '../api/attachments'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'

const route = useRoute()
const screwSpecId = String(route.query.screwSpecId ?? '')
const attachmentId = String(route.query.attachmentId ?? '')
const url = ref('')
const displayName = ref('PDF')
const error = ref('')
let objectUrl = ''

function onDownload() {
  if (!url.value) return
  const a = document.createElement('a')
  a.href = url.value
  a.download = displayName.value
  a.click()
}

onMounted(async () => {
  try {
    const metas = await webListAttachments(screwSpecId)
    const meta = metas.find((m) => m.id === attachmentId)
    if (!meta) throw new Error('附件不存在')
    displayName.value = meta.displayName || '附件.pdf'
    const blob = await webDownloadAttachment(meta)
    objectUrl = URL.createObjectURL(blob)
    url.value = objectUrl
  } catch (e) {
    error.value = e instanceof Error ? e.message : '加载失败'
  }
})

onBeforeUnmount(() => {
  if (objectUrl) URL.revokeObjectURL(objectUrl)
})
</script>

<template>
  <div class="pdf">
    <AppNavBar :title="displayName" show-back>
      <template #right>
        <button class="pdf__download" :disabled="!url" @click="onDownload"><DownloadIcon /> 下载</button>
      </template>
    </AppNavBar>
    <iframe v-if="url" :src="url" class="pdf__frame" />
    <AppEmpty v-else-if="error" :text="error" />
    <div v-else class="pdf__loading">
      <LoadingIcon class="spin pdf__loading-icon" />
      <span>正在加载 PDF…</span>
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
  cursor: pointer;
}

.pdf__download:disabled {
  opacity: 0.5;
}

.pdf__frame {
  flex: 1;
  width: 100%;
  border: none;
  background: #fff;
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
