<template>
  <div class="page-container" :class="{ 'is-fullscreen': isFullscreen }">
    <t-card>
      <template #header>
        <div class="card-header">
          <div class="card-header-left">
            <t-icon name="tools" />
            <span>冲头管理</span>
          </div>
          <div class="header-right">
            <t-button variant="outline" @click="askAgent">
              <template #icon><t-icon name="chat" /></template>
              问 AI
            </t-button>
            <t-button theme="primary" @click="handleAdd">
              <template #icon><t-icon name="add" /></template>
              添加冲头
            </t-button>
            <t-input v-model="tableSearch" placeholder="筛选当前表格..." clearable class="header-search-input">
              <template #prefix-icon><t-icon name="search" /></template>
            </t-input>
            <FullscreenToggle />
          </div>
        </div>
      </template>

      <t-tabs v-model="activeTab">
        <t-tab-panel value="info" label="冲头信息">
           <DataTable v-model:search="tableSearch" :hide-search="true" table-id="punch.info" :data="punchList" :loading="loading" :highlight-id="highlightId">
            <ConfigurableTable field="name" title="名称" width="160" sortable>
              <template #default="{ row }">
                <t-link theme="primary" hover="color" @click="showLinkedScrews(row)">{{ row.name }}</t-link>
              </template>
            </ConfigurableTable>
            <ConfigurableTable field="spec" title="规格" width="80" sortable />
            <ConfigurableTable field="material" title="材质" width="120" sortable :filters="materialFilters" :filter-method="exactFilter" />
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
            <ConfigurableTTable table-id="punch.order" class="record-table" :data="orderPaginated" style="width: 100%">
              <ConfigurableTable title="冲头" width="26%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getPunchName(row.punchId) }}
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

        <t-tab-panel value="use" label="领用记录">
          <div class="tab-header">
            <div class="record-heading">
              <div class="record-heading__title">领用记录</div>
              <div class="record-heading__count">共 {{ useList.length }} 条</div>
            </div>
            <t-button theme="primary" size="small" @click="showUseDialog = true">新增领用</t-button>
          </div>
          <div class="record-table-scroll">
            <ConfigurableTTable table-id="punch.use" class="record-table" :data="usePaginated" style="width: 100%">
              <ConfigurableTable title="冲头" width="26%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getPunchName(row.punchId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable field="user" title="领用人" width="16%" min-width="140" sortable />
              <ConfigurableTable field="quantity" title="领用数量" width="14%" min-width="120" sortable />
              <ConfigurableTable field="useDate" title="领用时间" width="22%" min-width="180" sortable />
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

        <t-tab-panel value="link" label="螺丝规格关联">
          <div class="tab-header">
            <div class="record-heading">
              <div class="record-heading__title">螺丝规格关联</div>
              <div class="record-heading__count">共 {{ linkList.length }} 条</div>
            </div>
            <t-button theme="primary" size="small" @click="showLinkDialog = true">新增关联</t-button>
          </div>
          <div class="record-table-scroll">
            <ConfigurableTTable table-id="punch.link" class="record-table" :data="linkPaginated" style="width: 100%">
              <ConfigurableTable title="冲头" width="28%" min-width="220">
                <template #default="{ row }">
                  {{ getPunchName(row.punchId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable title="螺丝规格" width="30%" min-width="240">
                <template #default="{ row }">
                  {{ getScrewSpecName(row.screwSpecId) }}
                </template>
              </ConfigurableTable>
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

    <!-- 关联螺丝对话框 -->
    <RelatedDataDialog
      v-model="showLinkedScrewsDialog"
      :title="`关联螺丝 · ${linkedPunchName}`"
      description="查看当前冲头适用的螺丝规格"
    >
      <ConfigurableTTable table-id="punch.linked-screws" :data="linkedScrews" style="width: 100%" :loading="linkedLoading">
        <ConfigurableTable field="name" title="螺丝名称" width="150" sortable />
        <ConfigurableTable field="headType" title="头型" width="100" />
        <ConfigurableTable field="threadType" title="牙型" width="100" />
        <ConfigurableTable field="headSize" title="头/垫片大小" width="120" />
        <ConfigurableTable field="headHeight" title="头高" width="80" />
        <ConfigurableTable field="length" title="长度" width="80" />
        <ConfigurableTable field="threadDiameter" title="牙径" width="80" />
        <ConfigurableTable field="wireMaterial" title="线材" width="80" />
        <ConfigurableTable field="remark" title="备注" min-width="120" />
      </ConfigurableTTable>
      <div v-if="!linkedLoading && linkedScrews.length === 0" class="related-dialog-empty">
        该冲头暂无关联螺丝规格
      </div>
    </RelatedDataDialog>

    <PrintSettingsDialog
      v-model="printDialogVisible"
mode="print"
      page-key="punch"
      :columns="punchPrintColumns"
      @confirm="runPrintAction"
    />
    <PrintArea
      page-key="punch"
      :current-page-key="printCurrentPageKey"
      :rows="printRows"
      :title="printTitle"
      :print-time="printTime"
      :settings="printPageSettings"
      :enabled-columns="printEnabledColumns"
      :paginated-pages="printPaginatedPages"
    />

    <!-- 添加/编辑对话框 -->
    <t-dialog attach="body" v-model:visible="dialogVisible" :header="isEdit ? '编辑冲头' : '添加冲头'" width="min(92vw, 500px)">
      <t-form ref="formRef" :data="form" :rules="formRules" :label-width="80" :label-align="'right'">
        <t-form-item label="名称" name="name">
          <t-input v-model="form.name" />
        </t-form-item>
        <t-form-item label="规格" name="spec">
          <t-select
            v-model="form.spec"
            filterable
            creatable
            placeholder="请选择或输入规格"
            style="width: 100%"
          >
            <t-option v-for="item in specOptions" :key="item" :label="item" :value="item" />
          </t-select>
        </t-form-item>
        <t-form-item label="材质">
          <t-input v-model="form.material" />
        </t-form-item>
        <t-form-item label="安全库存">
          <t-input-number v-model="form.safetyStock" :min="0" />
        </t-form-item>
        <t-form-item label="备注">
          <t-textarea v-model="form.remark" placeholder="选填" :autosize="{ minRows: 2, maxRows: 4 }" />
        </t-form-item>
        <t-alert
          v-if="duplicateMatch"
          class="duplicate-alert"
          :theme="duplicateMatch.kind === 'exact' ? 'error' : 'warning'"
          :close-btn="false"
          :title="duplicateMatch.kind === 'exact' ? '已存在完全相同的冲头' : '发现名称相近的冲头，请核对'"
        >
          <template #default>
            <div class="duplicate-record">
              <strong>{{ getPunchName(duplicateMatch.record.id) }}</strong>
              <span v-if="duplicateMatch.kind === 'similar' && duplicateMatch.differingFields.length">
                差异字段：{{ duplicateMatch.differingFields.join('、') }}
              </span>
            </div>
          </template>
        </t-alert>
      </t-form>
      <template #footer>
        <t-button @click="dialogVisible = false">取消</t-button>
        <t-button theme="primary" :loading="submitting" :disabled="duplicateMatch?.kind === 'exact'" @click="handleSubmit">确定</t-button>
      </template>
    </t-dialog>

    <!-- 入库对话框 -->
    <t-dialog attach="body" v-model:visible="showOrderDialog" header="新增入库" width="min(92vw, 500px)">
      <t-form ref="orderFormRef" :data="orderForm" :rules="orderFormRules" :label-width="80" :label-align="'right'">
        <t-form-item label="冲头" name="punchId">
          <t-select v-model="orderForm.punchId" placeholder="请选择冲头" filterable>
            <t-option v-for="item in punchList" :key="item.id" :label="`${item.name} ${item.spec}${item.material ? ' ' + item.material : ''}`" :value="item.id" />
          </t-select>
        </t-form-item>
        <t-form-item label="数量">
          <t-input-number v-model="orderForm.quantity" :min="1" />
        </t-form-item>
        <t-form-item label="入库时间">
          <t-date-picker v-model="orderForm.orderDate" enable-time-picker value-type="YYYY-MM-DD HH:mm:ss" />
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

    <!-- 领用对话框 -->
    <t-dialog attach="body" v-model:visible="showUseDialog" header="新增领用" width="min(92vw, 500px)">
      <t-form ref="useFormRef" :data="useForm" :rules="useFormRules" :label-width="80" :label-align="'right'">
        <t-form-item label="冲头" name="punchId">
          <t-select v-model="useForm.punchId" placeholder="请选择冲头" filterable>
            <t-option v-for="item in punchList" :key="item.id" :label="`${item.name} ${item.spec}${item.material ? ' ' + item.material : ''}`" :value="item.id" />
          </t-select>
        </t-form-item>
        <t-form-item label="领用人">
          <t-input v-model="useForm.user" />
        </t-form-item>
        <t-form-item label="数量">
          <t-input-number v-model="useForm.quantity" :min="1" />
        </t-form-item>
        <t-form-item label="领用时间">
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
    <t-dialog attach="body" v-model:visible="showLinkDialog" header="新增螺丝规格关联" width="min(92vw, 500px)">
      <t-form ref="linkFormRef" :data="linkForm" :rules="linkFormRules" :label-width="100" :label-align="'right'">
        <t-form-item label="冲头">
          <t-select v-model="linkForm.punchId" placeholder="请选择冲头" filterable>
            <t-option
              v-for="item in punchList"
              :key="item.id"
              :label="`${item.name} ${item.spec}${item.material ? ' ' + item.material : ''}`"
              :value="item.id"
            />
          </t-select>
        </t-form-item>
        <t-form-item label="螺丝规格">
          <t-select v-model="linkForm.screwSpecId" placeholder="请选择螺丝规格" filterable>
            <t-option
              v-for="item in screwSpecList"
              :key="item.id"
              :label="`${item.name}${item.customer ? ' (' + item.customer + ')' : ''}`"
              :value="item.id"
            />
          </t-select>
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
import { punchApi, punchOrderApi, punchUseApi, punchLinkApi, screwSpecApi, stockCalcApi, punchSpecApi } from '../api'
import { useAllowDelete } from '../composables/useAllowDelete'
import { useHighlight } from '../composables/useHighlight'
import { settleNamedRequests, showBatchErrors, showDetailedError } from '../utils/errorFeedback'
import DataTable from '../components/DataTable.vue'
import RelatedDataDialog from '../components/RelatedDataDialog.vue'
import FullscreenToggle from '../components/FullscreenToggle.vue'
import PrintSettingsDialog from '../components/PrintSettingsDialog.vue'
import PrintArea from '../components/PrintArea.vue'
import { punchPrintColumns } from '../config/printColumns'
import { usePrint } from '../composables/usePrint'
import { usePrintSettings } from '../composables/usePrintSettings'
import { exactFilter, STATUS_FILTERS, buildFilters } from '../utils/tableFilters'
import { toFullName } from '../utils/punchName'
import { useSubmitGuard } from '../composables/useSubmitGuard'
import {
  duplicateErrorMessage,
  findPunchDuplicate,
  isDuplicateError,
  punchUniqueKey,
} from '../utils/duplicateDetection'

const { allowDelete } = useAllowDelete()
// 全屏状态由 App 全局提供（isFullscreen 仅用于页面容器样式）
const { isFullscreen } = inject<any>('fullscreen')!

// 打印与导出
const {
  rows: printRows,
  title: printTitle,
  printTime,
  print,
  currentPageKey: printCurrentPageKey,
  paginatedPages: printPaginatedPages,
  enabledColumns: printEnabledColumns,
} = usePrint()
const { settings: printSettings } = usePrintSettings()
const printPageSettings = printSettings.byPage.punch
const printDialogVisible = ref(false)

function runPrintAction() {
  print('punch', punchList.value, punchPrintColumns, { title: '冲头信息明细表' })
}

function getCurrentDateTime() {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}:${String(d.getSeconds()).padStart(2, '0')}`
}



const activeTab = ref('info')
const punchList = ref<any[]>([])
const tableSearch = ref('')

const router = useRouter()
const askAgent = () => {
  router.push({ path: '/agent', query: { from: '冲头管理', table: '冲头信息表', filter: tableSearch.value, tab: activeTab.value } })
}
const { highlightId } = useHighlight(punchList)
const orderList = ref<any[]>([])
const useList = ref<any[]>([])
const linkList = ref<any[]>([])
const screwSpecList = ref<any[]>([])
const loading = ref(true)
// 系统配置的冲头规格（Rust 端 get_punch_specs 存储的预置项）
const configuredSpecs = ref<string[]>(['12*15', '14*15', '18*18'])
// 规格选项 = 系统配置 + 已存在的规格（历史实际使用过的），合并去重
const specOptions = computed(() => {
  const existing = punchList.value.map(p => String(p.spec || '').trim()).filter(Boolean)
  return [...new Set([...configuredSpecs.value, ...existing])]
})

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

// 筛选选项
const materialFilters = computed(() => buildFilters(punchList.value, 'material'))

// 获取冲头完整标识
function getPunchName(punchId: string) {
  const punch = punchList.value.find(p => p.id === punchId)
  if (!punch) return punchId
  const parts = [punch.name, punch.spec]
  if (punch.material) parts.push(punch.material)
  return parts.join(' ')
}

// 获取螺丝规格名称
function getScrewSpecName(screwSpecId: string) {
  const spec = screwSpecList.value.find(s => s.id === screwSpecId)
  return spec ? spec.name : screwSpecId
}

const dialogVisible = ref(false)
const isEdit = ref(false)
const submitting = ref(false)
// 入库/领用/关联提交防抖 + 加载态（主表单用上方 submitting）
const { submitting: orderSubmitting, run: runOrderSubmit } = useSubmitGuard()
const { submitting: useSubmitting, run: runUseSubmit } = useSubmitGuard()
const { submitting: linkSubmitting, run: runLinkSubmit } = useSubmitGuard()
const originalUniqueKey = ref('')
const form = ref({ id: '', name: '', spec: '', material: '', safetyStock: 0, remark: '' })
const normalizedPunchForm = computed(() => {
  const fullName = toFullName(form.value.name)
  return { ...form.value, name: fullName || form.value.name }
})
const duplicateMatch = computed(() => {
  if (!form.value.name.trim() || !form.value.spec.trim()) return null
  if (isEdit.value && punchUniqueKey(normalizedPunchForm.value) === originalUniqueKey.value) return null
  return findPunchDuplicate(
    normalizedPunchForm.value,
    punchList.value,
    isEdit.value ? form.value.id : '',
  )
})

const showLinkedScrewsDialog = ref(false)
const linkedScrews = ref<any[]>([])
const linkedPunchName = ref('')
const linkedLoading = ref(false)

async function showLinkedScrews(punch: any) {
  linkedPunchName.value = punch.name
  linkedScrews.value = []
  linkedLoading.value = true
  showLinkedScrewsDialog.value = true
  try {
    // 找到所有关联该冲头的记录
    const links = linkList.value.filter(l => l.punchId === punch.id)
    // 获取关联的螺丝规格
    const screwIds = links.map(l => l.screwSpecId)
    linkedScrews.value = screwSpecList.value.filter(s => screwIds.includes(s.id))
  } catch (error) {
    showDetailedError('加载冲头关联螺丝', error)
  } finally {
    linkedLoading.value = false
  }
}

const showOrderDialog = ref(false)
const orderForm = ref({ punchId: '', quantity: 1, orderDate: getCurrentDateTime(), remark: '' })

const showUseDialog = ref(false)
const useForm = ref({ punchId: '', user: '', quantity: 1, useDate: getCurrentDateTime(), remark: '' })

const showLinkDialog = ref(false)
const linkForm = ref({ punchId: '', screwSpecId: '', remark: '' })

// 表单引用
const formRef = ref<FormInstanceFunctions>()
const orderFormRef = ref<FormInstanceFunctions>()
const useFormRef = ref<FormInstanceFunctions>()
const linkFormRef = ref<FormInstanceFunctions>()

// 验证规则
const formRules: FormProps['rules'] = {
  name: [{ required: true, message: '请输入名称', trigger: 'blur' }],
  spec: [{ required: true, message: '请输入规格', trigger: 'blur' }],
}
const orderFormRules: FormProps['rules'] = {
  punchId: [{ required: true, message: '请选择冲头', trigger: 'change' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const useFormRules: FormProps['rules'] = {
  punchId: [{ required: true, message: '请选择冲头', trigger: 'change' }],
  user: [{ required: true, message: '请输入领用人', trigger: 'blur' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const linkFormRules: FormProps['rules'] = {
  punchId: [{ required: true, message: '请选择冲头', trigger: 'change' }],
  screwSpecId: [{ required: true, message: '请选择螺丝规格', trigger: 'change' }],
}

onMounted(() => {
  loadData()
  loadSpecOptions()
})
useSyncRefresh(loadData)

async function loadSpecOptions() {
  try {
    const options = await punchSpecApi.get()
    if (options.length > 0) configuredSpecs.value = options
  } catch (error) {
    showDetailedError('加载冲头规格列表', error)
  }
}

async function loadData() {
  loading.value = true
  try {
    const { values, failures } = await settleNamedRequests([
      { label: '冲头信息', request: punchApi.getAll() },
      { label: '入库记录', request: punchOrderApi.getAll() },
      { label: '领用记录', request: punchUseApi.getAll() },
      { label: '螺丝规格关联', request: punchLinkApi.getAll() },
      { label: '螺丝规格信息', request: screwSpecApi.getAll() },
      { label: '库存计算', request: stockCalcApi.calculate('punch') },
    ])
    const [punches, orders, uses, links, screwSpecs, stockData] = values as Array<any[] | undefined>

    if (punches) {
      const stockMap: Record<string, any> = {}
      stockData?.forEach((item: any) => { stockMap[item.punchId] = item })
      punchList.value = punches.map((punch: any) => ({
        ...punch,
        currentStock: stockData ? (stockMap[punch.id]?.currentStock ?? '') : '',
        safetyStock: stockMap[punch.id]?.safetyStock ?? punch.safetyStock,
        status: stockData ? (stockMap[punch.id]?.status ?? '') : '',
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
    if (screwSpecs) screwSpecList.value = screwSpecs
    showBatchErrors('冲头数据加载', failures)
  } finally {
    loading.value = false
  }
}

function handleAdd() {
  isEdit.value = false
  originalUniqueKey.value = ''
  form.value = { id: '', name: '', spec: '', material: '', safetyStock: 0, remark: '' }
  dialogVisible.value = true
}

function handleEdit(row: any) {
  isEdit.value = true
  originalUniqueKey.value = punchUniqueKey(row)
  form.value = { ...row }
  dialogVisible.value = true
}

async function handleDelete(row: any) {
  try {
    await confirmDialog({ body: '确定删除此冲头？' })
    await punchApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除冲头', error)
    }
  }
}

async function handleSubmit() {
  if (!formRef.value || submitting.value) return
  const result = await formRef.value.validate()
  if (result !== true) return
  if (duplicateMatch.value?.kind === 'exact') {
    MessagePlugin.error('已存在完全相同的冲头，请勿重复保存')
    return
  }

  submitting.value = true
  try {
    const payload = normalizedPunchForm.value
    if (isEdit.value) {
      await punchApi.update(form.value.id, payload)
      MessagePlugin.success('更新成功')
    } else {
      await punchApi.add(payload)
      MessagePlugin.success('添加成功')
    }
    dialogVisible.value = false
    await loadData()
  } catch (error) {
    showDetailedError(
      isEdit.value ? '更新冲头' : '添加冲头',
      error,
      isDuplicateError(error) ? duplicateErrorMessage(error) : undefined,
    )
  } finally {
    submitting.value = false
  }
}

async function handleOrderSubmit() {
  if (!orderFormRef.value) return
  await runOrderSubmit(async () => {
    const result = await orderFormRef.value!.validate()
    if (result !== true) return
    try {
      await punchOrderApi.add(orderForm.value)
      MessagePlugin.success('入库记录添加成功')
      showOrderDialog.value = false
      orderForm.value = { punchId: '', quantity: 1, orderDate: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加冲头入库记录', error)
    }
  })
}

async function handleUseSubmit() {
  if (!useFormRef.value) return
  await runUseSubmit(async () => {
    const result = await useFormRef.value!.validate()
    if (result !== true) return
    try {
      await punchUseApi.add(useForm.value)
      MessagePlugin.success('领用记录添加成功')
      showUseDialog.value = false
      useForm.value = { punchId: '', user: '', quantity: 1, useDate: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加冲头领用记录', error)
    }
  })
}

async function handleLinkSubmit() {
  if (!linkFormRef.value) return
  await runLinkSubmit(async () => {
    const result = await linkFormRef.value!.validate()
    if (result !== true) return
    try {
      await punchLinkApi.add(linkForm.value)
      MessagePlugin.success('关联添加成功')
      showLinkDialog.value = false
      linkForm.value = { punchId: '', screwSpecId: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加冲头螺丝规格关联', error)
    }
  })
}

async function handleDeleteLink(row: any) {
  try {
    await confirmDialog({ body: '确定删除此关联？' })
    await punchLinkApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除冲头螺丝规格关联', error)
    }
  }
}

async function handleDeleteOrder(row: any) {
  try {
    await confirmDialog({ body: '确定删除此入库记录？' })
    await punchOrderApi.remove(row.id)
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
    await confirmDialog({ body: '确定删除此领用记录？' })
    await punchUseApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除领用记录', error)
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

.duplicate-alert {
  margin-top: 4px;
}

.duplicate-record {
  display: flex;
  flex-direction: column;
  gap: 4px;
  overflow-wrap: anywhere;
}
.header-search-input { width: 240px; }
</style>