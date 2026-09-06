<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webGetById, webAdd, webUpdate, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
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

const form = ref({ name: '', machineType: '', wireDiameter: '', safetyStock: '', remark: '' })
const machineTypes = ref<string[]>([])
const submitting = ref(false)

async function loadData() {
  try {
    const rows = await webGetAll('牙板信息表')
    const set = new Set<string>()
    for (const r of rows) {
      if (r.machineType) set.add(String(r.machineType))
    }
    machineTypes.value = [...set]
  } catch (e) {
    console.warn('[die-form] 历史机型加载失败', e)
  }
  if (isEdit) {
    try {
      let r = await webGetById('牙板信息表', editId)
      if (!r) {
        // 离线行可能在打开本页期间被同步换发正式 ID：按映射跟进，避免保存落成幽灵行
        const mapped = loadIdMap()[editId]
        if (mapped) {
          editId = mapped
          r = await webGetById('牙板信息表', editId)
        }
      }
      if (r) {
        form.value.name = String(r.name ?? '')
        form.value.machineType = String(r.machineType ?? '')
        form.value.wireDiameter = String(r.wireDiameter ?? '')
        form.value.safetyStock = String(r.safetyStock ?? '')
        form.value.remark = String(r.remark ?? '')
      } else {
        editLoadFailed.value = true
        MessagePlugin.warning('未读取到原记录，已禁止保存')
      }
    } catch (e) {
      editLoadFailed.value = true
      console.error('[die-form] 读取记录失败', e)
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
    MessagePlugin.warning('请输入牙板名称')
    return
  }
  const payload = { ...form.value, name: form.value.name.trim() }
  submitting.value = true
  try {
    if (isEdit) {
      await webUpdate('牙板信息表', editId, payload)
      webLogOperation({ table_name: '牙板信息表', operation: 'update', record_id: editId, summary: `修改牙板：${payload.name}` }).catch(() => {})
      MessagePlugin.success('已保存')
    } else {
      const created = await webAdd('牙板信息表', payload)
      webLogOperation({ table_name: '牙板信息表', operation: 'add', record_id: created?.id ?? '', summary: `新增牙板：${payload.name}` }).catch(() => {})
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
    <AppNavBar :title="isEdit ? '编辑牙板' : '新增牙板'" show-back />

    <div class="form-page__body">
      <AppField label="牙板名称" required tip="如 M3-24、M4.2-18X16、6*16点焊">
        <t-input v-model="form.name" size="large" placeholder="输入牙板名称" clearable />
      </AppField>

      <AppField label="机型">
        <div v-if="machineTypes.length" class="chip-list">
          <button
            v-for="m in machineTypes"
            :key="m"
            class="chip"
            :class="{ 'is-active': form.machineType === m }"
            @click="form.machineType = form.machineType === m ? '' : m"
          >
            {{ m }}
          </button>
        </div>
        <t-input v-model="form.machineType" size="large" placeholder="选择或输入机型" clearable />
      </AppField>

      <AppField label="线径">
        <SpecField v-model="form.wireDiameter" placeholder="如 1.2" />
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
          {{ submitting ? '保存中…' : isEdit ? '保存修改' : '创建牙板' }}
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
