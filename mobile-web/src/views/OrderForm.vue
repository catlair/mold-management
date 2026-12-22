<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { LoadingIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webAdd, webLogOperation } from '../api/crud'
import { normalizeSearchText } from '../utils/searchNormalize'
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

// 规格下拉：本地持库全量螺丝规格，显示名称（无名称回退 #id）。
// 选项内补充库存码/头型/牙型/客户，帮助区分同名/近似规格；
// 搜索走归一化（*、×、x 互通）并覆盖这些辅助字段，如 2*8 可命中 2×8。
const specOptions = computed(() =>
  screws.value
    .map((s) => ({
      label: s.name ? String(s.name) : `#${s.id}`,
      value: String(s.id),
      code: String(s.customerInventoryCode ?? ''),
      headType: String(s.headType ?? ''),
      threadType: String(s.threadType ?? ''),
      customer: String(s.customer ?? ''),
      search: normalizeSearchText(
        [s.name, s.customerInventoryCode, s.externalId, s.customer, s.headType, s.threadType]
          .filter((v) => v !== undefined && v !== null && String(v).trim() !== '')
          .map((v) => String(v))
          .join(' '),
      ),
    }))
    .sort((a, b) => a.label.localeCompare(b.label, 'zh')),
)

/** 自定义过滤：搜索词与候选文本两侧都归一化，分隔符互通。 */
function filterSpec(search: string, option: { value: unknown }): boolean {
  const k = normalizeSearchText(search.trim())
  if (!k) return true
  const hit = specOptions.value.find((o) => o.value === String(option.value))
  return !!hit?.search.includes(k)
}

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
  // t-input type="number" 的 v-model 可能返回 number（非 string），
  // 统一转 String 再校验，避免对数字调 .trim() 抛 TypeError 静默中断提交
  const qtyRaw = String(form.value.quantity ?? '').trim()
  const qty = Number(qtyRaw)
  if (!qtyRaw || !Number.isInteger(qty) || qty <= 0) {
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
    // 入队(离线)时不弹成功——crud 统一提示 + 底部横幅已告知「存本机、联网后补推」
    if (!(created as any)?._queued) MessagePlugin.success('已创建订单')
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
          :filter="filterSpec"
          :loading="loadingSpecs"
          placeholder="搜索或选择螺丝规格（支持库存码/头型/牙型/客户）"
        >
          <t-option v-for="o in specOptions" :key="o.value" :label="o.label" :value="o.value">
            <div class="spec-opt">
              <span class="spec-opt__name">{{ o.label }}</span>
              <span v-if="o.code" class="spec-opt__tag spec-opt__tag--brand">库存码 {{ o.code }}</span>
              <span v-if="o.headType" class="spec-opt__tag spec-opt__tag--head">{{ o.headType }}</span>
              <span v-if="o.threadType" class="spec-opt__tag spec-opt__tag--thread">{{ o.threadType }}</span>
              <span v-if="o.customer" class="spec-opt__tag">{{ o.customer }}</span>
            </div>
          </t-option>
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

/* 规格下拉选项：名称 + 库存码/头型/牙型/客户标签行，帮助区分同名规格 */
.spec-opt {
  display: flex;
  align-items: center;
  gap: 0.4rem;
  flex-wrap: wrap;
}

.spec-opt__name {
  font-weight: 600;
  color: var(--text-primary);
}

.spec-opt__tag {
  padding: 0.06rem 0.45rem;
  border-radius: 5px;
  font-size: 0.74rem;
  color: var(--text-secondary);
  background: var(--bg);
}

.spec-opt__tag--brand {
  color: var(--brand);
  background: var(--brand-lighter);
  font-weight: 600;
}

/* 头型紫（冲头成形）/ 牙型绿（牙板成形），与详情页/列表页标签同色系 */
.spec-opt__tag--head {
  color: #7c5ce0;
  border: 1px solid currentColor;
}

.spec-opt__tag--thread {
  color: var(--success);
  border: 1px solid currentColor;
}
</style>
