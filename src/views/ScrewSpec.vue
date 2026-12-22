<template>
  <div class="page-container" :class="{ 'is-fullscreen': isFullscreen }">
    <t-card>
      <template #header>
        <div class="card-header">
          <div class="card-header-left">
            <t-icon name="setting" />
            <span>螺丝规格管理</span>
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
              添加规格
            </t-button>
            <t-input v-model="tableSearch" placeholder="筛选当前表格..." clearable class="header-search-input">
              <template #prefix-icon><t-icon name="search" /></template>
            </t-input>
            <FullscreenToggle />
          </div>
        </div>
      </template>

        <DataTable v-model:search="tableSearch" :hide-search="true" table-id="screw-spec.info" :data="tableData" :loading="loading" :highlight-id="highlightId" :custom-match="screwSearchMatch">
        <ConfigurableTable field="name" title="螺丝名称" width="160" sortable />
        <ConfigurableTable field="headType" title="头型" width="120" sortable :filters="headTypeFilters" :filter-method="exactFilter" />
        <ConfigurableTable field="punch" title="冲头" width="120" sortable>
          <template #default="{ row }">
            <span v-if="row.punch === NONE_OPTION">无需冲头</span>
            <t-link v-else-if="row.punch" theme="primary" hover="color" @click="showPunchDialog(row)">{{ row.punch }}</t-link>
            <span v-else class="unselected-text">未选择</span>
          </template>
        </ConfigurableTable>
        <ConfigurableTable field="threadType" title="牙型" width="120" sortable :filters="threadTypeFilters" :filter-method="exactFilter" />
        <ConfigurableTable field="die" title="牙板" width="120" sortable>
          <template #default="{ row }">
            <span v-if="row.die === NONE_OPTION">无需牙板</span>
            <t-link v-else-if="row.die" theme="success" hover="color" @click="showDieDialog(row)">{{ row.die }}</t-link>
            <span v-else class="unselected-text">未选择</span>
          </template>
        </ConfigurableTable>
        <ConfigurableTable field="headSize" title="头/垫片大小" width="140" sortable>
          <template #default="{ row }"><ToleranceDisplay :value="row.headSize" /></template>
        </ConfigurableTable>
        <ConfigurableTable field="headHeight" title="头高" width="100" sortable>
          <template #default="{ row }"><ToleranceDisplay :value="row.headHeight" /></template>
        </ConfigurableTable>
        <ConfigurableTable field="length" title="长度" width="100" sortable>
          <template #default="{ row }"><ToleranceDisplay :value="row.length" /></template>
        </ConfigurableTable>
        <ConfigurableTable field="threadDiameter" title="牙径" width="100" sortable>
          <template #default="{ row }"><ToleranceDisplay :value="row.threadDiameter" /></template>
        </ConfigurableTable>
        <ConfigurableTable field="shankLength" title="光钉长度" width="120" sortable>
          <template #default="{ row }"><ToleranceDisplay :value="row.shankLength" /></template>
        </ConfigurableTable>
        <ConfigurableTable field="wireMaterial" title="线材" width="100" sortable />
        <ConfigurableTable field="plating" title="电镀" width="120" sortable :filters="platingFilters" :filter-method="exactFilter" />
        <ConfigurableTable field="customer" title="客户名" width="120" sortable :filters="customerFilters" :filter-method="exactFilter" />
        <ConfigurableTable field="externalId" title="外部ID" width="120" sortable />
        <ConfigurableTable field="customerInventoryCode" title="客户库存码" width="120" sortable />
        <ConfigurableTable field="remark" title="备注" width="140" />
        <ConfigurableTable title="附件" width="100" align="center">
          <template #default="{ row }">
            <t-button class="attachment-count-button" size="small" :theme="row._attachmentCount ? 'primary' : 'default'" variant="text" @click="openAttachmentPreview(row)">
              <template #icon><t-icon name="file-attachment" /></template>
              {{ row._attachmentCount || 0 }}
            </t-button>
          </template>
        </ConfigurableTable>
        <ConfigurableTable title="操作" :width="allowDelete ? 110 : 76" class-name="operation-column" header-class-name="operation-column">
          <template #default="{ row }">
            <t-button variant="outline" theme="primary" size="small" @click="handleEdit(row)">编辑</t-button>
            <t-button variant="outline" theme="danger" size="small" v-if="allowDelete" @click="handleDelete(row)">删除</t-button>
          </template>
        </ConfigurableTable>
      </DataTable>
      <div v-if="!loading && tableData.length === 0" class="empty-state">
        <t-empty description="暂无数据" />
      </div>
    </t-card>


    <!-- 添加/编辑对话框 -->
    <t-dialog attach="body" v-model:visible="dialogVisible" class="screw-spec-dialog" placement="center" :header="isEdit ? '编辑螺丝规格' : '添加螺丝规格'" width="min(92vw, 960px)">
      <t-form ref="formRef" :data="form" :rules="formRules" layout="vertical">
        <t-row :gutter="[16, 16]">
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="螺丝名称" name="name">
              <SpecInput v-model="form.name" placeholder="如 4.2 X 13" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="螺丝头型">
              <t-select v-model="form.headType" filterable creatable clearable placeholder="选择历史头型或输入新头型" style="width: 100%">
                <t-option v-for="option in headTypeOptions" :key="option.value" :label="option.label" :value="option.value">
                  <span>{{ option.label }}</span>
                  <span class="reuse-count">{{ option.count }} 次</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="冲头" name="punch">
              <t-select v-model="form.punch" placeholder="请选择冲头" filterable creatable multiple :min-collapsed-num="1" style="width: 100%" @change="handleNoneSelection('punch', $event)">
                <t-option label="无需冲头" :value="NONE_OPTION" />
                <t-option v-for="item in punchOptions" :key="item.value" :label="item.label" :value="item.value">
                  <span>{{ item.label }}</span>
                  <span style="float: right; color: #8492a6; font-size: 12px">{{ item.specs }}</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="牙型">
              <t-select v-model="form.threadType" filterable creatable clearable placeholder="选择历史牙型或输入新牙型" style="width: 100%">
                <t-option v-for="option in threadTypeOptions" :key="option.value" :label="option.label" :value="option.value">
                  <span>{{ option.label }}</span>
                  <span class="reuse-count">{{ option.count }} 次</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="牙板" name="die">
              <t-select v-model="form.die" placeholder="请选择牙板" filterable creatable multiple :min-collapsed-num="1" style="width: 100%" @change="handleNoneSelection('die', $event)">
                <t-option label="无需牙板" :value="NONE_OPTION" />
                <t-option v-for="item in dieOptions" :key="item.id" :label="item.label" :value="item.value">
                  <span>{{ item.shortName }}</span>
                  <span v-if="item.specs" style="float: right; color: #8492a6; font-size: 12px">{{ item.specs }}</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="头/垫片大小">
              <SpecInput v-model="form.headSize" virtual-keyboard placeholder="如 9.1~9.3、5.3±0.1" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="头高">
              <SpecInput v-model="form.headHeight" virtual-keyboard placeholder="如 2.3~2.4、2.3±0.1" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="长度">
              <SpecInput v-model="form.length" virtual-keyboard placeholder="如 8±0.5、8-0.5、7.7~8.1" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="牙径">
              <SpecInput v-model="form.threadDiameter" virtual-keyboard placeholder="如 2.5~2.6、4.22-0.18" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="光钉长度">
              <SpecInput v-model="form.shankLength" virtual-keyboard placeholder="如 11、11±0.1" />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="线材">
              <t-select v-model="form.wireMaterial" filterable creatable clearable placeholder="选择历史线材或输入新线材" style="width: 100%">
                <t-option v-for="option in wireMaterialOptions" :key="option.value" :label="option.label" :value="option.value">
                  <span>{{ option.label }}</span>
                  <span class="reuse-count">{{ option.count }} 次</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="电镀">
              <t-select v-model="form.plating" filterable creatable clearable placeholder="选择常用电镀或输入新值" style="width: 100%">
                <t-option v-for="option in platingOptions" :key="option.value" :label="option.label" :value="option.value">
                  <span>{{ option.label }}</span>
                  <span v-if="option.count" class="reuse-count">{{ option.count }} 次</span>
                  <span v-else class="reuse-count">常用</span>
                </t-option>
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="客户名">
              <t-select v-model="form.customer" filterable creatable clearable placeholder="选择历史客户或输入新客户" style="width: 100%">
                <t-option v-for="customer in customerOptions" :key="customer" :label="customer" :value="customer" />
              </t-select>
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="外部ID">
              <!-- 外部ID是原文编码（如 123-45），不走规格格式化，普通输入即可 -->
              <t-input v-model="form.externalId" placeholder="如 A-001" clearable />
            </t-form-item>
          </t-col>
          <t-col :xs="12" :sm="4" :md="4" :lg="3">
            <t-form-item label="客户库存码">
              <!-- 客户库存码是原文编码（如 12-34、10x20），不走规格格式化，普通输入即可 -->
              <t-input v-model="form.customerInventoryCode" placeholder="客户方物料码（选填）" clearable />
            </t-form-item>
          </t-col>
          <t-col :span="12">
            <t-form-item label="备注">
              <t-textarea v-model="form.remark" placeholder="选填" :autosize="{ minRows: 2, maxRows: 4 }" />
            </t-form-item>
          </t-col>
          <t-col :span="12">
            <t-form-item label="附件">
              <div class="form-attachment-panel">
                <div>
                  <span class="form-attachment-icon"><t-icon name="file-attachment" /></span>
                  <div>
                    <strong>{{ isEdit ? `${editingAttachmentCount} 个附件` : '保存后可添加附件' }}</strong>
                    <span>支持多张图片与 PDF，可添加图形标注</span>
                  </div>
                </div>
                <t-button v-if="isEdit" theme="primary" variant="outline" @click="openAttachmentEditor(form)">管理与标注</t-button>
                <t-tag v-else theme="default" variant="light">先保存规格</t-tag>
              </div>
            </t-form-item>
          </t-col>
        </t-row>
      </t-form>
      <template #footer>
        <t-button @click="dialogVisible = false">取消</t-button>
        <t-button theme="primary" :loading="submitting" @click="handleSubmit">确定</t-button>
      </template>
    </t-dialog>

    <!-- 冲头关联弹窗 -->
    <RelatedDataDialog
      v-model="punchDialogVisible"
      title="冲头关联"
      description="查看当前螺丝规格关联的冲头与库存状态"
    >
      <template #summary>
        <div class="related-dialog-summary">
          <span class="summary-item">
            <span class="summary-label">关联数：</span>
            <span class="summary-value">{{ punchDialogItems.length }} 个</span>
          </span>
          <span class="summary-item">
            <span class="summary-label">当前库存合计：</span>
            <span class="summary-value">{{ punchDialogTotalStock }} 件</span>
          </span>
          <span class="summary-item">
            <span class="summary-label">安全库存合计：</span>
            <span class="summary-value">{{ punchDialogTotalSafety }} 件</span>
          </span>
        </div>
      </template>
      <div v-if="punchDialogItems.length === 0" class="related-dialog-empty">
        <div class="empty-icon"><t-icon name="file-add" /></div>
        <div class="empty-title">暂无关联冲头</div>
        <div>该螺丝规格尚未关联任何冲头，可到冲头管理页面添加</div>
      </div>
      <ConfigurableTTable v-else table-id="screw-spec.punch-dialog" :data="punchDialogItems" bordered stripe size="small">
        <ConfigurableTable title="冲头名称" min-width="140">
          <template #default="{ row: r }">{{ r.name }}</template>
        </ConfigurableTable>
        <ConfigurableTable field="spec" title="规格" width="100" />
        <ConfigurableTable field="material" title="材质" width="80" />
        <ConfigurableTable title="当前库存" width="90" align="center">
          <template #default="{ row: r }">{{ r.currentStock ?? '-' }}</template>
        </ConfigurableTable>
        <ConfigurableTable title="安全库存" width="90" align="center">
          <template #default="{ row: r }">{{ r.safetyStock ?? '-' }}</template>
        </ConfigurableTable>
        <ConfigurableTable title="状态" width="90" align="center">
          <template #default="{ row: r }">
            <t-tag v-if="r.status" :theme="r.status === '需入库' ? 'danger' : 'success'" size="small" shape="round" variant="light">{{ r.status }}</t-tag>
            <span v-else>-</span>
          </template>
        </ConfigurableTable>
        <ConfigurableTable title="外显" width="60" align="center">
          <template #default="{ row: item }">
            <t-link :theme="String(item.id) === punchDialogPrimary ? 'default' : 'warning'" @click="setPunchPrimary(item)">
              <t-icon name="browse" />
            </t-link>
          </template>
        </ConfigurableTable>
      </ConfigurableTTable>
    </RelatedDataDialog>

    <!-- 牙板关联弹窗 -->
    <RelatedDataDialog
      v-model="dieDialogVisible"
      title="牙板关联"
      description="查看当前螺丝规格关联的牙板与库存状态"
    >
      <template #summary>
        <div class="related-dialog-summary">
          <span class="summary-item">
            <span class="summary-label">关联数：</span>
            <span class="summary-value">{{ dieDialogItems.length }} 个</span>
          </span>
          <span class="summary-item">
            <span class="summary-label">当前库存合计：</span>
            <span class="summary-value">{{ dieDialogTotalStock }} 件</span>
          </span>
          <span class="summary-item">
            <span class="summary-label">安全库存合计：</span>
            <span class="summary-value">{{ dieDialogTotalSafety }} 件</span>
          </span>
        </div>
      </template>
      <div v-if="dieDialogItems.length === 0" class="related-dialog-empty">
        <div class="empty-icon"><t-icon name="file-add" /></div>
        <div class="empty-title">暂无关联牙板</div>
        <div>该螺丝规格尚未关联任何牙板，可到牙板管理页面添加</div>
      </div>
      <ConfigurableTTable v-else table-id="screw-spec.die-dialog" :data="dieDialogItems" bordered stripe size="small">
        <ConfigurableTable field="name" title="牙板名称" min-width="140" />
        <ConfigurableTable field="machineType" title="机型" width="100" />
        <ConfigurableTable field="wireDiameter" title="线径" width="80" />
        <ConfigurableTable title="当前库存" width="90" align="center">
          <template #default="{ row: r }">{{ r.currentStock ?? '-' }}</template>
        </ConfigurableTable>
        <ConfigurableTable title="安全库存" width="90" align="center">
          <template #default="{ row: r }">{{ r.safetyStock ?? '-' }}</template>
        </ConfigurableTable>
        <ConfigurableTable title="状态" width="90" align="center">
          <template #default="{ row: r }">
            <t-tag v-if="r.status" :theme="r.status === '需入库' ? 'danger' : 'success'" size="small" shape="round" variant="light">{{ r.status }}</t-tag>
            <span v-else>-</span>
          </template>
        </ConfigurableTable>
        <ConfigurableTable title="外显" width="60" align="center">
          <template #default="{ row: item }">
            <t-link :theme="dieDisplayValue(item) === dieDialogPrimary ? 'default' : 'warning'" @click="setDiePrimary(item)">
              <t-icon name="browse" />
            </t-link>
          </template>
        </ConfigurableTable>
      </ConfigurableTTable>
    </RelatedDataDialog>

    <ScrewAttachmentWorkspace
      v-model="attachmentWorkspaceVisible"
      :screw-spec-id="attachmentWorkspaceRow.id || ''"
      :screw-name="attachmentWorkspaceRow.name || ''"
      :mode="attachmentWorkspaceMode"
      @changed="handleAttachmentChanged"
    />

    <PrintSettingsDialog
      v-model="printDialogVisible"
mode="print"
      page-key="screwSpec"
      :columns="screwSpecPrintColumns"
      :groupable="true"
      @confirm="runPrintAction"
    />
    <PrintArea
      page-key="screwSpec"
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
import type { FormInstanceFunctions } from 'tdesign-vue-next'
import { screwSpecApi, screwAttachmentApi, punchApi, dieApi, punchLinkApi, dieLinkApi, stockCalcApi } from '../api'
import { useAllowDelete } from '../composables/useAllowDelete'
import { useHighlight } from '../composables/useHighlight'
import { settleNamedRequests, showBatchErrors, showDetailedError } from '../utils/errorFeedback'
import FullscreenToggle from '../components/FullscreenToggle.vue'
import DataTable from '../components/DataTable.vue'
import ConfigurableTTable from '../components/ConfigurableTTable.vue'
import SpecInput from '../components/SpecInput.vue'
import ToleranceDisplay from '../components/ToleranceDisplay.vue'
import RelatedDataDialog from '../components/RelatedDataDialog.vue'
import ScrewAttachmentWorkspace from '../components/ScrewAttachmentWorkspace.vue'
import PrintSettingsDialog from '../components/PrintSettingsDialog.vue'
import PrintArea from '../components/PrintArea.vue'
import { screwSpecPrintColumns } from '../config/printColumns'
import { usePrint } from '../composables/usePrint'
import { usePrintSettings } from '../composables/usePrintSettings'
import { toFullName, matchPunchNames, punchNameContains } from '../utils/punchName'
import { parseSpecText } from '../utils/specNormalize'
import { sortScrewSpecs } from '../utils/specNameSort'
import { exactFilter, buildFilters } from '../utils/tableFilters'
import { useSubmitGuard } from '../composables/useSubmitGuard'

const { allowDelete } = useAllowDelete()
// 全屏状态由 App 全局提供（isFullscreen 仅用于页面容器样式）
const { isFullscreen } = inject<any>('fullscreen')!



const tableData = ref<any[]>([])
const tableSearch = ref('')

const router = useRouter()
const askAgent = () => {
  router.push({ path: '/agent', query: { from: '螺丝规格管理', table: '螺丝规格表', filter: tableSearch.value } })
}
const { highlightId } = useHighlight(tableData)
const punchList = ref<any[]>([])
const dieList = ref<any[]>([])
const dialogVisible = ref(false)
const isEdit = ref(false)
const loading = ref(true)
const attachmentCounts = ref<Record<string, number>>({})
const attachmentWorkspaceVisible = ref(false)
const attachmentWorkspaceMode = ref<'preview' | 'edit'>('preview')
const attachmentWorkspaceRow = ref<any>({})
const editingAttachmentCount = computed(() => attachmentCounts.value[form.value.id] || 0)

// 冲头关联弹窗
const punchDialogVisible = ref(false)
const punchDialogItems = ref<any[]>([])
const punchDialogPrimary = ref('')
const punchDialogRow = ref<any>({})
const punchDialogTotalStock = computed(() =>
  punchDialogItems.value.reduce((sum, r) => sum + Number(r?.currentStock ?? 0), 0)
)
const punchDialogTotalSafety = computed(() =>
  punchDialogItems.value.reduce((sum, r) => sum + Number(r?.safetyStock ?? 0), 0)
)

// 牙板关联弹窗
const dieDialogVisible = ref(false)
const dieDialogItems = ref<any[]>([])
const dieDialogPrimary = ref('')
const dieDialogRow = ref<any>({})
const dieDialogTotalStock = computed(() =>
  dieDialogItems.value.reduce((sum, r) => sum + Number(r?.currentStock ?? 0), 0)
)
const dieDialogTotalSafety = computed(() =>
  dieDialogItems.value.reduce((sum, r) => sum + Number(r?.safetyStock ?? 0), 0)
)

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
const { settings: printSettings, getPageSettings } = usePrintSettings()
const printPageSettings = printSettings.byPage.screwSpec
const printDialogVisible = ref(false)

function openPrint() {
  if (!tableData.value.length) {
    MessagePlugin.info('暂无数据可打印')
    return
  }
  printDialogVisible.value = true
}

function runPrintAction() {
  const groupMode = getPageSettings('screwSpec').groupMode
  print('screwSpec', [...tableData.value].sort(sortScrewSpecs), screwSpecPrintColumns, {
    title: '螺丝规格明细表',
    ...(groupMode === 'customer' ? { groupBy: (row: any) => row.customer } : {}),
  })
}

onMounted(() => {
  loadData()
})
useSyncRefresh(loadData)

const formRef = ref<FormInstanceFunctions>()
const formRules = { name: [{ required: true, message: '请输入螺丝名称', trigger: 'blur' }] }
const NONE_OPTION = '无'
// 提交防抖 + 加载态：防止网络延迟连点导致多次提交
const { submitting, run: runSubmit } = useSubmitGuard()

/** 「无」与具体冲头/牙板互斥：最后选中无则只保留无，选择具体项则自动移除无。 */
function handleNoneSelection(field: 'punch' | 'die', value: unknown) {
  const values = Array.isArray(value) ? value.map(String) : []
  const lastSelected = values[values.length - 1]
  form.value[field] = lastSelected === NONE_OPTION
    ? [NONE_OPTION]
    : values.filter(item => item !== NONE_OPTION)
}

// 同名冲头计数：同名且存在多个规格时，选项需按「名称+规格」区分（某些时刻只能用某一种规格）。
const punchNameCount = computed(() => {
  const counts: Record<string, number> = {}
  for (const p of punchList.value) {
    const name = p.name || ''
    if (name) counts[name] = (counts[name] || 0) + 1
  }
  return counts
})

// 冲头选项值：同名冲头（>1 个）用「名称+规格」区分；唯一名用纯名称。
// 关联表只存冲头 ID，选项 value 与 ID 一一映射，不依赖历史名称。
function punchOptionValue(name: string, spec: string): string {
  return (punchNameCount.value[name] || 0) > 1 ? [name, spec].filter(Boolean).join(' ') : name
}

// 冲头选项：螺丝规格中始终使用信息表的完整名称；同名冲头按规格拆成独立选项。
const punchOptions = computed(() => {
  const seen = new Set<string>()
  const options: { name: string; value: string; label: string; specs: string }[] = []
  for (const p of punchList.value) {
    const name = p.name || ''
    if (!name) continue
    const value = punchOptionValue(name, p.spec || '')
    if (seen.has(value)) continue
    seen.add(value)
    options.push({
      name,
      // value 保持唯一（同名冲头带规格）用于回显/保存；label 始终为纯名称，规格由右侧小字标注。
      value,
      label: name,
      specs: `${p.spec || ''}${p.material ? '(' + p.material + ')' : ''}`,
    })
  }
  return options
})

// 牙板选项（按名称+机型+线径组合区分）
const dieOptions = computed(() => {
  return dieList.value.filter(d => d.name).map(d => {
    const display = [d.name, d.machineType, d.wireDiameter].filter(Boolean).join(' ')
    const specs = [d.machineType, d.wireDiameter].filter(Boolean).join(' ')
    return { id: d.id, name: display, label: display, value: display, shortName: d.name, specs }
  })
})

interface ReuseOption { value: string; label: string; count: number }

/** 从现有记录生成复用选项：去首尾空格、按使用次数降序，再按名称排序。 */
function buildReuseOptions(field: string, presets: string[] = []): ReuseOption[] {
  const counts = new Map<string, number>()
  for (const row of tableData.value) {
    const value = String(row?.[field] ?? '').trim()
    if (value) counts.set(value, (counts.get(value) || 0) + 1)
  }
  for (const preset of presets) {
    const value = preset.trim()
    if (value && !counts.has(value)) counts.set(value, 0)
  }
  return [...counts.entries()]
    .map(([value, count]) => ({ value, label: value, count }))
    .sort((a, b) => b.count - a.count || a.label.localeCompare(b.label, 'zh-CN'))
}

const COMMON_PLATING_OPTIONS = ['无', '白锌', '彩锌', '蓝白锌', '黑锌', '镀镍', '镀铜', '发黑', '达克罗']
const headTypeOptions = computed(() => buildReuseOptions('headType'))
const threadTypeOptions = computed(() => buildReuseOptions('threadType'))
const wireMaterialOptions = computed(() => buildReuseOptions('wireMaterial'))
const platingOptions = computed(() => buildReuseOptions('plating', COMMON_PLATING_OPTIONS))

const headTypeFilters = computed(() => buildFilters(tableData.value, 'headType'))
const threadTypeFilters = computed(() => buildFilters(tableData.value, 'threadType'))
// 历史客户名（去重，供选择）
const customerOptions = computed(() => [...new Set(tableData.value.map(item => item.customer).filter((value): value is string => !!value && value.trim() !== ''))])
const platingFilters = computed(() => buildFilters(tableData.value, 'plating'))
// 客户名筛选（与头型/牙型/电镀一致：列头下拉精确筛选）
const customerFilters = computed(() => buildFilters(tableData.value, 'customer'))

const form = ref<any>({
  id: '', customer: '', externalId: '', customerInventoryCode: '', name: '', headType: '',
  punch: [], threadType: '', die: [], headSize: '', headHeight: '',
  length: '', threadDiameter: '', shankLength: '', wireMaterial: '', plating: '', remark: ''
})

// 解析关联表：保留具体的记录 ID，同时解析出完整名称用于显示
function resolveLinks(linkIdField: string, links: any[], infoList: any[]): Record<string, { ids: string[], names: string[] }> {
  const map: Record<string, { ids: string[], names: string[] }> = {}
  for (const link of links) {
    const specId = link.screwSpecId
    const itemId = link[linkIdField]
    if (!specId || !itemId) continue
    if (!map[specId]) map[specId] = { ids: [], names: [] }
    if (!map[specId].ids.includes(itemId)) {
      map[specId].ids.push(itemId)
      const info = infoList.find((i: any) => i.id === itemId)
      const rawName = info ? info.name : itemId
      map[specId].names.push(rawName)
    }
  }
  return map
}

function dieDisplayValue(item: any): string {
  return [item?.name, item?.machineType, item?.wireDiameter].filter(Boolean).join(' ')
}

function resolvePrimaryDie(primaryValue: unknown, linkedIds: string[], infoList: any[]): { name: string; display: string } {
  const primary = String(primaryValue ?? '').trim()
  if (!primary) return { name: '', display: '' }
  const linkedSet = new Set(linkedIds)
  const candidates = infoList.filter((item: any) => linkedSet.has(item.id))
  const matched = candidates.find((item: any) => dieDisplayValue(item) === primary || item.name === primary)
  return matched
    ? { name: String(matched.name || ''), display: dieDisplayValue(matched) }
    : { name: primary, display: primary }
}

function findIdsByNames(names: string[], infoList: any[], isDie = false): string[] {
  const ids: string[] = []
  const seen = new Set<string>()
  for (const n of names) {
    for (const item of infoList) {
      if (isDie) {
        // 牙板按 名称+机型+线径 组合匹配
        const display = dieDisplayValue(item)
        if ((display === n || item.name === n) && !seen.has(item.id)) {
          ids.push(item.id)
          seen.add(item.id)
        }
      } else {
        // 冲头：优先精确匹配「名称+规格」（同名不同规格可区分），回退纯名称匹配。
        const display = [item.name, item.spec].filter(Boolean).join(' ')
        if ((matchPunchNames(n, display) || matchPunchNames(n, item.name)) && !seen.has(item.id)) {
          ids.push(item.id)
          seen.add(item.id)
        }
      }
    }
  }
  return ids
}

async function loadData() {
  loading.value = true
  try {
    const { values, failures } = await settleNamedRequests([
      { label: '螺丝规格信息', request: screwSpecApi.getAll() },
      { label: '冲头信息', request: punchApi.getAll() },
      { label: '牙板信息', request: dieApi.getAll() },
      { label: '冲头关联', request: punchLinkApi.getAll() },
      { label: '牙板关联', request: dieLinkApi.getAll() },
      { label: '附件数量', request: screwAttachmentApi.counts() },
    ])
    const [screws, punches, dies, punchLinks, dieLinks, counts] = values as [
      any[] | undefined,
      any[] | undefined,
      any[] | undefined,
      any[] | undefined,
      any[] | undefined,
      Record<string, number> | undefined,
    ]
    const availablePunches = punches || punchList.value
    const availableDies = dies || dieList.value
    const punchMap = punchLinks ? resolveLinks('punchId', punchLinks, availablePunches) : {}
    const dieMap = dieLinks ? resolveLinks('dieId', dieLinks, availableDies) : {}
    // 冲头关联详情（含规格/外显标记）：表格冲头列 = 全称 + 全部 + 规格（唯一真源 = 关联表）。
    const punchRelMap: Record<string, { id: string; name: string; spec: string; isPrimary: boolean }[]> = {}
    if (punchLinks) {
      for (const link of punchLinks) {
        if (!link.screwSpecId || !link.punchId) continue
        const info = availablePunches.find((p: any) => p.id === link.punchId)
        if (!info) continue
        // 本地 SQLite 的 isPrimary 是 TEXT（"true"/"false"），云端是 boolean。
        // 必须用字符串精确判断，避免 `!!"false" === true` 把非外显也当成外显。
        const isPrimary = String(link.isPrimary) === 'true'
        ;(punchRelMap[link.screwSpecId] ??= []).push({
          id: String(link.punchId),
          name: String(info.name ?? ''),
          spec: String(info.spec ?? ''),
          isPrimary,
        })
      }
    }
    const availableCounts = counts || {}

    if (screws) {
      tableData.value = screws.map((screw: any) => {
        const dieIds = dieMap[screw.id]?.ids || []
        const primaryDie = resolvePrimaryDie(screw.die, dieIds, availableDies)
        const punchItems = punchRelMap[screw.id] || []
        const punchPrimary = punchItems.find((it: any) => it.isPrimary) || punchItems[0]
        return {
          ...screw,
          // 表格冲头列 = 全称 + 全部关联冲头 + 规格（真源 = 关联表）；
          // 主表 punch 列退役，仅保留「无=无需冲头 / 空=未选择」语义。
          punch: punchItems.length
            ? punchItems.map((it: any) => [it.name, it.spec].filter(Boolean).join(' ')).join('、')
            : String(screw.punch ?? '').trim() === '无'
              ? NONE_OPTION
              : '',
          // 页面统一显示「牙板名称 + 机型 + 线径」，兼容历史仅存纯名称的主显值。
          die: primaryDie.display,
          _punchIds: punchMap[screw.id]?.ids || [],
          // 回显值 = 选项 value（同名冲头带规格，唯一名纯名称），与 punchOptions 一致。
          _punchNames: [...new Set((punchRelMap[screw.id] || []).map(it => punchOptionValue(it.name, it.spec)))],
          // 打印/弹窗专用：外显冲头（isPrimary 优先，未设取第一个）。
          _punchPrimaryName: punchPrimary?.name || '',
          _punchPrimaryId: punchPrimary?.id || '',
          _dieIds: dieIds,
          _dieNames: dieMap[screw.id]?.names || [],
          // 打印专用：仅保留当前主显牙板的纯名称，不含机型/线径。
          _diePrimaryName: primaryDie.name,
          _attachmentCount: availableCounts[screw.id] || 0,
        }
      })
    }
    if (counts) attachmentCounts.value = counts
    if (punches) punchList.value = punches
    if (dies) dieList.value = dies
    showBatchErrors('螺丝规格数据加载', failures)
  } finally {
    loading.value = false
  }
}

// ====== 冲头关联弹窗 ======
function showPunchDialog(row: any) {
  if (!row?.punch || row.punch === NONE_OPTION) return
  punchDialogRow.value = row
  punchDialogPrimary.value = row._punchPrimaryId || ''
  const ids = row._punchIds || []
  const items = ids.map((id: string) => punchList.value.find(p => p.id === id)).filter(Boolean).map((p: any) => ({ ...p }))
  stockCalcApi.calculate('punch').then((sd: any[]) => {
    for (const item of items) {
      const match = sd.find((s: any) => s.punchId === item.id)
      if (match) { item.currentStock = match.currentStock; item.safetyStock = match.safetyStock; item.status = match.status }
    }
    punchDialogItems.value = [...items]
  }).catch(() => { punchDialogItems.value = items })
  punchDialogVisible.value = true
}

async function setPunchPrimary(item: any) {
  if (String(item.id) === punchDialogPrimary.value) return
  try {
    const row = punchDialogRow.value
    // 真源 = 关联表：isPrimary 标记外显；主表 punch 列退役，不再写入冲头名。
    const allLinks = await punchLinkApi.getAll()
    const rels = allLinks.filter((l: any) => l.screwSpecId === row.id)
    for (const rel of rels) {
      const isPrimary = String(rel.punchId) === String(item.id)
      if (String(rel.isPrimary) !== String(isPrimary)) {
        await punchLinkApi.update(rel.id, { isPrimary })
      }
    }
    punchDialogVisible.value = false
    loadData()
    MessagePlugin.success('外显冲头已设置')
  } catch (error) {
    showDetailedError('设置螺丝规格外显冲头', error)
  }
}

// ====== 牙板关联弹窗 ======
function showDieDialog(row: any) {
  if (!row?.die || row.die === NONE_OPTION) return
  dieDialogRow.value = row
  dieDialogPrimary.value = row.die || ''
  const ids = row._dieIds || []
  const items = ids.map((id: string) => dieList.value.find(d => d.id === id)).filter(Boolean).map((d: any) => ({ ...d }))
  stockCalcApi.calculate('die').then((sd: any[]) => {
    for (const item of items) {
      const match = sd.find((s: any) => s.dieId === item.id)
      if (match) { item.currentStock = match.currentStock; item.safetyStock = match.safetyStock; item.status = match.status }
    }
    dieDialogItems.value = [...items]
  }).catch(() => { dieDialogItems.value = items })
  dieDialogVisible.value = true
}

async function setDiePrimary(item: any) {
  const display = dieDisplayValue(item)
  if (display === dieDialogPrimary.value) return
  try {
    const row = dieDialogRow.value
    // 方案A：关联表用 isPrimary 标记外显；同时主表 die 写该牙板 display（兼容旧读取逻辑）。
    const allLinks = await dieLinkApi.getAll()
    const rels = allLinks.filter((l: any) => l.screwSpecId === row.id)
    for (const rel of rels) {
      const isPrimary = String(rel.dieId) === String(item.id)
      if (String(rel.isPrimary) !== String(isPrimary)) {
        await dieLinkApi.update(rel.id, { isPrimary })
      }
    }
    await screwSpecApi.update(row.id, { die: display })
    dieDialogVisible.value = false
    loadData()
    MessagePlugin.success('外显牙板已设置')
  } catch (error) {
    showDetailedError('设置螺丝规格外显牙板', error)
  }
}

// ====== 附件 ======
function openAttachmentPreview(row: any) {
  attachmentWorkspaceRow.value = row
  attachmentWorkspaceMode.value = 'preview'
  attachmentWorkspaceVisible.value = true
}

function openAttachmentEditor(row: any) {
  attachmentWorkspaceRow.value = row
  attachmentWorkspaceMode.value = 'edit'
  attachmentWorkspaceVisible.value = true
}

function handleAttachmentChanged(count: number) {
  const id = attachmentWorkspaceRow.value.id
  if (!id) return
  attachmentCounts.value[id] = count
  attachmentWorkspaceRow.value._attachmentCount = count
  const row = tableData.value.find(item => item.id === id)
  if (row) row._attachmentCount = count
}

// ====== CRUD ======
function handleAdd() {
  isEdit.value = false
  form.value = {
    id: '', customer: '', externalId: '', customerInventoryCode: '', name: '', headType: '',
    punch: [], threadType: '', die: [], headSize: '', headHeight: '',
    length: '', threadDiameter: '', shankLength: '', wireMaterial: '', plating: '', remark: ''
  }
  dialogVisible.value = true
}

function handleEdit(row: any) {
  isEdit.value = true
  const punchNames = [...(row._punchNames || [])]
  const dieNames = [...(row._dieNames || [])]
  form.value = {
    ...row,
    punch: row.punch === NONE_OPTION ? [NONE_OPTION] : punchNames,
    die: row.die === NONE_OPTION ? [NONE_OPTION] : dieNames,
  }
  dialogVisible.value = true
}

async function handleDelete(row: any) {
  try {
    await confirmDialog({ body: '确定删除此规格？', header: '提示' })
    await screwSpecApi.remove(row.id)
    // 清理关联表
    const [pl, dl] = await Promise.all([punchLinkApi.getAll(), dieLinkApi.getAll()])
    for (const l of pl) { if (l.screwSpecId === row.id) await punchLinkApi.remove(l.id) }
    for (const l of dl) { if (l.screwSpecId === row.id) await dieLinkApi.remove(l.id) }
    MessagePlugin.success('删除成功')
    loadData()
  } catch (error) {
    if (!(error instanceof Error && error.message === 'cancel')) showDetailedError('删除螺丝规格及关联', error)
  }
}

// 差异同步关联表：只删除已取消的关联、只新增缺少的关联。
// 原实现每次都「全删再全建」，即使冲头没变也会产生冲头删除/新增日志。
async function syncLinks(screwSpecId: string, itemIdField: string, names: string[], linkApi: any, infoList: any[], isDie = false) {
  const allLinks = await linkApi.getAll()
  const existingLinks = allLinks.filter((link: any) => link.screwSpecId === screwSpecId)
  const targetIds = [...new Set(findIdsByNames(names, infoList, isDie))]
  const targetSet = new Set(targetIds)
  const retainedIds = new Set<string>()

  for (const link of existingLinks) {
    const itemId = String(link[itemIdField] || '')
    // 删除已取消关联；历史重复关联只保留第一条。
    if (!targetSet.has(itemId) || retainedIds.has(itemId)) {
      await linkApi.remove(link.id)
    } else {
      retainedIds.add(itemId)
    }
  }

  for (const itemId of targetIds) {
    if (!retainedIds.has(itemId)) {
      await linkApi.add({ [itemIdField]: itemId, screwSpecId })
    }
  }
}

// ====== 重复规格判断（命中任一规则即提示，用户可强制保存）======
// 搜索补充匹配：冲头列（含 _punchNames 关联名单）按简写↔全写兼容命中（40p 命中 JMP M40）
function screwSearchMatch(row: Record<string, unknown>, nkw: string): boolean {
  const names = [String(row?.punch ?? ''), ...((row?._punchNames as string[] | undefined) ?? [])]
  return names.some((n) => n && punchNameContains(n, nkw))
}

// 规则 A：名称 + 头型 + 牙型 三个字段全部一致（至少一个非空，避免空记录误报）
// 规则 B：外部ID + 客户 全部一致且均非空（留空不算）
function specFieldKey(value: unknown): string {
  if (value === undefined || value === null) return ''
  return parseSpecText(String(value)).key
}

function duplicateReason(a: Record<string, any>, b: Record<string, any>): string {
  // 客户不一致 → 视为独立规格，不算重复
  const customerA = specFieldKey(a.customer)
  const customerB = specFieldKey(b.customer)
  if (customerA !== customerB) return ''

  // 外部 ID 都非空且不同 → 不同产品（如 V 1 / N 1 / D 932），不算重复
  const extA = specFieldKey(a.externalId)
  const extB = specFieldKey(b.externalId)
  if (extA && extB && extA !== extB) return ''

  const nameA = specFieldKey(a.name)
  const nameB = specFieldKey(b.name)
  const headA = specFieldKey(a.headType)
  const headB = specFieldKey(b.headType)
  const threadA = specFieldKey(a.threadType)
  const threadB = specFieldKey(b.threadType)
  if ((nameA || headA || threadA) && nameA === nameB && headA === headB && threadA === threadB) {
    return `名称、头型、牙型相同：${b.name || '-'} / ${b.headType || '-'} / ${b.threadType || '-'}（客户：${b.customer || '-'}${extA && extB ? `，外部ID：${b.externalId}` : ''}）`
  }

  // 外部ID + 客户 相同（externalId 至少一方非空时）
  if (extA && extB && customerA && customerB && extA === extB) {
    return `外部ID、客户相同：${b.externalId} / ${b.customer}`
  }

  return ''
}

function buildDuplicateReport(): string[] {
  const lines: string[] = []
  const editingId = isEdit.value ? form.value.id : ''
  for (const row of tableData.value) {
    if (row.id === editingId) continue
    const reason = duplicateReason(form.value, row)
    if (reason) lines.push(`• ${reason}`)
  }
  return lines
}

async function handleSubmit() {
  if (!formRef.value) return
  await runSubmit(async () => {
    const valid = await formRef.value!.validate()
    if (valid !== true) return
    try {
      // 重复规格确认：程序只提示，由用户决定是否新增（可强制保存）
      const duplicateReport = buildDuplicateReport()
      if (duplicateReport.length) {
        try {
          await confirmDialog({
            body: `检测到与现有记录相同：\n\n${duplicateReport.join('\n')}\n\n` +
              '如果这是不同客户或不同要求的独立规格，请点「仍要保存」继续；\n' +
              '如果重复了，请点「返回修改」。',
            header: '重复规格确认',
            confirmText: '仍要保存',
            cancelText: '返回修改',
          })
        } catch {
          return // 用户选择返回修改或直接关闭
        }
      }

      const selectedPunchNames: string[] = Array.isArray(form.value.punch) ? form.value.punch : []
      const selectedDieNames: string[] = Array.isArray(form.value.die) ? form.value.die : []
      const punchIsNone = selectedPunchNames.includes(NONE_OPTION)
      const dieIsNone = selectedDieNames.includes(NONE_OPTION)
      // 关联表不为「无」创建关联；主表仍把「无」作为实际业务值保存。
      const punchNames = selectedPunchNames
        .filter((name: string) => name !== NONE_OPTION)
        .map((name: string) => toFullName(name) || name)
      const dieNames = selectedDieNames.filter((name: string) => name !== NONE_OPTION)
      // 主表只提交真实业务字段；排除以 _ 开头的前端内部辅助字段，
      // 避免 _punchNames/_dieNames/_punchIds 等被后端日志误判为字段变更。
      const businessFields = Object.fromEntries(
        Object.entries(form.value).filter(([key]) => !key.startsWith('_')),
      )
      const payload = {
        ...businessFields,
        // 主表 punch 列退役：只保留「无=无需冲头 / 空=未选择」，冲头源在关联表。
        punch: punchIsNone ? NONE_OPTION : '',
        die: dieIsNone ? NONE_OPTION : (dieNames[0] || '')
      }
      let specId: string
      if (isEdit.value) {
        await screwSpecApi.update(form.value.id, payload)
        specId = form.value.id
      } else {
        const result = await screwSpecApi.add(payload)
        specId = result.id
      }
      // 同步关联表（用信息表的 ID）
      await syncLinks(specId, 'punchId', punchNames, punchLinkApi, punchList.value)
      await syncLinks(specId, 'dieId', dieNames, dieLinkApi, dieList.value, true)
      dialogVisible.value = false
      loadData()
      MessagePlugin.success(isEdit.value ? '规格已更新' : '规格已添加')
    } catch (error) {
      showDetailedError(isEdit.value ? '更新螺丝规格及关联' : '添加螺丝规格及关联', error)
    }
  })
}
</script>

<style scoped>
.page-container.is-fullscreen { position: fixed; top: 0; left: 0; width: 100vw; height: 100vh; z-index: 2000; background: #fff; padding: 0; overflow: visible; }
.page-container.is-fullscreen .t-card { height: 100%; display: flex; flex-direction: column; margin: 0; border: none; border-radius: 0; box-shadow: none; }
.page-container.is-fullscreen .t-card__header { display: none; }
.page-container.is-fullscreen .t-card__body { flex: 1; overflow: hidden; padding: 12px; }


/* 「未选择」= 不清楚（以后会改），区别于「无」= 不需要（以后不变） */
.unselected-text { color: #8492a6; font-size: 12px; }

.reuse-count { float: right; margin-left: 16px; color: var(--text-muted); font-size: 12px; }
.header-right { display: flex; gap: 8px; margin-left: auto; align-items: center; }
.header-search-input { width: 240px; }

/* 卡片头部工具栏 */
.card-header { display: flex; align-items: center; width: 100%; gap: 16px; }
.card-header-left { display: flex; align-items: center; gap: 8px; font-size: 15px; font-weight: 600; color: var(--td-text-color-primary, #1a1a1a); white-space: nowrap; flex-shrink: 0; }
.card-header-left .t-icon { font-size: 20px; color: var(--td-brand-color, #0052d9); }
.attachment-count-button { min-width: 46px; font-weight: 600; }
.form-attachment-panel { width: 100%; min-height: 72px; padding: 12px 14px; display: flex; align-items: center; justify-content: space-between; gap: 12px; border: 1px dashed var(--border-strong); border-radius: 12px; background: var(--surface-muted); }
.form-attachment-panel > div { min-width: 0; display: flex; align-items: center; gap: 11px; }
.form-attachment-panel > div > div { min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.form-attachment-panel strong { color: var(--text-primary); font-size: 13px; }
.form-attachment-panel span { color: var(--text-muted); font-size: 11px; }
.form-attachment-icon { width: 38px; height: 38px; display: grid; place-items: center; flex-shrink: 0; border-radius: 10px; color: var(--primary); background: color-mix(in srgb, var(--primary) 12%, var(--card-bg)); }
.form-attachment-icon .t-icon { font-size: 18px; }
</style>