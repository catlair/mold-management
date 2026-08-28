<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRoute } from 'vue-router'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webListAttachments, webAttachmentPublicUrl } from '../api/attachments'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'

const route = useRoute()
const screwSpecId = String(route.query.screwSpecId ?? '')
const attachmentId = String(route.query.attachmentId ?? '')
const url = ref('')
const error = ref('')

onMounted(async () => {
  try {
    const metas = await webListAttachments(screwSpecId)
    const meta = metas.find((m) => m.id === attachmentId)
    if (!meta) throw new Error('附件不存在')
    url.value = await webAttachmentPublicUrl(meta)
  } catch (e) {
    error.value = e instanceof Error ? e.message : '加载失败'
  }
})
</script>

<template>
  <div class="pdf">
    <AppNavBar title="PDF 预览" show-back />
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
