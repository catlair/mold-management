<template>
  <div class="settings-page">
    <t-card class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="upload" />
          <span>数据导入导出</span>
        </div>
      </template>
      <div class="action-group">
        <div class="action-group-title">完整数据包（推荐用于迁移和完整归档）</div>
        <div class="action-buttons">
          <t-button theme="success" @click="handleExportPackage" :loading="packageExporting">
            <t-icon name="download" />
            导出完整数据包
          </t-button>
          <t-button theme="danger" variant="outline" @click="handleImportPackage" :loading="packageImporting">
            <t-icon name="upload" />
            导入完整数据包
          </t-button>
        </div>
        <div class="action-desc">
          <p>完整数据包包含数据库、全部附件、界面配置（主题/表格配置/业务选项等）和版本清单，适合换电脑、完整迁移和离线归档。</p>
        </div>
      </div>
      <div class="action-group secondary-action-group">
        <div class="action-group-title">Excel 导出（按业务分组，每组一个文件）</div>
        <div class="action-buttons">
          <t-button
            v-for="group in exportGroups"
            :key="group.id"
            size="small"
            theme="primary"
            variant="outline"
            class="export-group-button"
            :loading="exportingGroup === group.id"
            @click="handleExportGroup(group.id)"
          >
            <t-icon name="download" />
            {{ group.label }}
          </t-button>
          <t-button
            size="small"
            theme="success"
            variant="outline"
            class="export-group-button"
            :loading="exportingAllZip"
            @click="handleExportAllGroupsZip"
          >
            <t-icon name="download" />
            全部导出（zip）
          </t-button>
        </div>
        <div class="action-desc">
          <p>每组生成一个独立 Excel（如“冲头.xlsx”包含冲头信息、入库、领用、关联与库存汇总），不再把所有表放进一个文件。</p>
          <p>「全部导出（zip）」把全部分组的 Excel 打成一个压缩包，解压即得各个 xlsx；只导出，不支持导入 zip。</p>
        </div>
      </div>
      <div class="action-group secondary-action-group">
        <div class="action-group-title">Excel 导入（可勾选要导入的工作表）</div>
        <div class="action-buttons">
          <t-button theme="warning" variant="outline" @click="handleImport" :loading="importing">
            <t-icon name="upload" />
            选择 Excel 并导入
          </t-button>
        </div>
        <div class="action-desc">
          <p>导入前先列出 Excel 中的业务表，勾选后整表替换对应数据；导入前自动创建联合备份。</p>
        </div>
      </div>
    </t-card>

    <t-card class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="folder" />
          <span>数据文件配置</span>
        </div>
      </template>
      <div class="path-config">
        <div class="current-path">
          <span class="label">当前数据文件：</span>
          <t-tag theme="info" variant="light" class="path-tag" :title="dataPath || '加载中...'">
            <span class="path-text">{{ dataPath || '加载中...' }}</span>
          </t-tag>
        </div>
        <div class="path-actions">
          <t-button theme="primary" variant="outline" @click="handleSelectPath">
            <t-icon name="folder-open" />
            选择文件
          </t-button>
        </div>
      </div>
      <div class="action-desc">
        <p>选择一个 .db 数据库文件作为数据存储位置</p>
        <p>修改后需要重启应用才能生效</p>
      </div>
    </t-card>

    <t-card class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="delete" />
          <span>删除权限</span>
        </div>
      </template>
      <t-form label-width="160px" class="webdav-form">
        <t-form-item label="允许删除入库/出库记录">
          <t-switch v-model="allowDeleteEnabled" @change="handleAllowDeleteChange" />
        </t-form-item>
      </t-form>
      <div class="action-desc">
        <p>开启后，各物料页的入库记录与领用（出库）记录将显示删除按钮，可用于移除误录入的流水。此操作不可恢复，请谨慎使用。</p>
      </div>
    </t-card>

    <t-card class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="time" />
          <span>自动备份配置</span>
        </div>
      </template>
      <div class="backup-config">
        <t-form label-width="120px">
          <t-form-item label="备份目录">
            <div class="backup-path-row">
              <t-tag
                theme="info"
                variant="light"
                class="path-tag"
                :title="backupConfig.effectiveBackupDir || '加载中...'"
              >
                <span class="path-text">{{ backupConfig.effectiveBackupDir || '加载中...' }}</span>
              </t-tag>
              <t-button size="small" variant="outline" @click="handleSelectBackupDir">更改</t-button>
              <t-button size="small" variant="outline" theme="default" @click="resetBackupDir">恢复默认</t-button>
            </div>
          </t-form-item>
          <t-form-item label="备份策略">
            <t-tag theme="success">启动时自动备份</t-tag>
            <t-tag theme="success" class="backup-policy-tag">退出时自动备份</t-tag>
          </t-form-item>
        </t-form>
      </div>
      <div class="action-desc">
        <p>每次备份生成一个单文件 ZIP（包含数据库与全部附件），备份记录按保留份数自动清理。</p>
      </div>
      <div class="action-buttons backup-action">
        <t-button theme="primary" @click="handleBackupNow" :loading="backingUp">
          <t-icon name="copy" />
          立即备份
        </t-button>
      </div>
    </t-card>

    <t-card class="settings-card backup-records-card">
      <template #header>
        <div class="card-header">
          <t-icon name="document-update" />
          <span>备份记录</span>
          <t-button size="small" variant="outline" class="refresh-button" @click="loadBackups">刷新</t-button>
        </div>
      </template>
      <div class="backup-table-scroll">
        <ConfigurableTTable table-id="settings.backups" :data="backups" :fit="true" class="backup-table" max-height="400">
          <ConfigurableTable field="backup_time" title="备份时间" width="24%" min-width="140" show-overflow="tooltip" />
          <ConfigurableTable field="backup_reason" title="备份原因" width="18%" min-width="100" show-overflow="tooltip" />
          <ConfigurableTable
            field="backup_md5"
            title="MD5"
            width="34%"
            min-width="120"
            show-overflow="tooltip"
          />
          <ConfigurableTable title="锁定" width="10%" min-width="64" align="center">
            <template #default="{ row, rowIndex }">
              <t-button size="small" :theme="row.locked ? 'warning' : 'default'" link @click="handleToggleLock(rowIndex)">
                <t-icon :name="row.locked ? 'lock-on' : 'lock-off'" />
              </t-button>
            </template>
          </ConfigurableTable>
          <ConfigurableTable title="操作" width="14%" min-width="96" class-name="operation-column backup-operation-column" header-class-name="operation-column backup-operation-column">
            <template #default="{ row }">
              <t-space size="small">
                <t-button size="small" theme="warning" @click="handleRestore(row)">恢复</t-button>
              </t-space>
            </template>
          </ConfigurableTable>
        </ConfigurableTTable>
      </div>
      <div v-if="backups.length === 0" class="backup-empty">
        暂无备份记录
      </div>
    </t-card>

    <t-dialog attach="body" v-model:visible="importDialogVisible" :header="'选择要导入的工作表'" width="min(92vw, 520px)" :close-on-overlay-click="false">
      <div class="import-sheet-tip">该 Excel 中包含以下业务表，勾选后将整表替换对应数据（库存汇总为系统计算表，默认不导入）：</div>
      <t-checkbox-group v-model:value="selectedSheets" class="import-sheet-group">
        <t-checkbox v-for="sheet in availableSheets" :key="sheet.name" :value="sheet" class="import-sheet-item">
          <span class="import-sheet-name">
            {{ sheet.matchedByHeader ? `${sheet.name}（识别为${sheet.table}）` : sheet.table }}
          </span>
          <span class="import-sheet-meta">
            {{ sheet.rowCount }} 行
            <t-tag v-if="sheet.systemCalculated" size="small" theme="info" class="import-sheet-tag">系统计算表</t-tag>
          </span>
        </t-checkbox>
      </t-checkbox-group>
      <template #footer>
        <t-button @click="importDialogVisible = false">取消</t-button>
        <t-button theme="primary" :loading="importing" @click="confirmImport">确定导入</t-button>
      </template>
    </t-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, onMounted } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog, alertDialog } from '../utils/dialog'
import { save, open } from '@tauri-apps/plugin-dialog'
import {
  dataApi,
  settingsApi,
  backupApi,
  allowDeleteApi,
  EXPORT_GROUPS,
  type ExcelSheetInfo,
  type ExcelSheetSelection,
} from '../api'
import { isUserCancellation, showDetailedError } from '../utils/errorFeedback'
import {
  applyPortableConfigurationImport,
  createPortableConfigurationExport,
  parsePortableConfigurationImport,
} from '../config/portableConfigurationRegistry'

const exportGroups = EXPORT_GROUPS
const exportingGroup = ref('')
const exportingAllZip = ref(false)
const importing = ref(false)
const packageExporting = ref(false)
const packageImporting = ref(false)
const backingUp = ref(false)
const dataPath = ref('')
const backupCount = ref(10)
const backupConfig = ref<any>({})
const backups = ref<any[]>([])
const importDialogVisible = ref(false)
const importSourcePath = ref('')
const availableSheets = ref<ExcelSheetInfo[]>([])
const selectedSheets = ref<ExcelSheetSelection[]>([])

onMounted(async () => {
  try {
    const result = await settingsApi.getDataPath()
    dataPath.value = result as string
  } catch (error) {
    showDetailedError('加载数据文件路径', error)
  }
  await loadBackupConfig()
  await loadBackups()
  await loadAllowDelete()
})

// 删除权限开关（允许删除入库/出库记录）
const allowDeleteEnabled = ref(false)
async function loadAllowDelete() {
  try {
    allowDeleteEnabled.value = await allowDeleteApi.get()
  } catch (error) {
    showDetailedError('加载删除权限配置', error)
  }
}
async function handleAllowDeleteChange(value: boolean) {
  try {
    await allowDeleteApi.set(value)
    MessagePlugin.success(value ? '已开启入库/出库记录删除' : '已关闭入库/出库记录删除')
  } catch (error) {
    allowDeleteEnabled.value = !value
    showDetailedError('保存删除权限配置', error)
  }
}

async function loadBackupConfig() {
  try {
    const config = await backupApi.getConfig()
    backupConfig.value = config
    backupCount.value = config.backupCount || 10
  } catch (error) {
    showDetailedError('加载备份配置', error)
  }
}

async function loadBackups() {
  try {
    const result = await backupApi.list()
    backups.value = Array.isArray(result) ? result : []
  } catch (error) {
    showDetailedError('加载备份记录', error)
  }
}

async function handleToggleLock(index: number) {
  try {
    const row = backups.value[index]
    const result = await backupApi.toggleLock(row.id != null ? row.id : index)
    if (result.success) {
      backups.value[index].locked = result.locked
      MessagePlugin.success(result.locked ? '已锁定' : '已解锁')
    }
  } catch (error) {
    showDetailedError('切换备份锁定状态', error)
  }
}

async function handleBackupNow() {
  try {
    await confirmDialog({
      body: '确定要立即备份当前数据吗？',
      header: '确认备份',
      theme: 'info',
      confirmText: '确定备份',
      cancelText: '取消',
    })
  } catch {
    return
  }
  backingUp.value = true
  try {
    const result = await backupApi.backup()
    if (result.skipped) {
      MessagePlugin.info(result.message || '文件内容未变化，跳过备份')
    } else {
      MessagePlugin.success('备份成功')
    }
    await loadBackups()
  } catch (error) {
    showDetailedError('立即备份数据', error)
  } finally {
    backingUp.value = false
  }
}

async function handleRestore(backup: any) {
  try {
    await confirmDialog({
      body: `确定要恢复此备份吗？\n${backup.file_path}\n\n当前数据将自动备份。`,
      header: '确认恢复',
      confirmText: '确定恢复',
      cancelText: '取消',
    })
    await backupApi.restore(backup.file_path)
    MessagePlugin.success('恢复成功，请重启应用')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('恢复数据备份', error)
  }
}

async function handleSelectBackupDir() {
  try {
    const selected = await open({
      directory: true,
      multiple: false,
      title: '选择备份目录'
    })
    if (!selected) return
    const previousPath = backupConfig.value.backupPath
    const previousEffectiveDir = backupConfig.value.effectiveBackupDir
    try {
      await backupApi.setConfig(backupCount.value, selected as string)
      backupConfig.value.backupPath = selected as string
      backupConfig.value.effectiveBackupDir = selected as string
      MessagePlugin.success('备份目录已更新')
    } catch (error) {
      backupConfig.value.backupPath = previousPath
      backupConfig.value.effectiveBackupDir = previousEffectiveDir
      throw error
    }
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('设置备份目录', error)
  }
}

async function resetBackupDir() {
  const previousPath = backupConfig.value.backupPath
  const previousEffectiveDir = backupConfig.value.effectiveBackupDir
  try {
    await backupApi.setConfig(backupCount.value, null)
    backupConfig.value.backupPath = null
    backupConfig.value.effectiveBackupDir = backupConfig.value.defaultBackupDir
    MessagePlugin.success('已恢复默认备份目录')
  } catch (error) {
    backupConfig.value.backupPath = previousPath
    backupConfig.value.effectiveBackupDir = previousEffectiveDir
    showDetailedError('恢复默认备份目录', error)
  }
}

async function handleExportPackage() {
  packageExporting.value = true
  try {
    const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
    const filePath = await save({
      defaultPath: `mold-data-package-${timestamp}.moldpkg`,
      filters: [{ name: '模具完整数据包', extensions: ['moldpkg'] }]
    })
    if (!filePath) return
    // 界面配置（主题/表格配置/业务选项/删除权限/备份份数）一并写入完整数据包
    const configurationJson = JSON.stringify(await createPortableConfigurationExport())
    const exportResult = await dataApi.exportPackage(filePath, configurationJson)
    if (!exportResult?.success) {
      throw new Error('导出失败：数据包导出未成功')
    }
    MessagePlugin.success('完整数据包导出成功')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('导出完整数据包', error)
  } finally {
    packageExporting.value = false
  }
}

async function handleImportPackage() {
  packageImporting.value = true
  try {
    const filePath = await open({
      filters: [{ name: '模具完整数据包', extensions: ['moldpkg'] }],
      multiple: false,
      title: '选择完整数据包'
    })
    if (!filePath) return
    await confirmDialog({
      body: '完整数据包将同时替换当前数据库和全部附件。当前数据集会先创建联合备份，确定继续？',
      header: '确认导入完整数据包',
      confirmText: '确定导入',
      cancelText: '取消',
    })
    const result = await dataApi.importPackage(filePath as string)
    if (!result?.success) {
      throw new Error('导入失败：数据包导入未成功')
    }
    let configNote = ''
    if (result.configuration) {
      try {
        const plan = parsePortableConfigurationImport(result.configuration)
        await applyPortableConfigurationImport(plan)
        configNote = '\n界面配置：已导入'
      } catch (configError) {
        MessagePlugin.warning('数据已导入，但界面配置导入失败：' + (configError instanceof Error ? configError.message : String(configError)))
      }
    }
    const statsText = Object.entries(result.stats)
      .map(([name, count]) => `${name}: ${count} 条`)
      .join('\n')
    await alertDialog({
      body: `完整数据包导入成功！\n附件：${result.attachmentCount} 个${configNote}\n\n${statsText}`,
      header: '导入结果',
      theme: 'success',
    })
    window.location.reload()
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('导入完整数据包', error)
  } finally {
    packageImporting.value = false
  }
}

async function handleExportGroup(groupId: string) {
  exportingGroup.value = groupId
  try {
    const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
    const filePath = await save({
      defaultPath: `${groupId}-${timestamp}.xlsx`,
      filters: [{ name: 'Excel 文件', extensions: ['xlsx'] }]
    })
    if (!filePath) return
    await dataApi.exportGroup(groupId, filePath)
    MessagePlugin.success(`「${groupId}」导出成功`)
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError(`导出「${groupId}」`, error)
  } finally {
    exportingGroup.value = ''
  }
}

async function handleExportAllGroupsZip() {
  exportingAllZip.value = true
  try {
    const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
    const filePath = await save({
      defaultPath: `全部导出-${timestamp}.zip`,
      filters: [{ name: 'ZIP 压缩包', extensions: ['zip'] }]
    })
    if (!filePath) return
    const result = await dataApi.exportAllGroupsZip(filePath as string)
    if (!result?.success) {
      throw new Error('导出失败：zip 导出未成功')
    }
    MessagePlugin.success('全部导出成功（zip）')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('全部导出（zip）', error)
  } finally {
    exportingAllZip.value = false
  }
}

async function handleImport() {
  importing.value = true
  try {
    const filePath = await open({
      filters: [{ name: 'Excel 文件', extensions: ['xlsx'] }],
      multiple: false,
      title: '选择 Excel 文件'
    })
    if (!filePath) return

    const result = await dataApi.listExcelSheets(filePath as string)
    availableSheets.value = result
    selectedSheets.value = []
    importSourcePath.value = filePath as string
    importDialogVisible.value = true
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('读取 Excel 工作表', error)
  } finally {
    importing.value = false
  }
}

async function confirmImport() {
  if (selectedSheets.value.length === 0) {
    MessagePlugin.warning('请至少勾选一个工作表')
    return
  }
  importing.value = true
  importDialogVisible.value = false
  try {
    const names = selectedSheets.value.map(selection => selection.table).join('、')
    await confirmDialog({
      body: `将导入 ${selectedSheets.value.length} 个工作表：${names}\n（导入前自动创建联合备份），确定继续？`,
      header: '确认导入',
      confirmText: '确定导入',
      cancelText: '取消',
    })
    const result = await dataApi.importExcelSheets(importSourcePath.value, selectedSheets.value)
    const statsText = Object.entries(result.stats)
      .map(([name, count]) => `${name}: ${count} 条`)
      .join('\n')
    await alertDialog({ body: `导入成功！\n\n${statsText}`, header: '导入结果', theme: 'success' })
    window.location.reload()
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('导入 Excel 工作表', error)
  } finally {
    importing.value = false
  }
}

async function handleSelectPath() {
  try {
    const selected = await open({
      filters: [{ name: '数据库文件', extensions: ['db'] }],
      multiple: false,
      title: '选择数据文件'
    })
    if (!selected) return

    const newPath = selected as string
    await confirmDialog({
      body: `确定切换数据文件到：\n${newPath}\n\n切换后需要重启应用生效（当前数据文件不受影响）。`,
      header: '确认切换数据文件',
      confirmText: '确定切换',
      cancelText: '取消',
    })
    const result = await settingsApi.setDataPath(newPath)
    dataPath.value = result.filePath
    MessagePlugin.success('数据文件已切换，请重启应用')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('切换数据文件', error)
  }
}
</script>

<!-- 样式沿用全局 settings-page 通用卡片样式 -->
<style scoped>
.settings-page {
  padding: 20px;
  display: flex;
  flex-direction: column;
  gap: 16px;
  height: 100%;
  min-height: 0;
  overflow-y: auto;
  overflow-x: hidden;
}
/* 滚动条常驻可见（macOS WKWebView / Windows WebView2 的 overlay 滚动条默认隐藏） */
.settings-page::-webkit-scrollbar { width: 10px; height: 10px; }
.settings-page::-webkit-scrollbar-track { background: var(--scrollbar-track); border-radius: 5px; }
.settings-page::-webkit-scrollbar-thumb {
  background: var(--scrollbar-thumb);
  border: 2px solid var(--scrollbar-track);
  border-radius: 5px;
}
.settings-page::-webkit-scrollbar-thumb:hover { background: var(--scrollbar-thumb-hover); }
.card-header {
  display: flex;
  align-items: center;
  gap: 8px;
  font-weight: 600;
}
.action-group {
  margin-bottom: 4px;
}
.action-group-title {
  font-weight: 500;
  margin-bottom: 8px;
}
.action-buttons {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-bottom: 8px;
}
.export-group-button {
  margin-bottom: 4px;
}
.action-desc {
  color: var(--td-text-color-secondary);
  font-size: 13px;
  line-height: 1.7;
}
.action-desc p {
  margin: 2px 0;
}
.secondary-action-group {
  margin-top: 16px;
}
.path-config {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}
.current-path {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.path-tag {
  max-width: 100%;
}
.path-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 560px;
  display: inline-block;
}
.backup-path-row {
  display: flex;
  align-items: center;
  gap: 8px;
}
.backup-policy-tag {
  margin-left: 8px;
}
.backup-action {
  margin-top: 8px;
}
.backup-empty {
  text-align: center;
  color: var(--td-text-color-secondary);
  padding: 24px 0;
}
.webdav-form {
  max-width: 560px;
}
.form-tip {
  color: var(--td-text-color-secondary);
  font-size: 12px;
}
</style>
