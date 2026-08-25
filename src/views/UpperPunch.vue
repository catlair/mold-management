<template>
  <div class="page-container" :class="{ 'is-fullscreen': isFullscreen }">
    <t-card>
      <template #header>
        <div class="card-header">
          <div class="card-header-left">
            <t-icon name="arrow-up" />
            <span>上冲管理</span>
          </div>
          <div class="header-right">
            <t-button variant="outline" @click="askAgent">
              <template #icon><t-icon name="chat" /></template>
              问 AI
            </t-button>
            <t-button theme="primary" @click="handleAdd">
              <template #icon><t-icon name="add" /></template>
              添加上冲
            </t-button>
            <t-input v-model="tableSearch" placeholder="筛选当前表格..." clearable class="header-search-input">
              <template #prefix-icon><t-icon name="search" /></template>
            </t-input>
            <FullscreenToggle />
          </div>
        </div>
      </template>

      <t-tabs v-model="activeTab">
        <t-tab-panel value="info" label="上冲信息">
           <DataTable v-model:search="tableSearch" :hide-search="true" table-id="upper-punch.info" :data="upperPunchList" :loading="loading" :highlight-id="highlightId">
            <ConfigurableTable field="name" title="名称" width="160" sortable />
            <ConfigurableTable field="diameter" title="口径" width="100" sortable />
            <ConfigurableTable field="wireMaterial" title="对应线材" width="120" sortable />
            <ConfigurableTable field="safetyStock" title="安全库存" width="100" sortable />
            <ConfigurableTable field="currentStock" title="当前库存" width="100" sortable />
            <ConfigurableTable field="status" title="库存状态" width="100" sortable>
              <template #default="{ row }">
                <t-tag v-if="row.status" :theme="row.status === '需入库' ? 'danger' : 'success'" variant="dark" shape="round" size="small">
                  {{ row.status }}
                </t-tag>
              </template>
            </ConfigurableTable>
            <ConfigurableTable field="remark" title="备注" min-width="120" />
            <ConfigurableTable title="操作" :width="allowDelete ? 110 : 76" class-name="operation-column" header-class-name="operation-column">
              <template #default="{ row }">
                <t-button size="small" variant="outline" theme="primary" @click="handleEdit(row)">编辑</t-button>
                <t-button size="small" variant="outline" theme="danger" v-if="allowDelete" @click="handleDelete(row)">删除</t-button>
              </template>
            </ConfigurableTable>
          </DataTable>
        </t-tab-panel>

        <t-tab-panel value="order" label="入库记录">
          <div class="tab-header">
            <div class="record-heading">
              <div class="record-heading__title">入库记录</div>
              <div class="record-heading__count">共 {{ orderList.length }} 条</div>
            </div>
            <t-button theme="primary" size="small" @click="showOrderDialog = true">新增入库</t-button>
          </div>
          <div class="record-table-scroll">
            <ConfigurableTTable table-id="upper-punch.order" class="record-table" :data="orderPaginated" style="width: 100%">
              <ConfigurableTable title="上冲" width="26%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getUpperPunchName(row.upperPunchId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable field="quantity" title="入库数量" width="14%" min-width="120" sortable />
              <ConfigurableTable field="orderDate" title="入库时间" width="22%" min-width="180" sortable />
              <ConfigurableTable field="status" title="到货状态" width="16%" min-width="140" sortable :filters="STATUS_FILTERS" :filter-method="exactFilter" />
              <ConfigurableTable field="remark" title="备注" width="22%" min-width="180" />
              <ConfigurableTable title="操作" :width="allowDelete ? 110 : 76" class-name="operation-column" header-class-name="operation-column">
                <template #default="{ row }">
                  <t-button size="small" variant="text" theme="danger" v-if="allowDelete" @click="handleDeleteOrder(row)">删除</t-button>
                </template>
              </ConfigurableTable>
            </ConfigurableTTable>
          </div>
          <div class="record-pagination-bar">
            <t-pagination
              v-model:current="orderCurrentPage"
              v-model:page-size="orderPageSize"
              :page-size-options="[{ value: 10, label: '10 条/页' }, { value: 20, label: '20 条/页' }, { value: 50, label: '50 条/页' }]"
              :total="orderList.length"
              :show-jumper="true"
              class="record-pagination"
            />
          </div>
        </t-tab-panel>

        <t-tab-panel value="use" label="使用记录">
          <div class="tab-header">
            <div class="record-heading">
              <div class="record-heading__title">使用记录</div>
              <div class="record-heading__count">共 {{ useList.length }} 条</div>
            </div>
            <t-button theme="primary" size="small" @click="showUseDialog = true">新增使用</t-button>
          </div>
          <div class="record-table-scroll">
            <ConfigurableTTable table-id="upper-punch.use" class="record-table" :data="usePaginated" style="width: 100%">
              <ConfigurableTable title="上冲" width="26%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getUpperPunchName(row.upperPunchId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable field="user" title="使用人" width="16%" min-width="140" sortable />
              <ConfigurableTable field="quantity" title="使用数量" width="14%" min-width="120" sortable />
              <ConfigurableTable field="useDate" title="使用时间" width="22%" min-width="180" sortable />
              <ConfigurableTable field="remark" title="备注" width="22%" min-width="180" />
              <ConfigurableTable title="操作" :width="allowDelete ? 110 : 76" class-name="operation-column" header-class-name="operation-column">
                <template #default="{ row }">
                  <t-button size="small" variant="text" theme="danger" v-if="allowDelete" @click="handleDeleteUse(row)">删除</t-button>
                </template>
              </ConfigurableTable>
            </ConfigurableTTable>
          </div>
          <div class="record-pagination-bar">
            <t-pagination
              v-model:current="useCurrentPage"
              v-model:page-size="usePageSize"
              :page-size-options="[{ value: 10, label: '10 条/页' }, { value: 20, label: '20 条/页' }, { value: 50, label: '50 条/页' }]"
              :total="useList.length"
              :show-jumper="true"
              class="record-pagination"
            />
          </div>
        </t-tab-panel>

        <t-tab-panel value="link" label="线材关联">
          <div class="tab-header">
            <div class="record-heading">
              <div class="record-heading__title">线材关联</div>
              <div class="record-heading__count">共 {{ linkList.length }} 条</div>
            </div>
            <t-button theme="primary" size="small" @click="showLinkDialog = true">新增关联</t-button>
          </div>
          <div class="record-table-scroll">
            <ConfigurableTTable table-id="upper-punch.link" class="record-table" :data="linkPaginated" style="width: 100%">
              <ConfigurableTable title="上冲" width="28%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getUpperPunchName(row.upperPunchId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable field="wireMaterial" title="线材规格" width="30%" min-width="220" sortable />
              <ConfigurableTable field="remark" title="备注" width="27%" min-width="200" />
              <ConfigurableTable title="操作" :width="allowDelete ? 110 : 76" class-name="operation-column" header-class-name="operation-column">
                <template #default="{ row }">
                  <t-button size="small" variant="text" theme="danger" v-if="allowDelete" @click="handleDeleteLink(row)">删除</t-button>
                </template>
              </ConfigurableTable>
            </ConfigurableTTable>
          </div>
          <div class="record-pagination-bar">
            <t-pagination
              v-model:current="linkCurrentPage"
              v-model:page-size="linkPageSize"
              :page-size-options="[{ value: 10, label: '10 条/页' }, { value: 20, label: '20 条/页' }, { value: 50, label: '50 条/页' }]"
              :total="linkList.length"
              :show-jumper="true"
              class="record-pagination"
            />
          </div>
        </t-tab-panel>
      </t-tabs>
    </t-card>

    <!-- 添加/编辑对话框 -->
    <t-dialog attach="body" v-model:visible="dialogVisible" :header="isEdit ? '编辑上冲' : '添加上冲'" width="min(92vw, 500px)">
      <t-form ref="formRef" :data="form" :rules="formRules" :label-width="80" :label-align="'right'">
        <t-form-item label="名称" name="name">
          <t-input v-model="form.name" />
        </t-form-item>
        <t-form-item label="口径" name="diameter">
          <t-input v-model="form.diameter" />
        </t-form-item>
        <t-form-item label="对应线材" name="wireMaterial">
          <t-input v-model="form.wireMaterial" />
        </t-form-item>
        <t-form-item label="安全库存">
          <t-input-number v-model="form.safetyStock" :min="0" />
        </t-form-item>
        <t-form-item label="备注">
          <t-textarea v-model="form.remark" placeholder="选填" :autosize="{ minRows: 2, maxRows: 4 }" />
        </t-form-item>
      </t-form>
      <template #footer>
        <t-button @click="dialogVisible = false">取消</t-button>
        <t-button theme="primary" :loading="submitting" @click="handleSubmit">确定</t-button>
      </template>
    </t-dialog>

    <!-- 入库对话框 -->
    <t-dialog attach="body" v-model:visible="showOrderDialog" header="新增入库" width="min(92vw, 500px)">
      <t-form ref="orderFormRef" :data="orderForm" :rules="orderFormRules" :label-width="80" :label-align="'right'">
        <t-form-item label="上冲">
          <t-select v-model="orderForm.upperPunchId" placeholder="请选择">
            <t-option v-for="item in upperPunchList" :key="item.id" :label="item.name" :value="item.id" />
          </t-select>
        </t-form-item>
        <t-form-item label="数量">
          <t-input-number v-model="orderForm.quantity" :min="1" />
        </t-form-item>
        <t-form-item label="入库时间">
          <t-date-picker v-model="orderForm.orderDate" enable-time-picker value-type="YYYY-MM-DD HH:mm:ss" />
        </t-form-item>
        <t-form-item label="到货状态">
          <t-select v-model="orderForm.status">
            <t-option label="未到货" value="未到货" />
            <t-option label="已到货" value="已到货" />
          </t-select>
        </t-form-item>
        <t-form-item label="备注">
          <t-input v-model="orderForm.remark" />
        </t-form-item>
      </t-form>
      <template #footer>
        <t-button @click="showOrderDialog = false">取消</t-button>
        <t-button theme="primary" :loading="orderSubmitting" @click="handleOrderSubmit">确定</t-button>
      </template>
    </t-dialog>

    <!-- 使用对话框 -->
    <t-dialog attach="body" v-model:visible="showUseDialog" header="新增使用" width="min(92vw, 500px)">
      <t-form ref="useFormRef" :data="useForm" :rules="useFormRules" :label-width="80" :label-align="'right'">
        <t-form-item label="上冲">
          <t-select v-model="useForm.upperPunchId" placeholder="请选择">
            <t-option v-for="item in upperPunchList" :key="item.id" :label="item.name" :value="item.id" />
          </t-select>
        </t-form-item>
        <t-form-item label="使用人">
          <t-input v-model="useForm.user" />
        </t-form-item>
        <t-form-item label="数量">
          <t-input-number v-model="useForm.quantity" :min="1" />
        </t-form-item>
        <t-form-item label="使用时间">
          <t-date-picker v-model="useForm.useDate" enable-time-picker value-type="YYYY-MM-DD HH:mm:ss" />
        </t-form-item>
        <t-form-item label="备注">
          <t-input v-model="useForm.remark" />
        </t-form-item>
      </t-form>
      <template #footer>
        <t-button @click="showUseDialog = false">取消</t-button>
        <t-button theme="primary" :loading="useSubmitting" @click="handleUseSubmit">确定</t-button>
      </template>
    </t-dialog>

    <!-- 关联对话框 -->
    <t-dialog attach="body" v-model:visible="showLinkDialog" header="新增线材关联" width="min(92vw, 500px)">
      <t-form ref="linkFormRef" :data="linkForm" :rules="linkFormRules" :label-width="80" :label-align="'right'">
        <t-form-item label="上冲">
          <t-select v-model="linkForm.upperPunchId" placeholder="请选择">
            <t-option v-for="item in upperPunchList" :key="item.id" :label="item.name" :value="item.id" />
          </t-select>
        </t-form-item>
        <t-form-item label="线材规格">
          <t-input v-model="linkForm.wireMaterial" />
        </t-form-item>
        <t-form-item label="备注">
          <t-input v-model="linkForm.remark" />
        </t-form-item>
      </t-form>
      <template #footer>
        <t-button @click="showLinkDialog = false">取消</t-button>
        <t-button theme="primary" :loading="linkSubmitting" @click="handleLinkSubmit">确定</t-button>
      </template>
    </t-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, inject } from 'vue'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog } from '../utils/dialog'
import { useRouter } from 'vue-router'
import type { FormInstanceFunctions, FormProps } from 'tdesign-vue-next'
import { upperPunchApi, upperPunchOrderApi, upperPunchUseApi, upperPunchLinkApi, stockCalcApi } from '../api'
import { useAllowDelete } from '../composables/useAllowDelete'
import { useHighlight } from '../composables/useHighlight'
import { useSubmitGuard } from '../composables/useSubmitGuard'
import { settleNamedRequests, showBatchErrors, showDetailedError } from '../utils/errorFeedback'
import DataTable from '../components/DataTable.vue'
import FullscreenToggle from '../components/FullscreenToggle.vue'
import { exactFilter, STATUS_FILTERS } from '../utils/tableFilters'

const { allowDelete } = useAllowDelete()
// 全屏状态由 App 全局提供（isFullscreen 仅用于页面容器样式）
const { isFullscreen } = inject<any>('fullscreen')!

function getCurrentDateTime() {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}:${String(d.getSeconds()).padStart(2, '0')}`
}



const activeTab = ref('info')
const upperPunchList = ref<any[]>([])
const tableSearch = ref('')

const router = useRouter()
const askAgent = () => {
  router.push({ path: '/agent', query: { from: '上冲管理', table: '上冲信息表', filter: tableSearch.value, tab: activeTab.value } })
}
const { highlightId } = useHighlight(upperPunchList)
const orderList = ref<any[]>([])
const useList = ref<any[]>([])
const linkList = ref<any[]>([])
const loading = ref(true)

const orderCurrentPage = ref(1)
const orderPageSize = ref(10)
const orderPaginated = computed(() => {
  const start = (orderCurrentPage.value - 1) * orderPageSize.value
  return orderList.value.slice(start, start + orderPageSize.value)
})
const useCurrentPage = ref(1)
const usePageSize = ref(10)
const usePaginated = computed(() => {
  const start = (useCurrentPage.value - 1) * usePageSize.value
  return useList.value.slice(start, start + usePageSize.value)
})
const linkCurrentPage = ref(1)
const linkPageSize = ref(10)
const linkPaginated = computed(() => {
  const start = (linkCurrentPage.value - 1) * linkPageSize.value
  return linkList.value.slice(start, start + linkPageSize.value)
})

// 获取上冲名称
function getUpperPunchName(upperPunchId: string) {
  const punch = upperPunchList.value.find(p => p.id === upperPunchId)
  return punch ? punch.name : upperPunchId
}

const dialogVisible = ref(false)
// 提交防抖 + 加载态：防止网络延迟连点导致多次提交
const { submitting, run: runSubmit } = useSubmitGuard()
const { submitting: orderSubmitting, run: runOrderSubmit } = useSubmitGuard()
const { submitting: useSubmitting, run: runUseSubmit } = useSubmitGuard()
const { submitting: linkSubmitting, run: runLinkSubmit } = useSubmitGuard()
const isEdit = ref(false)
const form = ref({ id: '', name: '', diameter: '', wireMaterial: '', safetyStock: 0, remark: '' })

const showOrderDialog = ref(false)
const orderForm = ref({ upperPunchId: '', quantity: 1, orderDate: getCurrentDateTime(), status: '未到货', remark: '' })

const showUseDialog = ref(false)
const useForm = ref({ upperPunchId: '', user: '', quantity: 1, useDate: getCurrentDateTime(), remark: '' })

const showLinkDialog = ref(false)
const linkForm = ref({ upperPunchId: '', wireMaterial: '', remark: '' })

// 表单引用
const formRef = ref<FormInstanceFunctions>()
const orderFormRef = ref<FormInstanceFunctions>()
const useFormRef = ref<FormInstanceFunctions>()
const linkFormRef = ref<FormInstanceFunctions>()

// 验证规则
const formRules: FormProps['rules'] = {
  name: [{ required: true, message: '请输入名称', trigger: 'blur' }],
}
const orderFormRules: FormProps['rules'] = {
  upperPunchId: [{ required: true, message: '请选择上冲', trigger: 'change' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const useFormRules: FormProps['rules'] = {
  upperPunchId: [{ required: true, message: '请选择上冲', trigger: 'change' }],
  user: [{ required: true, message: '请输入使用人', trigger: 'blur' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const linkFormRules: FormProps['rules'] = {
  upperPunchId: [{ required: true, message: '请选择上冲', trigger: 'change' }],
  wireMaterial: [{ required: true, message: '请输入线材规格', trigger: 'blur' }],
}

onMounted(() => {
  loadData()
})
useSyncRefresh(loadData)

async function loadData() {
  loading.value = true
  try {
    const { values, failures } = await settleNamedRequests([
      { label: '上冲信息', request: upperPunchApi.getAll() },
      { label: '入库记录', request: upperPunchOrderApi.getAll() },
      { label: '使用记录', request: upperPunchUseApi.getAll() },
      { label: '线材关联', request: upperPunchLinkApi.getAll() },
      { label: '库存计算', request: stockCalcApi.calculate('upperPunch') },
    ])
    const [uppers, orders, uses, links, stockData] = values as Array<any[] | undefined>

    if (uppers) {
      const stockMap: Record<string, any> = {}
      stockData?.forEach((item: any) => { stockMap[item.upperPunchId] = item })
      upperPunchList.value = uppers.map((upper: any) => ({
        ...upper,
        currentStock: stockData ? (stockMap[upper.id]?.currentStock ?? '') : '',
        safetyStock: stockMap[upper.id]?.safetyStock ?? upper.safetyStock,
        status: stockData ? (stockMap[upper.id]?.status ?? '') : '',
      }))
    }
    if (orders) {
      orderList.value = orders
      orderCurrentPage.value = 1
    }
    if (uses) {
      useList.value = uses
      useCurrentPage.value = 1
    }
    if (links) {
      linkList.value = links
      linkCurrentPage.value = 1
    }
    showBatchErrors('上冲数据加载', failures)
  } finally {
    loading.value = false
  }
}

function handleAdd() {
  isEdit.value = false
  form.value = { id: '', name: '', diameter: '', wireMaterial: '', safetyStock: 0, remark: '' }
  dialogVisible.value = true
}

function handleEdit(row: any) {
  isEdit.value = true
  form.value = { ...row }
  dialogVisible.value = true
}

async function handleDelete(row: any) {
  try {
    await confirmDialog({ body: '确定删除此上冲？' })
    await upperPunchApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除上冲', error)
    }
  }
}

async function handleSubmit() {
  if (!formRef.value) return
  await runSubmit(async () => {
    const result = await formRef.value!.validate()
    if (result !== true) return
    try {
      if (isEdit.value) {
        await upperPunchApi.update(form.value.id, form.value)
        MessagePlugin.success('更新成功')
      } else {
        await upperPunchApi.add(form.value)
        MessagePlugin.success('添加成功')
      }
      dialogVisible.value = false
      loadData()
    } catch (error) {
      showDetailedError(isEdit.value ? '更新上冲' : '添加上冲', error)
    }
  })
}

async function handleOrderSubmit() {
  if (!orderFormRef.value) return
  await runOrderSubmit(async () => {
    const result = await orderFormRef.value!.validate()
    if (result !== true) return
    try {
      await upperPunchOrderApi.add(orderForm.value)
      MessagePlugin.success('入库记录添加成功')
      showOrderDialog.value = false
      orderForm.value = { upperPunchId: '', quantity: 1, orderDate: '', status: '未到货', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加上冲入库记录', error)
    }
  })
}

async function handleUseSubmit() {
  if (!useFormRef.value) return
  await runUseSubmit(async () => {
    const result = await useFormRef.value!.validate()
    if (result !== true) return
    try {
      await upperPunchUseApi.add(useForm.value)
      MessagePlugin.success('使用记录添加成功')
      showUseDialog.value = false
      useForm.value = { upperPunchId: '', user: '', quantity: 1, useDate: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加上冲使用记录', error)
    }
  })
}

async function handleLinkSubmit() {
  if (!linkFormRef.value) return
  await runLinkSubmit(async () => {
    const result = await linkFormRef.value!.validate()
    if (result !== true) return
    try {
      await upperPunchLinkApi.add(linkForm.value)
      MessagePlugin.success('关联添加成功')
      showLinkDialog.value = false
      linkForm.value = { upperPunchId: '', wireMaterial: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加上冲线材关联', error)
    }
  })
}

async function handleDeleteLink(row: any) {
  try {
    await confirmDialog({ body: '确定删除此关联？' })
    await upperPunchLinkApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除上冲线材关联', error)
    }
  }
}

async function handleDeleteOrder(row: any) {
  try {
    await confirmDialog({ body: '确定删除此入库记录？' })
    await upperPunchOrderApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除入库记录', error)
    }
  }
}

async function handleDeleteUse(row: any) {
  try {
    await confirmDialog({ body: '确定删除此使用记录？' })
    await upperPunchUseApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除使用记录', error)
    }
  }
}
</script>

<style scoped>

.header-right { align-items: center;
  display: flex;
  gap: 8px;
  margin-left: auto;
}

.card-header { display: flex; align-items: center; width: 100%; gap: 16px; }
.card-header-left { display: flex; align-items: center; gap: 8px; font-size: 15px; font-weight: 600; color: var(--td-text-color-primary, #1a1a1a); white-space: nowrap; flex-shrink: 0; }
.card-header-left .t-icon { font-size: 20px; color: var(--td-brand-color, #0052d9); }
.header-search-input { width: 240px; }
</style>