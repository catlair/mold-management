<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webGetById, webAdd, webUpdate, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
import { toFullName } from '../utils/punchName'
import AppNavBar from '../components/AppNavBar.vue'
import AppField from '../components/AppField.vue'
import AppButton from '../components/AppButton.vue'
import SpecField from '../components/SpecField.vue'

const route = useRoute()
const router = useRouter()
let editId = route.query.id ? String(route.query.id) : ''
const isEdit = !!editId
// 编辑模式读取原记录失败（或记录已不存在）：禁止保存，避免全空表单覆盖/新建出脏行
const editLoadFailed = ref(false)

const form = ref({ name: '', spec: '', material: '', safetyStock: '', remark: '' })
const materials = ref<string[]>([])
const submitting = ref(false)

async function loadData() {
  try {
    const rows = await webGetAll('冲头信息表')
    const set = new Set<string>()
    for (const r of rows) {
      if (r.material) set.add(String(r.material))
    }
    materials.value = [...set]
  } catch (e) {
    console.warn('[punch-form] 历史材质加载失败', e)
  }
  if (isEdit) {
    try {
      let r = await webGetById('冲头信息表', editId)
      if (!r) {
        // 离线行可能在打开本页期间被同步换发正式 ID：按映射跟进，避免保存落成幽灵行
        const mapped = loadIdMap()[editId]
        if (mapped) {
          editId = mapped
          r = await webGetById('冲头信息表', editId)
        }
      }
      if (r) {
        form.value.name = String(r.name ?? '')
        form.value.spec = String(r.spec ?? '')
        form.value.material = String(r.material ?? '')
        form.value.safetyStock = String(r.safetyStock ?? '')
        form.value.remark = String(r.remark ?? '')
      } else {
        editLoadFailed.value = true
        MessagePlugin.warning('未读取到原记录，已禁止保存')
      }
    } catch (e) {
      editLoadFailed.value = true
      console.error('[punch-form] 读取记录失败', e)
      MessagePlugin.warning('读取原记录失败，已禁止保存')
    }
  }
}

async function onSubmit() {
  if (submitting.value) return
  if (isEdit && editLoadFailed.value) {
    MessagePlugin.error('未读取到原记录，无法保存修改，请返回列表后重试')
    return
  }
  if (!form.value.name.trim()) {
    MessagePlugin.warning('请输入冲头名称')
    return
  }
  // 名称统一为全称（历史简写输入时自动转换）
  const full = toFullName(form.value.name.trim())
  const payload = { ...form.value, name: full ?? form.value.name.trim() }
  submitting.value = true
  try {
    if (isEdit) {
      await webUpdate('冲头信息表', editId, payload)
      webLogOperation({ table_name: '冲头信息表', operation: 'update', record_id: editId, summary: `修改冲头：${payload.name}` }).catch(() => {})
      MessagePlugin.success('已保存')
    } else {
      const created = await webAdd('冲头信息表', payload)
      webLogOperation({ table_name: '冲头信息表', operation: 'add', record_id: created?.id ?? '', summary: `新增冲头：${payload.name}` }).catch(() => {})
      if ((created as any)?._queued) MessagePlugin.warning('已保存到本机，联网后自动同步到云端')
      else MessagePlugin.success('已创建')
    }
    router.back()
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '保存失败')
  } finally {
    submitting.value = false
  }
}

onMounted(loadData)
</script>

<template>
  <div class="m-page form-page">
    <AppNavBar :title="isEdit ? '编辑冲头' : '新增冲头'" show-back />

    <div class="form-page__body">
      <AppField label="冲头名称" required tip="如 JMP M26、JMF M30 A122 M=3.7">
        <t-input v-model="form.name" size="large" placeholder="输入名称（自动补全全称）" clearable />
      </AppField>

      <AppField label="坯料规格">
        <SpecField v-model="form.spec" placeholder="如 12*15、18*18" />
      </AppField>

      <AppField label="材质">
        <div v-if="materials.length" class="chip-list">
          <button
            v-for="m in materials"
            :key="m"
            class="chip"
            :class="{ 'is-active': form.material === m }"
            @click="form.material = form.material === m ? '' : m"
          >
            {{ m }}
          </button>
        </div>
        <t-input v-model="form.material" size="large" placeholder="选择或输入材质" clearable />
      </AppField>

      <AppField label="安全库存">
        <t-input v-model="form.safetyStock" size="large" type="number" placeholder="低于此值提示入库" clearable />
      </AppField>

      <AppField label="备注">
        <t-textarea v-model="form.remark" :autosize="{ minRows: 2, maxRows: 4 }" placeholder="选填" />
      </AppField>

      <div class="form-page__actions">
        <AppButton variant="outline" @click="router.back()">取消</AppButton>
        <AppButton variant="primary" :disabled="submitting" @click="onSubmit">
          <LoadingIcon v-if="submitting" class="spin" />
          {{ submitting ? '保存中…' : isEdit ? '保存修改' : '创建冲头' }}
        </AppButton>
      </div>
    </div>
  </div>
</template>

<style scoped>
.form-page__body {
  display: flex;
  flex-direction: column;
  gap: 1.1rem;
  padding: 1.1rem 1rem 2rem;
}

.form-page__actions {
  display: flex;
  gap: 0.8rem;
  margin-top: 0.5rem;
}

.form-page__actions .app-btn {
  flex: 1;
}

.chip-list {
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem;
  margin-bottom: 0.6rem;
}

.chip {
  padding: 0.5rem 1rem;
  border: 1px solid var(--border);
  border-radius: 999px;
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-secondary);
  background: var(--card);
  cursor: pointer;
}

.chip.is-active {
  border-color: var(--brand);
  background: var(--brand-lighter);
  color: var(--brand);
  font-weight: 600;
}
</style>
