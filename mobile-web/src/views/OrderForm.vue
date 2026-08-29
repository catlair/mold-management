<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webAdd, webLogOperation } from '../api/crud'
import AppNavBar from '../components/AppNavBar.vue'
import AppField from '../components/AppField.vue'
import AppButton from '../components/AppButton.vue'

const router = useRouter()

const screws = ref<any[]>([])
const loadingSpecs = ref(true)
const submitting = ref(false)

// 今天（本地时区）YYYY-MM-DD，作为提交日期默认值
function today(): string {
  const d = new Date()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${d.getFullYear()}-${m}-${day}`
}

const form = ref({
  screwSpecId: '',
  submitDate: today(),
  deliveryDate: '',
  quantity: '',
})

// 规格下拉：本地持库全量螺丝规格，显示名称（无名称回退 #id）
const specOptions = computed(() =>
  screws.value
    .map((s) => ({ label: s.name ? String(s.name) : `#${s.id}`, value: String(s.id) }))
    .sort((a, b) => a.label.localeCompare(b.label, 'zh')),
)

async function loadData() {
  try {
    screws.value = await webGetAll('螺丝规格表')
  } catch (e) {
    console.error('[order-form] 规格列表加载失败', e)
    MessagePlugin.error('规格列表加载失败，请重试')
  } finally {
    loadingSpecs.value = false
  }
}

async function onSubmit() {
  if (submitting.value) return
  if (!form.value.screwSpecId) {
    MessagePlugin.warning('请选择螺丝规格')
    return
  }
  const qty = Number(form.value.quantity)
  if (!form.value.quantity.trim() || !Number.isInteger(qty) || qty <= 0) {
    MessagePlugin.warning('请输入正确的下单数量（正整数）')
    return
  }
  submitting.value = true
  try {
    const created = await webAdd('最近订单', {
      screwSpecId: form.value.screwSpecId,
      submitDate: form.value.submitDate,
      deliveryDate: form.value.deliveryDate,
      quantity: String(qty),
    })
    const specLabel = specOptions.value.find((o) => o.value === form.value.screwSpecId)?.label ?? ''
    webLogOperation({
      table_name: '最近订单',
      operation: 'add',
      record_id: String(created?.id ?? ''),
      summary: `新增订单：${specLabel} ×${qty}`,
    }).catch(() => {})
    MessagePlugin.success('已创建订单')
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
    <AppNavBar title="新增订单" show-back />

    <div class="form-page__body">
      <AppField label="螺丝规格" required tip="选择要下单的规格">
        <t-select
          v-model="form.screwSpecId"
          size="large"
          filterable
          :loading="loadingSpecs"
          placeholder="搜索或选择螺丝规格"
        >
          <t-option v-for="o in specOptions" :key="o.value" :label="o.label" :value="o.value" />
        </t-select>
      </AppField>

      <AppField label="提交日期">
        <input v-model="form.submitDate" type="date" class="native-date" />
      </AppField>

      <AppField label="交货日期">
        <input v-model="form.deliveryDate" type="date" class="native-date" />
      </AppField>

      <AppField label="下单数量" required tip="正整数">
        <t-input v-model="form.quantity" size="large" type="number" inputmode="numeric" placeholder="如 5000" />
      </AppField>

      <div class="form-page__actions">
        <AppButton variant="outline" @click="router.back()">取消</AppButton>
        <AppButton variant="primary" :disabled="submitting" @click="onSubmit">
          <LoadingIcon v-if="submitting" class="spin" />
          {{ submitting ? '保存中…' : '创建订单' }}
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

/* 原生日期控件在手机上唤起系统日期选择器，比组件库日期面板更适合触屏 */
.native-date {
  width: 100%;
  height: 2.6rem;
  padding: 0 0.75rem;
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--card);
  color: var(--text-primary);
  font-size: 1rem;
  font-family: inherit;
}
</style>
