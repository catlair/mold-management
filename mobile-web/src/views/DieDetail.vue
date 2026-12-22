<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { DialogPlugin, MessagePlugin } from 'tdesign-vue-next'
import { EditIcon, DeleteIcon, ChevronRightIcon } from 'tdesign-icons-vue-next'
import { webGetById, webGetAll, webDelete, webLogOperation } from '../api/crud'
import { webCalculateStock, type StockRow } from '../api/stock'
import { loadIdMap } from '../api/outbox'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import AppSkeleton from '../components/AppSkeleton.vue'
import StockRecords from '../components/StockRecords.vue'

const route = useRoute()
const router = useRouter()
let id = String(route.params.id)
const row = ref<any>(null)
const loading = ref(true)

// 实时库存（入库-领用，与库存页同源计算）
const stock = ref<StockRow | null>(null)

// 关联螺丝（唯一真源：牙板-螺丝规格关联表）
const screws = ref<any[]>([])

async function loadData() {
  try {
    const [r, rels, stockRows] = await Promise.all([
      webGetById('牙板信息表', id),
      webGetAll('牙板-螺丝规格关联'),
      webCalculateStock('die').catch(() => [] as StockRow[]),
    ])
    // 离线新增的行会在后台同步补推时换发正式 ID（OL- → 正式号）并删除本地 OL- 行，
    // 本页若仍持有旧 OL- id，按换号映射跳转到新地址，避免后续编辑/删除落到幽灵行。
    if (!r) {
      const mapped = loadIdMap()[id]
      if (mapped) {
        router.replace(`/die/detail/${encodeURIComponent(mapped)}`)
        return
      }
    }
    row.value = r
    if (!r) return
    stock.value = stockRows.find((s) => String(s.itemId) === id) ?? null

    // 按 dieId 过滤关联，去重后逐个查名称
    const screwIds = [...new Set(rels.filter((rel: any) => String(rel.dieId) === id).map((rel: any) => rel.screwSpecId))]
    if (screwIds.length) {
      const allScrews = await webGetAll('螺丝规格表')
      const map = new Map(allScrews.map((s: any) => [String(s.id), s]))
      screws.value = screwIds.map((sid: string) => map.get(String(sid))).filter(Boolean)
    } else {
      screws.value = []
    }
  } catch (e) {
    console.error('[die-detail] 加载失败', e)
  } finally {
    loading.value = false
  }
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

function goEdit() {
  router.push(`/die/new?id=${encodeURIComponent(id)}`)
}

function goScrew(s: any) {
  router.push(`/screw-spec/${encodeURIComponent(s.id)}`)
}

function onDelete() {
  if (!row.value) return
  const name = row.value.name
  let deleting = false
  const dialog = DialogPlugin.confirm({
    header: '删除确认',
    body: `确定删除牙板「${name}」？此操作不可撤销。`,
    confirmBtn: { content: '删除', theme: 'danger' },
    cancelBtn: '取消',
    onConfirm: async () => {
      if (deleting) return
      deleting = true
      // 云端删除期间确认按钮转 loading，防连点重复提交
      dialog.setConfirmLoading(true)
      try {
        const ok = await webDelete('牙板信息表', id)
        if (!ok) {
          // 云端拒绝（401/403 权限等）：本地数据未动，提示而非假装成功
          MessagePlugin.error('删除失败：云端拒绝该操作，请检查登录状态后重试')
          return
        }
        webLogOperation({ table_name: '牙板信息表', operation: 'delete', record_id: id, summary: `删除牙板：${name}` }).catch(() => {})
        MessagePlugin.success('已删除')
        router.back()
      } catch (e) {
        MessagePlugin.error(e instanceof Error ? e.message : '删除失败')
      } finally {
        dialog.destroy()
      }
    },
    onClose: () => dialog.destroy(),
  })
}
</script>

<template>
  <div v-if="loading" class="detail">
    <AppNavBar title="牙板详情" show-back />
    <AppSkeleton kind="detail" />
  </div>
  <div v-else-if="!row" class="detail detail--empty">记录不存在</div>
  <div v-else class="detail">
    <AppNavBar :title="String(row.name ?? '牙板详情')" show-back>
      <template #right>
        <button class="detail__edit" @click="goEdit"><EditIcon /> 编辑</button>
      </template>
    </AppNavBar>

    <!-- 基本信息 -->
    <section class="detail__section">
      <h2 class="detail__heading">基本信息</h2>
      <dl class="info-grid">
        <div class="info-item" v-if="stock">
          <dt>当前库存</dt>
          <dd class="stock-dd">
            <b :class="stock.currentStock < stock.safetyStock ? 'is-low' : ''">{{ stock.currentStock }}</b>
            <span class="tag" :class="stock.status === '需入库' ? 'tag--need' : 'tag--ok'">{{ stock.status }}</span>
          </dd>
        </div>
        <div class="info-item" v-if="row.name">
          <dt>名称</dt><dd>{{ row.name }}</dd>
        </div>
        <div class="info-item" v-if="row.machineType">
          <dt>机型</dt><dd>{{ row.machineType }}</dd>
        </div>
        <div class="info-item" v-if="row.wireDiameter">
          <dt>线径</dt><dd>{{ row.wireDiameter }}</dd>
        </div>
        <div class="info-item" v-if="row.safetyStock != null && row.safetyStock !== ''">
          <dt>安全库存</dt><dd>{{ row.safetyStock }}</dd>
        </div>
      </dl>
      <p v-if="row.remark" class="detail__remark">{{ row.remark }}</p>
    </section>

    <!-- 入库 / 领用 -->
    <StockRecords kind="die" :item-id="id" @changed="loadData" />

    <!-- 关联螺丝 -->
    <section class="detail__section">
      <h2 class="detail__heading">关联螺丝 <span class="count">{{ screws.length }}</span></h2>
      <div v-if="!screws.length" class="empty-hint">未关联螺丝</div>
      <ul v-else class="rel-list">
        <li v-for="s in screws" :key="s.id" class="rel-item rel-item--link" @click="goScrew(s)">
          <span class="rel-item__name">{{ s.name }}</span>
          <span v-if="s.headType" class="tag tag--outline">{{ s.headType }}</span>
          <span v-if="s.plating" class="tag tag--muted">{{ s.plating }}</span>
          <ChevronRightIcon class="rel-item__arrow" />
        </li>
      </ul>
    </section>

    <!-- 删除 -->
    <button class="detail__del" @click="onDelete"><DeleteIcon /> 删除牙板</button>
  </div>
</template>

<style scoped>
.detail {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(6rem + var(--safe-bottom));
}

.detail--empty {
  display: flex;
  align-items: center;
  justify-content: center;
  color: var(--text-muted);
  padding-top: 40%;
}

.detail__edit {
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

.detail__section {
  margin: 1rem 1rem 0;
  padding: 1.15rem 1.05rem;
  border-radius: 16px;
  background: var(--card);
  border: 1px solid var(--border);
}

.detail__heading {
  font-size: 1rem;
  font-weight: 600;
  color: var(--text-primary);
  margin-bottom: 0.85rem;
}

.count {
  font-weight: 400;
  font-size: 0.85rem;
  color: var(--text-muted);
}

.info-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 0.7rem 1rem;
}

.info-item {
  display: contents;
}

.info-item dt {
  font-size: 0.8rem;
  color: var(--text-muted);
  white-space: nowrap;
}

.info-item dd {
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-primary);
  word-break: break-all;
}

.stock-dd {
  display: flex;
  align-items: center;
  gap: 0.4rem;
}

.stock-dd b {
  font-variant-numeric: tabular-nums;
}

.stock-dd b.is-low {
  color: var(--danger);
}

.tag--ok {
  background: var(--success-light);
  color: var(--success);
}

.tag--need {
  background: var(--danger-light);
  color: var(--danger);
}

.detail__remark {
  margin-top: 0.75rem;
  padding-top: 0.75rem;
  border-top: 1px dashed var(--border);
  font-size: 0.9rem;
  color: var(--text-secondary);
  line-height: 1.55;
  white-space: pre-wrap;
}

.empty-hint {
  text-align: center;
  color: var(--text-muted);
  font-size: 0.9rem;
  padding: 1.5rem 0;
}

.rel-list {
  list-style: none;
  padding: 0;
  margin: 0;
  display: flex;
  flex-direction: column;
  gap: 0.5rem;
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

.rel-item__name {
  flex: 1;
  font-size: 0.95rem;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.rel-item__arrow {
  flex-shrink: 0;
  color: var(--text-muted);
  font-size: 1rem;
}

.tag {
  display: inline-flex;
  align-items: center;
  padding: 0.12rem 0.5rem;
  border-radius: 5px;
  font-size: 0.78rem;
  font-weight: 500;
  flex-shrink: 0;
}

.tag--outline {
  border: 1px solid var(--border);
  color: var(--text-secondary);
}

.tag--muted {
  background: var(--bg);
  color: var(--text-muted);
}

.detail__del {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0.35rem;
  width: calc(100% - 2rem);
  margin: 1.5rem auto 0.75rem;
  padding: 0.85rem;
  border: 1px solid var(--danger);
  border-radius: 14px;
  background: transparent;
  color: var(--danger);
  font-size: 1rem;
  font-weight: 600;
  cursor: pointer;
}
</style>
