<script setup lang="ts">
// 冲头/牙板通用「入库 / 领用」记录组件：嵌入详情页，
// 支持录入（本地优先，离线 OL- 补推）与记录列表展示，库存由 changed 事件触发父页重算。
// 字段与 PC 端一致：入库 = 数量/日期/状态/备注（status='已到货' 才计入库存）；
// 领用 = 领用人/数量/日期/备注。
import { computed, onMounted, ref } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { AddIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import { webAdd, webQueryWhere, webLogOperation } from '../api/crud'
import AppField from './AppField.vue'

const props = defineProps<{ kind: 'punch' | 'die'; itemId: string }>()
const emit = defineEmits<{ (e: 'changed'): void }>()

const CFG = {
  punch: { inSheet: '冲头入库记录', outSheet: '冲头领用记录', idKey: 'punchId', label: '冲头' },
  die: { inSheet: '牙板入库记录', outSheet: '牙板领用记录', idKey: 'dieId', label: '牙板' },
} as const

const cfg = computed(() => CFG[props.kind])

interface RecordRow {
  id: string
  quantity: string
  date: string
  status: string
  user: string
  remark: string
}

const inRecords = ref<RecordRow[]>([])
const outRecords = ref<RecordRow[]>([])
const recordsLoading = ref(true)

const showInForm = ref(false)
const showOutForm = ref(false)
const submittingIn = ref(false)
const submittingOut = ref(false)

// datetime-local 控件用本地时间 'YYYY-MM-DDTHH:mm'；落库转 'YYYY-MM-DD HH:mm:ss'（与 PC 端格式一致）
function nowLocal(): string {
  const d = new Date()
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`
}

function toStamp(v: string): string {
  if (!v) return ''
  return v.includes('T') ? `${v.replace('T', ' ')}:00` : v
}

const inForm = ref({ quantity: '', orderDate: nowLocal(), status: '已到货', remark: '' })
const outForm = ref({ user: '', quantity: '', useDate: nowLocal(), remark: '' })

async function loadRecords() {
  recordsLoading.value = true
  try {
    const [ins, outs] = await Promise.all([
      webQueryWhere(cfg.value.inSheet, cfg.value.idKey, props.itemId),
      webQueryWhere(cfg.value.outSheet, cfg.value.idKey, props.itemId),
    ])
    const mapIn = (r: any): RecordRow => ({
      id: String(r.id),
      quantity: String(r.quantity ?? ''),
      date: String(r.orderDate ?? ''),
      status: String(r.status ?? ''),
      user: '',
      remark: String(r.remark ?? ''),
    })
    const mapOut = (r: any): RecordRow => ({
      id: String(r.id),
      quantity: String(r.quantity ?? ''),
      date: String(r.useDate ?? ''),
      status: '',
      user: String(r.user ?? ''),
      remark: String(r.remark ?? ''),
    })
    // 最近在前（字符串时间戳可直接比较）
    inRecords.value = ins.map(mapIn).sort((a, b) => (a.date < b.date ? 1 : -1))
    outRecords.value = outs.map(mapOut).sort((a, b) => (a.date < b.date ? 1 : -1))
  } catch (e) {
    console.error('[stock-records] 记录加载失败', e)
  } finally {
    recordsLoading.value = false
  }
}

async function submitIn() {
  if (submittingIn.value) return
  const qtyRaw = String(inForm.value.quantity ?? '').trim()
  const qty = Number(qtyRaw)
  if (!qtyRaw || !Number.isInteger(qty) || qty <= 0) {
    MessagePlugin.warning('请输入正确的入库数量（正整数）')
    return
  }
  submittingIn.value = true
  try {
    // status：未到货不计入库存（与桌面/PC 端库存计算一致），默认已到货
    const created = await webAdd(cfg.value.inSheet, {
      [cfg.value.idKey]: props.itemId,
      quantity: String(qty),
      orderDate: toStamp(inForm.value.orderDate),
      status: inForm.value.status || '已到货',
      remark: inForm.value.remark,
    })
    webLogOperation({
      table_name: cfg.value.inSheet,
      operation: 'add',
      record_id: String(created?.id ?? ''),
      summary: `${cfg.value.label}入库 ×${qty}${inForm.value.status === '未到货' ? '（未到货）' : ''}`,
    }).catch(() => {})
    MessagePlugin.success(inForm.value.status === '未到货' ? '已记录（未到货，不计入库存）' : '入库成功')
    showInForm.value = false
    inForm.value = { quantity: '', orderDate: nowLocal(), status: '已到货', remark: '' }
    await loadRecords()
    emit('changed')
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '保存失败')
  } finally {
    submittingIn.value = false
  }
}

async function submitOut() {
  if (submittingOut.value) return
  if (!String(outForm.value.user ?? '').trim()) {
    MessagePlugin.warning('请输入领用人')
    return
  }
  const qtyRaw = String(outForm.value.quantity ?? '').trim()
  const qty = Number(qtyRaw)
  if (!qtyRaw || !Number.isInteger(qty) || qty <= 0) {
    MessagePlugin.warning('请输入正确的领用数量（正整数）')
    return
  }
  submittingOut.value = true
  try {
    const created = await webAdd(cfg.value.outSheet, {
      [cfg.value.idKey]: props.itemId,
      user: String(outForm.value.user).trim(),
      quantity: String(qty),
      useDate: toStamp(outForm.value.useDate),
      remark: outForm.value.remark,
    })
    webLogOperation({
      table_name: cfg.value.outSheet,
      operation: 'add',
      record_id: String(created?.id ?? ''),
      summary: `${cfg.value.label}领用 ×${qty}（${String(outForm.value.user).trim()}）`,
    }).catch(() => {})
    MessagePlugin.success('领用成功')
    showOutForm.value = false
    outForm.value = { user: '', quantity: '', useDate: nowLocal(), remark: '' }
    await loadRecords()
    emit('changed')
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '保存失败')
  } finally {
    submittingOut.value = false
  }
}

onMounted(loadRecords)

defineExpose({ loadRecords })
</script>

<template>
  <div class="stock-records">
    <!-- 入库 -->
    <section class="sr-card">
      <div class="sr-head">
        <h3 class="sr-title">入库记录 <span class="sr-count">{{ inRecords.length }}</span></h3>
        <button class="sr-add" @click="showOutForm = false; showInForm = !showInForm">
          <AddIcon /> 入库
        </button>
      </div>
      <div v-if="showInForm" class="sr-form">
        <AppField label="入库数量" required>
          <t-input v-model="inForm.quantity" size="large" type="number" inputmode="numeric" placeholder="正整数" />
        </AppField>
        <AppField label="入库时间">
          <input v-model="inForm.orderDate" type="datetime-local" class="native-dt" />
        </AppField>
        <AppField label="状态" tip="未到货不计入库存">
          <t-select v-model="inForm.status" size="large">
            <t-option label="已到货" value="已到货" />
            <t-option label="未到货" value="未到货" />
          </t-select>
        </AppField>
        <AppField label="备注">
          <t-input v-model="inForm.remark" size="large" placeholder="选填" />
        </AppField>
        <div class="sr-actions">
          <button class="sr-btn sr-btn--ghost" @click="showInForm = false">取消</button>
          <button class="sr-btn sr-btn--primary" :disabled="submittingIn" @click="submitIn">
            <LoadingIcon v-if="submittingIn" class="spin" />
            {{ submittingIn ? '保存中…' : '保存入库' }}
          </button>
        </div>
      </div>
      <p v-if="recordsLoading" class="sr-empty">加载中…</p>
      <p v-else-if="!inRecords.length" class="sr-empty">暂无入库记录</p>
      <ul v-else class="sr-list">
        <li v-for="r in inRecords" :key="r.id" class="sr-item">
          <span class="sr-item__qty">+{{ r.quantity }}</span>
          <span v-if="r.status && r.status !== '已到货'" class="sr-item__status">{{ r.status }}</span>
          <span class="sr-item__date">{{ r.date || '—' }}</span>
          <span v-if="r.remark" class="sr-item__remark">{{ r.remark }}</span>
        </li>
      </ul>
    </section>

    <!-- 领用 -->
    <section class="sr-card">
      <div class="sr-head">
        <h3 class="sr-title">领用记录 <span class="sr-count">{{ outRecords.length }}</span></h3>
        <button class="sr-add" @click="showInForm = false; showOutForm = !showOutForm">
          <AddIcon /> 领用
        </button>
      </div>
      <div v-if="showOutForm" class="sr-form">
        <AppField label="领用人" required>
          <t-input v-model="outForm.user" size="large" placeholder="谁领用的" />
        </AppField>
        <AppField label="领用数量" required>
          <t-input v-model="outForm.quantity" size="large" type="number" inputmode="numeric" placeholder="正整数" />
        </AppField>
        <AppField label="领用时间">
          <input v-model="outForm.useDate" type="datetime-local" class="native-dt" />
        </AppField>
        <AppField label="备注">
          <t-input v-model="outForm.remark" size="large" placeholder="选填" />
        </AppField>
        <div class="sr-actions">
          <button class="sr-btn sr-btn--ghost" @click="showOutForm = false">取消</button>
          <button class="sr-btn sr-btn--primary" :disabled="submittingOut" @click="submitOut">
            <LoadingIcon v-if="submittingOut" class="spin" />
            {{ submittingOut ? '保存中…' : '保存领用' }}
          </button>
        </div>
      </div>
      <p v-if="recordsLoading" class="sr-empty">加载中…</p>
      <p v-else-if="!outRecords.length" class="sr-empty">暂无领用记录</p>
      <ul v-else class="sr-list">
        <li v-for="r in outRecords" :key="r.id" class="sr-item">
          <span class="sr-item__qty sr-item__qty--out">-{{ r.quantity }}</span>
          <span v-if="r.user" class="sr-item__user">{{ r.user }}</span>
          <span class="sr-item__date">{{ r.date || '—' }}</span>
          <span v-if="r.remark" class="sr-item__remark">{{ r.remark }}</span>
        </li>
      </ul>
    </section>
  </div>
</template>

<style scoped>
.stock-records {
  display: flex;
  flex-direction: column;
  gap: 0.8rem;
}

.sr-card {
  margin: 0 1rem;
  padding: 0.9rem 1rem;
  border: 1px solid var(--border);
  border-radius: 14px;
  background: var(--card);
}

.sr-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.sr-title {
  font-size: 1rem;
  font-weight: 600;
  color: var(--text-primary);
}

.sr-count {
  font-size: 0.8rem;
  font-weight: 500;
  color: var(--text-muted);
}

.sr-add {
  display: inline-flex;
  align-items: center;
  gap: 0.2rem;
  padding: 0.28rem 0.7rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.82rem;
  font-weight: 600;
  cursor: pointer;
}

.sr-form {
  display: flex;
  flex-direction: column;
  gap: 0.8rem;
  margin-top: 0.75rem;
  padding: 0.85rem;
  border: 1px dashed var(--border);
  border-radius: 12px;
  background: var(--bg);
}

/* 原生日期时间控件：手机唤起系统选择器 */
.native-dt {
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

.sr-actions {
  display: flex;
  gap: 0.6rem;
}

.sr-btn {
  flex: 1;
  height: 2.6rem;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.3rem;
  border-radius: 10px;
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.sr-btn:disabled {
  opacity: 0.5;
  cursor: not-allowed;
}

.sr-btn--ghost {
  border: 1px solid var(--border);
  background: var(--card);
  color: var(--text-secondary);
}

.sr-btn--primary {
  border: none;
  background: var(--brand);
  color: #fff;
}

.sr-empty {
  margin-top: 0.6rem;
  font-size: 0.85rem;
  color: var(--text-muted);
}

.sr-list {
  list-style: none;
  margin-top: 0.6rem;
  display: flex;
  flex-direction: column;
}

.sr-item {
  display: flex;
  align-items: center;
  gap: 0.55rem;
  padding: 0.5rem 0;
  font-size: 0.9rem;
}

.sr-item + .sr-item {
  border-top: 1px solid var(--border);
}

.sr-item__qty {
  flex-shrink: 0;
  font-weight: 700;
  color: var(--success);
  min-width: 2.6rem;
}

.sr-item__qty--out {
  color: var(--danger);
}

.sr-item__user {
  flex-shrink: 0;
  color: var(--brand);
  font-weight: 600;
}

.sr-item__status {
  flex-shrink: 0;
  padding: 0.05rem 0.45rem;
  border-radius: 5px;
  font-size: 0.75rem;
  color: var(--text-muted);
  background: var(--bg);
}

.sr-item__date {
  flex: 1;
  text-align: right;
  font-size: 0.78rem;
  color: var(--text-muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.sr-item__remark {
  flex-shrink: 1;
  min-width: 0;
  max-width: 40%;
  font-size: 0.78rem;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.spin {
  animation: sr-spin 1s linear infinite;
}

@keyframes sr-spin {
  to {
    transform: rotate(360deg);
  }
}
</style>
