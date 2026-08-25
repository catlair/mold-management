<template>
  <div class="page-container" :class="{ 'is-fullscreen': isFullscreen }">
    <t-card>
      <template #header>
        <div class="card-header">
          <div class="card-header-left">
            <t-icon name="grid-view" />
            <span>牙板管理</span>
          </div>
          <div class="header-right">
            <t-button variant="outline" @click="askAgent">
              <template #icon><t-icon name="chat" /></template>
              问 AI
            </t-button>
            <t-button @click="openPrint">
              <template #icon><t-icon name="print" /></template>
              打印
            </t-button>
            <t-button theme="primary" @click="handleAdd">
              <template #icon><t-icon name="add" /></template>
              添加牙板
            </t-button>
            <t-input v-model="tableSearch" placeholder="筛选当前表格..." clearable class="header-search-input">
              <template #prefix-icon><t-icon name="search" /></template>
            </t-input>
            <FullscreenToggle />
          </div>
        </div>
      </template>

      <t-tabs v-model="activeTab">
        <t-tab-panel value="info" label="牙板信息">
           <DataTable v-model:search="tableSearch" :hide-search="true" table-id="die.info" :data="dieList" :loading="loading" :highlight-id="highlightId">
            <ConfigurableTable field="name" title="名称" width="160" sortable>
              <template #default="{ row }">
                <t-link theme="primary" hover="color" @click="showLinkedScrews(row)">{{ row.name }}</t-link>
              </template>
            </ConfigurableTable>
            <ConfigurableTable field="machineType" title="机型" width="120" sortable :filters="machineTypeFilters" :filter-method="exactFilter" />
            <ConfigurableTable field="wireDiameter" title="线径" width="100" sortable />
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
            <ConfigurableTTable table-id="die.order" class="record-table" :data="orderPaginated" style="width: 100%">
              <ConfigurableTable title="牙板名称" width="32%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getDieName(row.dieId) }}
                </template>
              </ConfigurableTable>
              <ConfigurableTable field="quantity" title="入库数量" width="16%" min-width="120" sortable />
              <ConfigurableTable field="orderDate" title="入库时间" width="24%" min-width="180" sortable />
              <ConfigurableTable field="remark" title="备注" width="28%" min-width="180" />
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
            <ConfigurableTTable table-id="die.use" class="record-table" :data="usePaginated" style="width: 100%">
              <ConfigurableTable title="牙板名称" width="26%" min-width="220" sortable>
                <template #default="{ row }">
                  {{ getDieName(row.dieId) }}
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
            <ConfigurableTTable table-id="die.link" class="record-table" :data="linkPaginated" style="width: 100%">
              <ConfigurableTable title="牙板" width="28%" min-width="220">
                <template #default="{ row }">
                  {{ getDieName(row.dieId) }}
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

    <!-- 添加/编辑对话框 -->
    <t-dialog attach="body" v-model:visible="dialogVisible" :header="isEdit ? '编辑牙板' : '添加牙板'" width="min(92vw, 500px)">
      <t-form ref="formRef" :data="form" :rules="formRules" :label-width="80" :label-align="'right'">
        <t-form-item label="名称" name="name">
          <t-input v-model="form.name" />
        </t-form-item>
        <t-form-item label="机型" name="machineType">
          <t-select
            v-model="form.machineType"
            filterable
            creatable
            placeholder="请选择或输入机型"
            style="width: 100%"
          >
            <t-option v-for="item in machineTypeOptions" :key="item" :label="item" :value="item" />
          </t-select>
        </t-form-item>
        <t-form-item label="线径" name="wireDiameter">
          <t-input v-model="form.wireDiameter" />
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
          :title="duplicateMatch.kind === 'exact' ? '已存在完全相同的牙板' : '发现名称相近的牙板，请核对'"
        >
          <template #default>
            <div class="duplicate-record">
              <strong>{{ getDieName(duplicateMatch.record.id) }}</strong>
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
        <t-form-item label="牙板" name="dieId">
          <t-select v-model="orderForm.dieId" placeholder="请选择牙板" filterable>
            <t-option v-for="item in dieList" :key="item.id" :label="`${item.name} (${item.machineType}, ${item.wireDiameter})`" :value="item.id" />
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
        <t-form-item label="牙板" name="dieId">
          <t-select v-model="useForm.dieId" placeholder="请选择牙板" filterable>
            <t-option v-for="item in dieList" :key="item.id" :label="`${item.name} (${item.machineType}, ${item.wireDiameter})`" :value="item.id" />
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
        <t-form-item label="牙板">
          <t-select v-model="linkForm.dieId" placeholder="请选择牙板" filterable>
            <t-option
              v-for="item in dieList"
              :key="item.id"
              :label="`${item.name} (${item.machineType}${item.wireDiameter ? ' - ' + item.wireDiameter : ''})`"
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

    <!-- 关联螺丝对话框 -->
    <RelatedDataDialog
      v-model="showLinkedScrewsDialog"
      :title="`关联螺丝 · ${linkedDieName}`"
      description="查看当前牙板适用的螺丝规格"
    >
      <ConfigurableTTable table-id="die.linked-screws" :data="linkedScrews" style="width: 100%" :loading="linkedLoading">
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
        该牙板暂无关联螺丝规格
      </div>
    </RelatedDataDialog>

    <PrintSettingsDialog
      v-model="printDialogVisible"
mode="print"
      page-key="die"
      :columns="diePrintColumns"
      @confirm="runPrintAction"
    />
    <PrintArea
      page-key="die"
      :current-page-key="printCurrentPageKey"
      :rows="printRows"
      :title="printTitle"
      :print-time="printTime"
      :settings="printPageSettings"
      :enabled-columns="printEnabledColumns"
      :paginated-pages="printPaginatedPages"
    />
  </div>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, inject } from 'vue'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog } from '../utils/dialog'
import { useRouter } from 'vue-router'
import type { FormInstanceFunctions, FormProps } from 'tdesign-vue-next'
import { dieApi, dieOrderApi, dieUseApi, dieLinkApi, screwSpecApi, stockCalcApi, dieMachineTypeApi } from '../api'
import { useAllowDelete } from '../composables/useAllowDelete'
import { useHighlight } from '../composables/useHighlight'
import { settleNamedRequests, showBatchErrors, showDetailedError } from '../utils/errorFeedback'
import DataTable from '../components/DataTable.vue'
import RelatedDataDialog from '../components/RelatedDataDialog.vue'
import FullscreenToggle from '../components/FullscreenToggle.vue'
import PrintSettingsDialog from '../components/PrintSettingsDialog.vue'
import PrintArea from '../components/PrintArea.vue'
import { diePrintColumns } from '../config/printColumns'
import { usePrint } from '../composables/usePrint'
import { usePrintSettings } from '../composables/usePrintSettings'
import { useSubmitGuard } from '../composables/useSubmitGuard'
import {
  dieUniqueKey,
  duplicateErrorMessage,
  findDieDuplicate,
  isDuplicateError,
} from '../utils/duplicateDetection'
import { exactFilter, buildFilters } from '../utils/tableFilters'
import { sortDies } from '../utils/specNameSort'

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
const printPageSettings = printSettings.byPage.die
const printDialogVisible = ref(false)

function openPrint() {
  if (!dieList.value.length) {
    MessagePlugin.info('暂无数据可打印')
    return
  }
  printDialogVisible.value = true
}

function runPrintAction() {
  print('die', [...dieList.value].sort(sortDies), diePrintColumns, { title: '牙板信息明细表' })
}

function getCurrentDateTime() {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}:${String(d.getSeconds()).padStart(2, '0')}`
}



const activeTab = ref('info')
const dieList = ref<any[]>([])
const tableSearch = ref('')

const router = useRouter()
const askAgent = () => {
  router.push({ path: '/agent', query: { from: '牙板管理', table: '牙板信息表', filter: tableSearch.value, tab: activeTab.value } })
}
const { highlightId } = useHighlight(dieList)
const orderList = ref<any[]>([])
const useList = ref<any[]>([])
const linkList = ref<any[]>([])
const screwSpecList = ref<any[]>([])

const showLinkedScrewsDialog = ref(false)
const linkedScrews = ref<any[]>([])
const linkedDieName = ref('')
const linkedLoading = ref(false)

async function showLinkedScrews(die: any) {
  linkedDieName.value = die.name
  linkedScrews.value = []
  linkedLoading.value = true
  showLinkedScrewsDialog.value = true
  try {
    const links = linkList.value.filter(l => l.dieId === die.id)
    const screwIds = links.map(l => l.screwSpecId)
    linkedScrews.value = screwSpecList.value.filter(s => screwIds.includes(s.id))
  } catch (error) {
    showDetailedError('加载牙板关联螺丝', error)
  } finally {
    linkedLoading.value = false
  }
}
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

const machineTypeOptions = ref<string[]>(['003', '3/16', '1/4', '6R'])

// 筛选选项
const machineTypeFilters = computed(() => buildFilters(dieList.value, 'machineType'))

// 获取牙板完整标识
function getDieName(dieId: string) {
  const die = dieList.value.find(d => d.id === dieId)
  return die ? `${die.name} (${die.machineType}, ${die.wireDiameter})` : dieId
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
const form = ref({ id: '', name: '', machineType: '', wireDiameter: '', safetyStock: 0, remark: '' })
const duplicateMatch = computed(() => {
  if (!form.value.name.trim() || !form.value.machineType.trim() || !form.value.wireDiameter.trim()) return null
  if (isEdit.value && dieUniqueKey(form.value) === originalUniqueKey.value) return null
  return findDieDuplicate(
    form.value,
    dieList.value,
    isEdit.value ? form.value.id : '',
  )
})

const showOrderDialog = ref(false)
const orderForm = ref({ dieId: '', quantity: 1, orderDate: getCurrentDateTime(), remark: '' })

const showUseDialog = ref(false)
const useForm = ref({ dieId: '', user: '', quantity: 1, useDate: getCurrentDateTime(), remark: '' })

const showLinkDialog = ref(false)
const linkForm = ref({ dieId: '', screwSpecId: '', remark: '' })

// 表单引用
const formRef = ref<FormInstanceFunctions>()
const orderFormRef = ref<FormInstanceFunctions>()
const useFormRef = ref<FormInstanceFunctions>()
const linkFormRef = ref<FormInstanceFunctions>()

// 验证规则
const formRules: FormProps['rules'] = {
  name: [{ required: true, message: '请输入名称', trigger: 'blur' }],
  machineType: [{ required: true, message: '请输入机型', trigger: 'blur' }],
  wireDiameter: [{ required: true, message: '请输入线径', trigger: 'blur' }],
}
const orderFormRules: FormProps['rules'] = {
  dieId: [{ required: true, message: '请选择牙板', trigger: 'change' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const useFormRules: FormProps['rules'] = {
  dieId: [{ required: true, message: '请选择牙板', trigger: 'change' }],
  user: [{ required: true, message: '请输入领用人', trigger: 'blur' }],
  quantity: [{ required: true, message: '请输入数量', trigger: 'blur' }],
}
const linkFormRules: FormProps['rules'] = {
  dieId: [{ required: true, message: '请选择牙板', trigger: 'change' }],
  screwSpecId: [{ required: true, message: '请选择螺丝规格', trigger: 'change' }],
}

onMounted(() => {
  loadData()
  loadMachineTypeOptions()
})
useSyncRefresh(loadData)

async function loadMachineTypeOptions() {
  try {
    const options = await dieMachineTypeApi.get()
    if (options.length > 0) machineTypeOptions.value = options
  } catch (error) {
    showDetailedError('加载牙板机型列表', error)
  }
}

async function loadData() {
  loading.value = true
  try {
    const { values, failures } = await settleNamedRequests([
      { label: '牙板信息', request: dieApi.getAll() },
      { label: '入库记录', request: dieOrderApi.getAll() },
      { label: '领用记录', request: dieUseApi.getAll() },
      { label: '螺丝规格关联', request: dieLinkApi.getAll() },
      { label: '螺丝规格信息', request: screwSpecApi.getAll() },
      { label: '库存计算', request: stockCalcApi.calculate('die') },
    ])
    const [dies, orders, uses, links, screwSpecs, stockData] = values as Array<any[] | undefined>

    if (dies) {
      const stockMap: Record<string, any> = {}
      stockData?.forEach((item: any) => { stockMap[item.dieId] = item })
      dieList.value = dies.map((die: any) => ({
        ...die,
        currentStock: stockData ? (stockMap[die.id]?.currentStock ?? '') : '',
        safetyStock: stockMap[die.id]?.safetyStock ?? die.safetyStock,
        status: stockData ? (stockMap[die.id]?.status ?? '') : '',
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
    showBatchErrors('牙板数据加载', failures)
  } finally {
    loading.value = false
  }
}

function handleAdd() {
  isEdit.value = false
  originalUniqueKey.value = ''
  form.value = { id: '', name: '', machineType: '', wireDiameter: '', safetyStock: 0, remark: '' }
  dialogVisible.value = true
}

function handleEdit(row: any) {
  isEdit.value = true
  originalUniqueKey.value = dieUniqueKey(row)
  form.value = { ...row }
  dialogVisible.value = true
}

async function handleDelete(row: any) {
  try {
    await confirmDialog({ body: '确定删除此牙板？' })
    await dieApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除牙板', error)
    }
  }
}

async function handleSubmit() {
  if (!formRef.value || submitting.value) return
  const result = await formRef.value.validate()
  if (result !== true) return
  if (duplicateMatch.value?.kind === 'exact') {
    MessagePlugin.error('已存在完全相同的牙板，请勿重复保存')
    return
  }

  submitting.value = true
  try {
    if (isEdit.value) {
      await dieApi.update(form.value.id, form.value)
      MessagePlugin.success('更新成功')
    } else {
      await dieApi.add(form.value)
      MessagePlugin.success('添加成功')
    }
    dialogVisible.value = false
    await loadData()
  } catch (error) {
    showDetailedError(
      isEdit.value ? '更新牙板' : '添加牙板',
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
      await dieOrderApi.add(orderForm.value)
      MessagePlugin.success('入库记录添加成功')
      showOrderDialog.value = false
      orderForm.value = { dieId: '', quantity: 1, orderDate: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加牙板入库记录', error)
    }
  })
}

async function handleUseSubmit() {
  if (!useFormRef.value) return
  await runUseSubmit(async () => {
    const result = await useFormRef.value!.validate()
    if (result !== true) return
    try {
      await dieUseApi.add(useForm.value)
      MessagePlugin.success('领用记录添加成功')
      showUseDialog.value = false
      useForm.value = { dieId: '', user: '', quantity: 1, useDate: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加牙板领用记录', error)
    }
  })
}

async function handleLinkSubmit() {
  if (!linkFormRef.value) return
  await runLinkSubmit(async () => {
    const result = await linkFormRef.value!.validate()
    if (result !== true) return
    try {
      await dieLinkApi.add(linkForm.value)
      MessagePlugin.success('关联添加成功')
      showLinkDialog.value = false
      linkForm.value = { dieId: '', screwSpecId: '', remark: '' }
      loadData()
    } catch (error) {
      showDetailedError('添加牙板螺丝规格关联', error)
    }
  })
}

async function handleDeleteLink(row: any) {
  try {
    await confirmDialog({ body: '确定删除此关联？' })
    await dieLinkApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除牙板螺丝规格关联', error)
    }
  }
}

async function handleDeleteOrder(row: any) {
  try {
    await confirmDialog({ body: '确定删除此入库记录？' })
    await dieOrderApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除牙板入库记录', error)
    }
  }
}

async function handleDeleteUse(row: any) {
  try {
    await confirmDialog({ body: '确定删除此领用记录？' })
    await dieUseApi.remove(row.id)
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (error !== 'cancel') {
      showDetailedError('删除牙板领用记录', error)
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