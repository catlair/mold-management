<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webGetById, webAdd, webUpdate, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
import AppNavBar from '../components/AppNavBar.vue'
import AppField from '../components/AppField.vue'
import AppButton from '../components/AppButton.vue'

const route = useRoute()
const router = useRouter()
let editId = route.query.id ? String(route.query.id) : ''
const isEdit = !!editId
// 编辑模式读取原记录失败（或记录已不存在）：禁止保存，避免全空表单覆盖/新建出脏行
const editLoadFailed = ref(false)

const form = ref({
  name: '',
  headType: '',
  threadType: '',
  headSize: '',
  headHeight: '',
  length: '',
  threadDiameter: '',
  shankLength: '',
  wireMaterial: '',
  plating: '',
  customer: '',
  externalId: '',
  customerInventoryCode: '',
  remark: '',
})

const rows = ref<any[]>([])
const submitting = ref(false)

const headTypeOptions = computed(() => collectOptions('headType'))
const threadTypeOptions = computed(() => collectOptions('threadType'))
const wireMaterialOptions = computed(() => collectOptions('wireMaterial'))
const platingOptions = computed(() => collectOptions('plating'))
const customerOptions = computed(() => collectOptions('customer'))

function collectOptions(field: string): string[] {
  const set = new Set<string>()
  for (const r of rows.value) {
    const v = r[field]
    if (v) set.add(String(v))
  }
  return [...set]
}

async function loadData() {
  try {
    rows.value = await webGetAll('螺丝规格表')
  } catch (e) {
    console.warn('[screw-form] 历史选项加载失败', e)
  }
  if (isEdit) {
    try {
      let r = await webGetById('螺丝规格表', editId)
      if (!r) {
        // 离线行可能在打开本页期间被同步换发正式 ID：按映射跟进，避免保存落成幽灵行
        const mapped = loadIdMap()[editId]
        if (mapped) {
          editId = mapped
          r = await webGetById('螺丝规格表', editId)
        }
      }
      if (r) {
        for (const key of Object.keys(form.value)) {
          if (r[key] !== undefined && r[key] !== null) (form.value as any)[key] = String(r[key])
        }
      } else {
        editLoadFailed.value = true
        MessagePlugin.warning('未读取到原记录，已禁止保存')
      }
    } catch (e) {
      editLoadFailed.value = true
      console.error('[screw-form] 读取记录失败', e)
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
    MessagePlugin.warning('请输入螺丝名称')
    return
  }
  submitting.value = true
  try {
    const payload = { ...form.value, name: form.value.name.trim() }
    if (isEdit) {
      await webUpdate('螺丝规格表', editId, payload)
      webLogOperation({ table_name: '螺丝规格表', operation: 'update', record_id: editId, summary: `修改螺丝规格：${payload.name}` }).catch(() => {})
      MessagePlugin.success('已保存')
    } else {
      const created = await webAdd('螺丝规格表', payload)
      webLogOperation({ table_name: '螺丝规格表', operation: 'add', record_id: created?.id ?? '', summary: `新增螺丝规格：${payload.name}` }).catch(() => {})
      MessagePlugin.success('已创建')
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
    <AppNavBar :title="isEdit ? '编辑规格' : '新增规格'" show-back />

    <div class="form-page__body">
      <AppField label="螺丝名称" required>
        <t-input v-model="form.name" size="large" placeholder="如 4.2 X 13" clearable />
      </AppField>

      <AppField label="螺丝头型">
        <t-select v-model="form.headType" size="large" filterable creatable clearable placeholder="选择历史头型或输入新头型">
          <t-option v-for="o in headTypeOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="牙型">
        <t-select v-model="form.threadType" size="large" filterable creatable clearable placeholder="选择历史牙型或输入新牙型">
          <t-option v-for="o in threadTypeOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="头/垫片大小" tip="如 9.1~9.3、5.3±0.1">
        <t-input v-model="form.headSize" size="large" placeholder="公差或范围" clearable />
      </AppField>

      <AppField label="头高" tip="如 2.3~2.4、2.3±0.1">
        <t-input v-model="form.headHeight" size="large" placeholder="公差或范围" clearable />
      </AppField>

      <AppField label="长度" tip="如 8±0.5、8-0.5、7.7~8.1">
        <t-input v-model="form.length" size="large" placeholder="公差或范围" clearable />
      </AppField>

      <AppField label="牙径" tip="如 2.5~2.6、4.22-0.18">
        <t-input v-model="form.threadDiameter" size="large" placeholder="公差或范围" clearable />
      </AppField>

      <AppField label="光钉长度" tip="如 11、11±0.1">
        <t-input v-model="form.shankLength" size="large" placeholder="公差或范围" clearable />
      </AppField>

      <AppField label="线材">
        <t-select v-model="form.wireMaterial" size="large" filterable creatable clearable placeholder="选择历史线材或输入新线材">
          <t-option v-for="o in wireMaterialOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="电镀">
        <t-select v-model="form.plating" size="large" filterable creatable clearable placeholder="选择常用电镀或输入新值">
          <t-option v-for="o in platingOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="客户名">
        <t-select v-model="form.customer" size="large" filterable creatable clearable placeholder="选择历史客户或输入新客户">
          <t-option v-for="o in customerOptions" :key="o" :label="o" :value="o" />
        </t-select>
      </AppField>

      <AppField label="外部ID">
        <t-input v-model="form.externalId" size="large" placeholder="如 A-001" clearable />
      </AppField>

      <AppField label="客户库存码">
        <t-input v-model="form.customerInventoryCode" size="large" placeholder="客户方物料码（选填）" clearable />
      </AppField>

      <AppField label="备注">
        <t-textarea v-model="form.remark" :autosize="{ minRows: 2, maxRows: 4 }" placeholder="选填" />
      </AppField>

      <div class="form-page__actions">
        <AppButton variant="outline" @click="router.back()">取消</AppButton>
        <AppButton variant="primary" :disabled="submitting" @click="onSubmit">
          <LoadingIcon v-if="submitting" class="spin" />
          {{ submitting ? '保存中…' : isEdit ? '保存修改' : '创建规格' }}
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
</style>
