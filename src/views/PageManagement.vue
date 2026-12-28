<template>
  <div class="page-container configuration-management">
    <t-card class="management-card">
      <template #header>
        <div class="card-header">
          <div class="title-block">
            <t-icon name="tools" />
            <div>
              <strong>配置管理</strong>
              <span>统一管理业务选项与页面表格。</span>
            </div>
          </div>
        </div>
      </template>

      <div class="management-layout">
        <aside class="configuration-list" aria-label="配置分类">
          <div class="configuration-list-heading">通用配置</div>
          <button
            type="button"
            class="configuration-list-item"
            :class="{ active: activeSectionId === 'system-settings' }"
            @click="activeSectionId = 'system-settings'"
          >
            <span>系统与外观</span>
            <small>{{ systemDefinitions.length }} 项</small>
          </button>
          <button
            type="button"
            class="configuration-list-item"
            :class="{ active: activeSectionId === 'business-options' }"
            @click="activeSectionId = 'business-options'"
          >
            <span>模具选项</span>
            <small>{{ optionDefinitions.length }} 项</small>
          </button>

          <div class="configuration-list-heading table-heading">页面表格</div>
          <button
            v-for="page in pageTableCatalog"
            :key="page.id"
            type="button"
            class="configuration-list-item"
            :class="{ active: page.id === activeSectionId }"
            @click="activeSectionId = page.id"
          >
            <span>{{ page.label }}</span>
            <small>{{ page.tables.length }} 个表格</small>
          </button>
        </aside>

        <main v-if="activeSectionId === 'system-settings'" class="configuration-settings">
          <div class="page-summary">
            <div>
              <h2>系统与外观</h2>
              <p>统一管理可迁移的系统行为与外观设置。本机文件路径和备份目录仍在“数据与备份”页维护。</p>
            </div>
          </div>

          <section class="option-card tolerance-keyboard-config">
            <div class="option-card-heading">
              <div>
                <h3>公差虚拟键盘</h3>
                <p>配置螺丝规格公差字段的数字、符号与常用词快捷输入。</p>
              </div>
              <t-switch
                v-model="keyboardDraft.enabled"
                :label="['开', '关']"
                @change="saveKeyboardSettings"
              />
            </div>
            <t-select
              v-model="keyboardDraft.quickKeys"
              multiple
              filterable
              creatable
              clearable
              :min-collapsed-num="30"
              placeholder="输入字符后按 Enter，例如 ±、介厚"
              @change="saveKeyboardSettings"
            />
            <div class="keyboard-preview">
              <span>预览</span>
              <ToleranceKeyboard
                inline
                :visible="true"
                :quick-keys="keyboardDraft.quickKeys"
              />
            </div>
            <p class="keyboard-scope">适用于头/垫片大小、头高、长度、牙径、光钉长度；数字键 0–9、00 固定显示。</p>
            <div class="option-actions">
              <t-button theme="primary" @click="saveKeyboardSettings">保存</t-button>
              <t-button @click="resetKeyboardSettings">恢复默认</t-button>
            </div>
          </section>

          <section class="option-card company-info-config">
            <div class="option-card-heading">
              <div>
                <h3>公司信息</h3>
                <p>包装箱标识 / 包装标签 使用的公司名称与公司代码（打印在标签上）；所有标签共用这一份全局设置。</p>
              </div>
            </div>
            <div class="company-info-fields">
              <div class="company-info-field">
                <label class="company-info-label">公司名称</label>
                <t-input v-model="companyInfoDraft.name" placeholder="请输入公司名称" style="max-width: 320px" />
              </div>
              <div class="company-info-field">
                <label class="company-info-label">公司代码</label>
                <t-input v-model="companyInfoDraft.code" placeholder="如 02001" style="max-width: 160px" />
              </div>
            </div>
            <div class="option-actions">
              <t-button theme="primary" :loading="savingCompanyInfo" @click="saveCompanyInfo">保存</t-button>
            </div>
          </section>

          <t-loading :loading="loadingSettings" show-overlay class="option-grid-loading">
            <div class="option-grid">
              <section class="option-card">
                <div class="option-card-heading">
                  <div>
                    <h3>表格列高亮</h3>
                    <p>开启后，鼠标在表格中移动时高亮当前列（统一浅色，便于对齐查看）；行高亮不受影响。</p>
                  </div>
                  <t-switch
                    :model-value="columnHighlightEnabled"
                    @change="(value: string | number | boolean) => setColumnHighlightEnabled(Boolean(value))"
                  />
                </div>
                <div class="option-actions">
                  <t-button theme="primary" @click="saveColumnHighlight">保存</t-button>
                  <t-button @click="resetColumnHighlight">恢复默认</t-button>
                </div>
              </section>
              <section v-for="definition in systemDefinitions" :key="definition.id" class="option-card">
                <div class="option-card-heading">
                  <div>
                    <h3>{{ definition.label }}</h3>
                    <p>{{ definition.description }}</p>
                  </div>
                  <t-switch
                    v-if="definition.editor === 'boolean'"
                    v-model="systemValues[definition.id]"
                    :disabled="savingSettings[definition.id]"
                  />
                </div>
                <t-input-number
                  v-if="definition.editor === 'number'"
                  v-model="systemValues[definition.id]"
                  :min="1"
                  :max="100"
                  :disabled="savingSettings[definition.id]"
                />
                <t-radio-group
                  v-if="definition.editor === 'theme'"
                  v-model:value="systemValues[definition.id]"
                  :disabled="savingSettings[definition.id]"
                >
                  <t-radio-button value="light">浅色</t-radio-button>
                  <t-radio-button value="dark">深色</t-radio-button>
                  <t-radio-button value="system">跟随系统</t-radio-button>
                </t-radio-group>
                <div class="option-actions">
                  <t-button
                    theme="primary"
                    :loading="savingSettings[definition.id]"
                    @click="saveSystemDefinition(definition)"
                  >
                    保存
                  </t-button>
                  <t-button
                    :disabled="savingSettings[definition.id]"
                    @click="resetSystemDefinition(definition)"
                  >
                    恢复默认
                  </t-button>
                </div>
              </section>
            </div>
          </t-loading>
        </main>

        <main v-else-if="activeSectionId === 'business-options'" class="configuration-settings">
          <div class="page-summary">
            <div>
              <h2>模具选项</h2>
              <p>这里维护的候选项会用于对应业务表单，并自动纳入统一配置导入导出。</p>
            </div>
          </div>

          <t-loading :loading="loadingOptions" show-overlay class="option-grid-loading">
            <div class="option-grid">
              <section v-for="definition in optionDefinitions" :key="definition.id" class="option-card">
                <div class="option-card-heading">
                  <div>
                    <h3>{{ definition.label }}</h3>
                    <p>{{ definition.description }}</p>
                  </div>
                  <t-tag size="small" variant="light">{{ optionValues[definition.id]?.length || 0 }} 项</t-tag>
                </div>
                <t-select
                  v-model="optionValues[definition.id]"
                  multiple
                  filterable
                  creatable
                  :disabled="savingOptions[definition.id]"
                  :placeholder="`输入${definition.label.replace('列表', '')}后按回车添加`"
                />
                <div class="option-actions">
                  <t-button
                    theme="primary"
                    :loading="savingOptions[definition.id]"
                    @click="saveOptionDefinition(definition)"
                  >
                    保存
                  </t-button>
                  <t-button
                    :disabled="savingOptions[definition.id]"
                    @click="resetOptionDefinition(definition)"
                  >
                    恢复默认
                  </t-button>
                </div>
              </section>
            </div>
          </t-loading>
        </main>

        <main v-else-if="activePage" class="configuration-settings">
          <div class="page-summary">
            <div>
              <h2>{{ activePage.label }}</h2>
              <p>修改后自动保存，并在对应页面即时生效；拖动业务表格表头边界可调整列宽。</p>
            </div>
            <div class="page-summary-actions">
              <t-button theme="primary" variant="outline" @click="openPage">打开页面</t-button>
              <t-button :loading="resettingAllTables" @click="resetAllTables">恢复全部表格默认</t-button>
            </div>
          </div>

          <t-collapse v-model:value="activeTables" class="table-collapse">
            <t-collapse-panel v-for="table in activePage.tables" :key="table.id" :value="table.id">
              <template #header>
                <div class="table-title">
                  <span>{{ table.label }}</span>
                  <t-tag size="small" variant="light">{{ visibleCount(table.id) }}/{{ table.columns.length }} 列显示</t-tag>
                </div>
              </template>

              <div class="table-toolbar">
                <span>列配置 <small>已拖动的列宽会自动保存</small></span>
                <t-button variant="text" theme="primary" @click.stop="resetTable(table.id)">恢复默认</t-button>
              </div>

              <t-table :data="table.columns" :columns="buildColumnTableColumns(table)" bordered stripe class="column-table" :header-bordered="false" />
            </t-collapse-panel>
          </t-collapse>
        </main>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { computed, h, onMounted, reactive, ref, watch, type VNodeChild } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin, Switch as TSwitch, Tag as TTag, Tooltip as TTooltip } from 'tdesign-vue-next'
import { confirmDialog } from '../utils/dialog'
import { pageTableCatalog, type TableDefinition } from '../config/tableCatalog'
import {
  getPortableConfigurationRegistry,
  type PortableConfigurationDefinition,
} from '../config/portableConfigurationRegistry'
import { useTablePreferences, type ColumnPreference } from '../composables/useTablePreferences'
import { useToleranceKeyboard } from '../composables/useToleranceKeyboard'
import { useColumnHighlight } from '../composables/useColumnHighlight'
import ToleranceKeyboard from '../components/ToleranceKeyboard.vue'
import { isUserCancellation, showDetailedError } from '../utils/errorFeedback'
import { companyInfoApi } from '../api'



const router = useRouter()
const { enabled: columnHighlightEnabled, setEnabled: setColumnHighlightEnabled } = useColumnHighlight()
// 列高亮开关 change 即生效持久化；保存/恢复默认保持与其他 option-card 交互一致
function saveColumnHighlight() {
  setColumnHighlightEnabled(columnHighlightEnabled.value)
  MessagePlugin.success('表格列高亮设置已保存')
}
function resetColumnHighlight() {
  setColumnHighlightEnabled(true)
  MessagePlugin.success('已恢复默认（开启）')
}
const {
  settings: toleranceKeyboardSettings,
  updateToleranceKeyboardSettings,
  resetToleranceKeyboardSettings,
} = useToleranceKeyboard()
const keyboardDraft = ref({
  enabled: toleranceKeyboardSettings.enabled,
  quickKeys: [...toleranceKeyboardSettings.quickKeys],
})

function saveKeyboardSettings() {
  updateToleranceKeyboardSettings({
    enabled: keyboardDraft.value.enabled,
    quickKeys: keyboardDraft.value.quickKeys,
  })
  MessagePlugin.success('公差虚拟键盘配置已保存')
}

function resetKeyboardSettings() {
  resetToleranceKeyboardSettings()
  keyboardDraft.value = {
    enabled: toleranceKeyboardSettings.enabled,
    quickKeys: [...toleranceKeyboardSettings.quickKeys],
  }
  MessagePlugin.success('公差虚拟键盘已恢复默认')
}
const registry = getPortableConfigurationRegistry()
const systemDefinitions = registry.filter(definition => ['boolean', 'number', 'theme'].includes(definition.editor))
const optionDefinitions = registry.filter(definition => definition.editor === 'option-list') as PortableConfigurationDefinition<string[]>[]
const activeSectionId = ref('system-settings')
const activeTables = ref<string[]>([])
const resettingAllTables = ref(false)
const loadingSettings = ref(false)
const loadingOptions = ref(false)
const systemValues = reactive<Record<string, any>>({})
const savingSettings = reactive<Record<string, boolean>>({})
const optionValues = reactive<Record<string, string[]>>({})
const savingOptions = reactive<Record<string, boolean>>({})
const activePage = computed(() => pageTableCatalog.find(page => page.id === activeSectionId.value))
const { getColumnPreference, setColumnPreference, resetTablePreference, resetAllPreferences } = useTablePreferences()

watch(activePage, page => {
  activeTables.value = page?.tables.map(table => table.id) || []
}, { immediate: true })

// ===== 全局公司信息（打印用公司名称 / 公司代码；存 SQLite meta） =====
const companyInfoDraft = reactive({ name: '', code: '' })
const savingCompanyInfo = ref(false)

async function loadCompanyInfo() {
  try {
    const raw = await companyInfoApi.get()
    if (!raw) return
    const data = JSON.parse(raw)
    companyInfoDraft.name = String(data?.name ?? '')
    companyInfoDraft.code = String(data?.code ?? '')
  } catch (error) {
    showDetailedError('加载公司信息', error)
  }
}

async function saveCompanyInfo() {
  savingCompanyInfo.value = true
  try {
    await companyInfoApi.save(JSON.stringify({
      name: companyInfoDraft.name.trim(),
      code: companyInfoDraft.code.trim(),
    }))
    MessagePlugin.success('公司信息已保存')
  } catch (error) {
    showDetailedError('保存公司信息', error)
  } finally {
    savingCompanyInfo.value = false
  }
}

onMounted(async () => {
  await Promise.all([loadSystemDefinitions(), loadOptionDefinitions(), loadCompanyInfo()])
})

async function loadSystemDefinitions() {
  loadingSettings.value = true
  try {
    for (const definition of systemDefinitions) {
      systemValues[definition.id] = await definition.load()
    }
  } catch (error) {
    showDetailedError('加载系统配置', error)
  } finally {
    loadingSettings.value = false
  }
}

async function loadOptionDefinitions() {
  loadingOptions.value = true
  try {
    for (const definition of optionDefinitions) {
      optionValues[definition.id] = await definition.load()
    }
  } catch (error) {
    showDetailedError('加载统一配置', error)
  } finally {
    loadingOptions.value = false
  }
}

async function saveSystemDefinition(definition: PortableConfigurationDefinition<any>) {
  if (savingSettings[definition.id]) return
  savingSettings[definition.id] = true
  try {
    const normalized = definition.normalize(systemValues[definition.id])
    await definition.save(normalized)
    systemValues[definition.id] = normalized
    MessagePlugin.success(`${definition.label}已保存`)
  } catch (error) {
    showDetailedError(`保存${definition.label}`, error)
  } finally {
    savingSettings[definition.id] = false
  }
}

async function resetSystemDefinition(definition: PortableConfigurationDefinition<any>) {
  if (definition.defaultValue === undefined || savingSettings[definition.id]) return
  savingSettings[definition.id] = true
  try {
    const defaults = definition.normalize(definition.defaultValue)
    await definition.save(defaults)
    systemValues[definition.id] = defaults
    MessagePlugin.success(`${definition.label}已恢复默认`)
  } catch (error) {
    showDetailedError(`恢复默认${definition.label}`, error)
  } finally {
    savingSettings[definition.id] = false
  }
}

async function saveOptionDefinition(definition: PortableConfigurationDefinition<string[]>) {
  if (savingOptions[definition.id]) return
  savingOptions[definition.id] = true
  try {
    const normalized = definition.normalize(optionValues[definition.id] || [])
    await definition.save(normalized)
    optionValues[definition.id] = [...normalized]
    MessagePlugin.success(`${definition.label}已保存`)
  } catch (error) {
    showDetailedError(`保存${definition.label}`, error)
  } finally {
    savingOptions[definition.id] = false
  }
}

async function resetOptionDefinition(definition: PortableConfigurationDefinition<string[]>) {
  if (!definition.defaultValue || savingOptions[definition.id]) return
  savingOptions[definition.id] = true
  try {
    const defaults = definition.normalize(definition.defaultValue)
    await definition.save(defaults)
    optionValues[definition.id] = [...defaults]
    MessagePlugin.success(`${definition.label}已恢复默认`)
  } catch (error) {
    showDetailedError(`恢复默认${definition.label}`, error)
  } finally {
    savingOptions[definition.id] = false
  }
}

function columnState(tableId: string, columnId: string) {
  return getColumnPreference(tableId, columnId)
}

function updateColumn(tableId: string, columnId: string, key: keyof ColumnPreference, value: boolean) {
  setColumnPreference(tableId, columnId, { [key]: value })
}

function visibleCount(tableId: string) {
  const table = activePage.value?.tables.find(item => item.id === tableId)
  return table?.columns.filter(column => columnState(tableId, column.id).visible).length || 0
}

/** 列配置表用 TDesign 原生 :columns 数组方式定义（t-table-column 子组件不被 TDesign 渲染，会导致列表格全空）。 */
function buildColumnTableColumns(table: TableDefinition) {
  const switchCell = (columnId: string, key: 'visible' | 'sortable' | 'filterable', disabled: boolean): (() => VNodeChild) => () =>
    h(TSwitch, {
      modelValue: columnState(table.id, columnId)[key],
      disabled,
      onChange: (value: string | number | boolean) => updateColumn(table.id, columnId, key, Boolean(value)),
    })
  return [
    {
      key: 'label',
      title: '列名',
      minWidth: 180,
      cell: (_h: unknown, params: { row: TableDefinition['columns'][number] }) => {
        const row = params.row
        const state = columnState(table.id, row.id)
        return h('div', { class: 'column-name' }, [
          h('strong', row.label),
          h('small', [row.id, state.width ? ` · ${state.width}px` : '']),
        ])
      },
    },
    {
      key: 'visible',
      title: '显示',
      width: 120,
      align: 'center',
      cell: (_h: unknown, params: { row: TableDefinition['columns'][number] }) => switchCell(params.row.id, 'visible', false)(),
    },
    {
      key: 'sortable',
      title: '排序',
      width: 120,
      align: 'center',
      cell: (_h: unknown, params: { row: TableDefinition['columns'][number] }) => {
        const disabled = params.row.canSort === false
        const sw = switchCell(params.row.id, 'sortable', disabled)()
        return disabled ? h(TTooltip, { content: '该列不支持排序', placement: 'top' }, () => h('span', [sw])) : sw
      },
    },
    {
      key: 'filterable',
      title: '筛选',
      width: 120,
      align: 'center',
      cell: (_h: unknown, params: { row: TableDefinition['columns'][number] }) => {
        const disabled = params.row.canFilter === false
        const sw = switchCell(params.row.id, 'filterable', disabled)()
        return disabled ? h(TTooltip, { content: '该列不支持筛选', placement: 'top' }, () => h('span', [sw])) : sw
      },
    },
  ]
}

function resetTable(tableId: string) {
  resetTablePreference(tableId)
  MessagePlugin.success('已恢复该表格默认配置')
}

async function resetAllTables() {
  if (resettingAllTables.value) return
  resettingAllTables.value = true
  try {
    await confirmDialog({ body: '确定恢复所有页面表格的默认列配置？', header: '恢复默认' })
    resetAllPreferences()
    MessagePlugin.success('已恢复全部表格默认配置')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('恢复全部表格默认配置', error)
  } finally {
    resettingAllTables.value = false
  }
}

function openPage() {
  if (activePage.value) router.push(activePage.value.route)
}
</script>

<style scoped>
.configuration-management {
  height: 100%;
  min-height: 0;
}

.management-card {
  height: 100%;
  display: flex;
  flex-direction: column;
}

.management-card :deep(.t-card__body) {
  flex: 1;
  min-height: 0;
  padding: 0;
}

.card-header,
.header-actions,
.title-block,
.page-summary,
.page-summary-actions,
.table-title,
.table-toolbar,
.column-name,
.option-card-heading,
.option-actions {
  display: flex;
  align-items: center;
}

.card-header {
  justify-content: space-between;
  gap: 16px 20px;
  flex-wrap: wrap;
  width: 100%;
}

.header-actions,
.page-summary-actions,
.option-actions {
  justify-content: flex-end;
  flex-wrap: wrap;
  gap: 8px;
}

.header-actions .t-button + .t-button,
.page-summary-actions .t-button + .t-button,
.option-actions .t-button + .t-button {
  margin-left: 0;
}

.browser-file-input {
  display: none;
}

.title-block {
  display: flex;
  align-items: center;
  gap: 12px;
  flex: 1 1 auto;
  min-width: 0;
}

.title-block > .t-icon {
  color: var(--td-brand-color);
  font-size: 22px;
}

.title-block > div,
.column-name {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 4px;
}

.title-block strong {
  color: var(--text-primary);
  font-size: 16px;
  line-height: 1.3;
}

.title-block span,
.page-summary p,
.column-name small,
.option-card-heading p {
  color: var(--text-secondary);
  font-size: 12px;
}

.management-layout {
  height: 100%;
  min-height: 0;
  display: grid;
  grid-template-columns: 220px minmax(0, 1fr);
}

.configuration-list {
  min-height: 0;
  padding: 14px 12px;
  overflow-y: auto;
  background: var(--surface-muted);
  border-right: 1px solid var(--border);
}

.configuration-list-heading {
  padding: 4px 12px 8px;
  color: var(--text-muted);
  font-size: 12px;
  font-weight: 600;
}

.table-heading {
  margin-top: 14px;
  padding-top: 14px;
  border-top: 1px solid var(--border);
}

.configuration-list-item {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 6px;
  padding: 11px 12px;
  color: var(--text-secondary);
  font: inherit;
  text-align: left;
  background: transparent;
  border: 1px solid transparent;
  border-radius: 8px;
  cursor: pointer;
}

.configuration-list-item:hover {
  background: var(--surface-hover);
}

.configuration-list-item.active {
  color: var(--td-brand-color);
  font-weight: 600;
  background: var(--td-brand-color-light);
  border-color: var(--td-brand-color-7);
}

.configuration-list-item small {
  color: var(--text-muted);
  white-space: nowrap;
}

.configuration-settings {
  min-width: 0;
  min-height: 0;
  padding: 20px 24px 32px;
  overflow: auto;
}

.page-summary {
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 18px;
}

.page-summary h2 {
  margin: 0;
  color: var(--text-primary);
  font-size: 20px;
}

.page-summary p {
  margin: 5px 0 0;
}

.tolerance-keyboard-config { margin-bottom: 14px; }
.tolerance-keyboard-config :deep(.t-select) { width: 100%; }
.keyboard-preview { display: flex; flex-direction: column; gap: 8px; padding: 12px; border: 1px solid var(--border); border-radius: 9px; background: var(--surface-muted); }
.keyboard-preview > span { color: var(--text-muted); font-size: 12px; }
.keyboard-scope { margin: 0; color: var(--text-secondary); font-size: 12px; line-height: 1.65; }

.option-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(360px, 1fr));
  gap: 14px;
}

.option-card {
  display: grid;
  gap: 14px;
  padding: 18px;
  background: var(--card-bg);
  border: 1px solid var(--border);
  border-radius: 10px;
}

.option-card-heading {
  flex-direction: column;
  align-items: flex-start;
  gap: 10px;
}

.option-card-heading h3 {
  margin: 0;
  color: var(--text-primary);
  font-size: 15px;
}

.option-card-heading p {
  margin: 0;
  line-height: 1.6;
}

.option-card .t-select {
  width: 100%;
}

.option-actions {
  justify-content: flex-start;
}

.table-collapse {
  border-top: 0;
}

.table-collapse :deep(.t-collapse__panel) {
  margin-bottom: 12px;
  border: 1px solid var(--border);
  border-radius: 10px;
  overflow: hidden;
}

.table-collapse :deep(.t-collapse__panel-header) {
  height: 52px;
  padding: 0 16px;
  background: var(--surface-muted);
}

.table-collapse :deep(.t-collapse__panel-body) {
  border-bottom: 0;
  padding: 14px 16px 16px;
}

.table-title,
.table-toolbar {
  width: 100%;
  justify-content: space-between;
  padding-right: 8px;
}

.table-toolbar {
  margin-bottom: 10px;
  color: var(--text-secondary);
  font-size: 13px;
}

.table-toolbar small {
  margin-left: 6px;
  color: var(--text-muted);
  font-size: 12px;
}

.column-table {
  --td-table-border-color: var(--border);
  --td-table-bg-color: var(--card-bg);
  --td-table-header-bg-color: var(--surface-muted);
  --td-table-row-hover-bg-color: var(--surface-hover);
  --td-table-header-text-color: var(--text-primary);
  --td-table-text-color: var(--text-secondary);
  overflow: hidden;
  border-color: var(--border);
  background: var(--card-bg);
}

.column-table :deep(.t-table__bordered .t-table__th) {
  border-color: var(--border);
}

.column-table :deep(.t-switch) {
  --td-switch-on-color: var(--td-brand-color);
  --td-switch-off-color: var(--switch-off-bg);
}

.column-table :deep(.t-switch.is-disabled) {
  --td-switch-on-color: color-mix(in srgb, var(--td-brand-color) 46%, var(--card-bg));
  --td-switch-off-color: var(--switch-disabled-bg);
  opacity: 0.72;
}

.column-table :deep(.t-switch__handle) {
  border-color: color-mix(in srgb, currentColor 12%, var(--border));
  transition: background-color 160ms ease, border-color 160ms ease;
}

.column-table :deep(.t-switch:not(.is-disabled):focus-visible .t-switch__handle) {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.column-name {
  display: flex;
  flex-direction: column;
  gap: 6px;
  align-items: flex-start;
}

@media (max-width: 900px) {
  .management-layout {
    grid-template-columns: 170px minmax(0, 1fr);
  }

  .configuration-settings {
    padding: 16px;
  }

  .option-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}

.company-info-fields { display: flex; flex-wrap: wrap; gap: 16px; margin-bottom: 12px; }
.company-info-field { display: flex; flex-direction: column; gap: 4px; }
.company-info-label { font-size: 12px; color: var(--text-muted); }
</style>
