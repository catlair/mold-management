<template>
  <div class="settings-page">
    <t-card v-if="isWeb" class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="cloud" />
          <span>云端数据同步</span>
        </div>
      </template>
      <div class="action-group">
        <div class="action-buttons">
          <t-button theme="primary" :loading="webSyncing" @click="handleWebSync">
            <template #icon><t-icon name="refresh" /></template>
            从云端同步数据
          </t-button>
          <t-button
            variant="outline"
            :disabled="webPending === 0"
            :loading="webPushing"
            @click="handleWebPushPending"
          >
            <template #icon><t-icon name="upload" /></template>
            推送待同步数据{{ webPending > 0 ? `（${webPending}）` : '' }}
          </t-button>
          <t-button variant="outline" theme="warning" :loading="webRollbacking" @click="handleRollbackSync">
            <template #icon><t-icon name="rollback" /></template>
            回滚上次同步前快照
          </t-button>
        </div>
        <t-alert
          v-if="webPending > 0"
          class="web-pending-alert"
          :title="`有 ${webPending} 条本地变更尚未推送到云端（离线期间的增删改已排队，点「推送待同步数据」或任意一次同步成功后自动补推）`"
          theme="warning"
          :close-btn="false"
        />
        <div class="action-desc">
          <p>从 Supabase 云端拉取全部业务数据到本地浏览器（首次全量，之后按更新时间增量；手动同步为全量）。列表页读取本地缓存，同步后可看到其他设备的最新变更。</p>
          <p>断网时的增删改会先保存到本机并排队，「推送待同步数据」只上推不拉取；推送成功后其他设备即可看到。</p>
        </div>
      </div>
    </t-card>

    <t-card class="settings-card">
      <template #header>
        <div class="card-header">
          <t-icon name="system-update" />
          <span>软件更新</span>
        </div>
      </template>
      <div class="action-group">
        <div class="action-buttons">
          <t-button theme="primary" :loading="checkingUpdate" @click="handleCheckUpdate">
            <template #icon><t-icon name="refresh" /></template>
            检查更新
          </t-button>
        </div>
        <div class="action-desc">
          <p>点击检查是否有新版本可用。发现新版本后可自动下载并安装（桌面版安装包已签名校验）。</p>
        </div>
      </div>
    </t-card>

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
            <template #icon><t-icon name="download" /></template>
            导出完整数据包
          </t-button>
          <t-button theme="danger" variant="outline" @click="handleImportPackage" :loading="packageImporting">
            <template #icon><t-icon name="upload" /></template>
            导入完整数据包
          </t-button>
        </div>
        <div class="action-desc">
          <p>完整数据包包含数据库、全部附件和版本清单，适合换电脑、完整迁移和离线归档。</p>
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
            <template #icon><t-icon name="download" /></template>
            {{ group.label }}
          </t-button>
        </div>
        <div class="action-desc">
          <p>每组生成一个独立 Excel（如“冲头.xlsx”包含冲头信息、入库、领用、关联与库存汇总），不再把所有表放进一个文件。</p>
        </div>
      </div>
      <div class="action-group secondary-action-group">
        <div class="action-group-title">Excel 导入（可勾选要导入的工作表）</div>
        <div class="action-buttons">
          <t-button theme="warning" @click="handleImport" :loading="importing">
            <template #icon><t-icon name="upload" /></template>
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
          <t-tag theme="default" variant="light" class="path-tag" :title="dataPath || '加载中...'">
            <span class="path-text">{{ dataPath || '加载中...' }}</span>
          </t-tag>
        </div>
        <div class="path-actions">
          <t-button theme="primary" @click="handleSelectPath">
            <template #icon><t-icon name="folder-open" /></template>
            选择文件
          </t-button>
        </div>
      </div>
      <div class="action-desc">
        <p>选择一个 .db 数据库文件作为数据存储位置</p>
        <p>修改后需要重启应用才能生效</p>
      </div>
    </t-card>

    <t-card class="settings-card webdav-card">
      <template #header>
        <div class="card-header">
          <t-icon name="link" />
          <span>WebDAV 数据同步</span>
          <t-tag v-if="webdavConfig.credentialsConfigured" size="small" theme="success" variant="light" class="header-status-tag">
            {{ webdavConfig.usingDevelopmentConfig ? '开发配置' : '已加密保存' }}
          </t-tag>
        </div>
      </template>
      <t-alert
        title="本地数据库始终是运行时主数据；WebDAV 仅同步完整数据包快照。"
        theme="info"
        :closable="false"
        show-icon
        class="webdav-alert"
      />
      <div class="webdav-form">
        <div class="webdav-field">
          <label class="field-label">服务器地址</label>
          <t-input v-model="webdavForm.url" placeholder="https://example.com/dav/" clearable />
        </div>
        <div class="webdav-field">
          <label class="field-label">远端文件</label>
          <t-input v-model="webdavForm.remotePath" placeholder="mold-management.moldpkg" clearable />
        </div>
        <div class="webdav-field">
          <label class="field-label">已保存账户</label>
          <div class="credential-status-row">
            <t-tag :theme="webdavConfig.credentialsConfigured ? 'success' : 'default'">
              {{ webdavConfig.usernameMasked || '尚未配置' }}
            </t-tag>
            <span class="form-tip">填写下面两项会替换已保存凭据，留空则保持不变</span>
          </div>
        </div>
        <div class="webdav-field">
          <label class="field-label">新账户</label>
          <t-input v-model="webdavForm.username" autocomplete="off" placeholder="留空保持现有账户" clearable />
        </div>
        <div class="webdav-field">
          <label class="field-label">新应用密码</label>
          <t-input
            v-model="webdavForm.password"
            type="password"
            autocomplete="new-password"
            placeholder="留空保持现有密码"
            clearable
          />
        </div>
        <div class="webdav-field">
          <label class="field-label">自动同步</label>
          <div class="sync-policy-row">
            <t-checkbox v-model="webdavForm.autoUploadOnStart">启动后上传</t-checkbox>
            <t-checkbox v-model="webdavForm.autoUploadOnExit">退出时上传</t-checkbox>
          </div>
        </div>
      </div>
      <div class="action-buttons webdav-actions">
        <t-button theme="primary" :loading="webdavSaving" :disabled="webdavWriteBusy && !webdavSaving" @click="handleSaveWebdav">
          <template #icon><t-icon name="check" /></template>
          保存配置
        </t-button>
        <t-button :loading="webdavTesting" @click="handleTestWebdav">
          <template #icon><t-icon name="link" /></template>
          测试连接
        </t-button>
        <t-button
          theme="success"
          variant="outline"
          :loading="webdavUploading"
          :disabled="webdavWriteBusy && !webdavUploading"
          @click="handleWebdavUpload(false)"
        >
          <template #icon><t-icon name="upload" /></template>
          上传当前数据
        </t-button>
        <t-button
          theme="warning"
          variant="outline"
          :loading="webdavDownloading"
          :disabled="webdavWriteBusy && !webdavDownloading"
          @click="handleWebdavDownload"
        >
          <template #icon><t-icon name="download" /></template>
          下载并恢复
        </t-button>
      </div>
      <div v-if="webdavStatus" class="webdav-status" aria-live="polite">
        <t-descriptions :column="2" bordered size="small">
          <t-descriptions-item label="远端状态">
            <t-tag :theme="webdavStatus.exists ? 'success' : 'default'">
              {{ webdavStatus.exists ? '已有同步快照' : '尚无远端快照' }}
            </t-tag>
          </t-descriptions-item>
          <t-descriptions-item label="文件大小">{{ formatBytes(webdavStatus.size) }}</t-descriptions-item>
          <t-descriptions-item label="最后修改">{{ webdavStatus.lastModified || '—' }}</t-descriptions-item>
          <t-descriptions-item label="ETag"><span class="etag-text">{{ webdavStatus.etag || '—' }}</span></t-descriptions-item>
        </t-descriptions>
      </div>
      <div class="action-desc">
        <p>账户与应用密码由 Rust 后端保存到当前系统安全凭据库（Windows 凭据管理器 / macOS 钥匙串 / Linux Secret Service）；页面不会读取或显示已保存的密码。Linux 无 Secret Service 时不会降级为明文保存。</p>
        <p>上传遇到远端变化时会停止并提示确认，下载恢复前自动创建本地联合备份。</p>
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
        <div class="backup-field">
          <label class="field-label">备份目录</label>
          <div class="backup-path-row">
            <t-tag
              theme="default"
              variant="light"
              class="path-tag"
              :title="backupConfig.effectiveBackupDir || '加载中...'"
            >
              <span class="path-text">{{ backupConfig.effectiveBackupDir || '加载中...' }}</span>
            </t-tag>
            <t-button size="small" @click="handleSelectBackupDir">更改</t-button>
            <t-button size="small" theme="default" variant="outline" @click="resetBackupDir">恢复默认</t-button>
          </div>
        </div>
        <div class="backup-field">
          <label class="field-label">备份策略</label>
          <div class="backup-policy-row">
            <t-tag theme="success" variant="light">启动时自动备份</t-tag>
            <t-tag theme="success" variant="light" class="backup-policy-tag">退出时自动备份</t-tag>
          </div>
        </div>
      </div>
      <div class="action-desc">
        <p>每次备份生成一个单文件 ZIP（包含 Excel 与全部附件），备份记录按保留份数自动清理。</p>
      </div>
      <div class="action-buttons backup-action">
        <t-button theme="primary" @click="handleBackupNow" :loading="backingUp">
          <template #icon><t-icon name="file-copy" /></template>
          立即备份
        </t-button>
      </div>
    </t-card>

    <t-card class="settings-card backup-records-card">
      <template #header>
        <div class="card-header">
          <t-icon name="file" />
          <span>备份记录</span>
          <t-button size="small" variant="outline" class="refresh-button" @click="loadBackups">刷新</t-button>
        </div>
      </template>
      <div class="backup-table-scroll">
        <ConfigurableTTable table-id="settings.backups" :data="backups" class="backup-table">
          <ConfigurableTable field="backup_time" title="备份时间" width="24%" min-width="140" />
          <ConfigurableTable field="backup_reason" title="备份原因" width="18%" min-width="100" />
          <ConfigurableTable field="backup_md5" title="MD5" width="34%" min-width="200" />
          <ConfigurableTable title="锁定" width="10%" min-width="64">
            <template #default="{ row, rowIndex }">
              <t-button size="small" :theme="row.locked ? 'warning' : 'default'" variant="text" @click="handleToggleLock(rowIndex)">
                <template #icon><t-icon :name="row.locked ? 'lock-on' : 'lock-off'" /></template>
              </t-button>
            </template>
          </ConfigurableTable>
          <ConfigurableTable title="操作" width="14%" min-width="96" class-name="operation-column backup-operation-column" header-class-name="operation-column backup-operation-column">
            <template #default="{ row }">
              <t-button size="small" theme="warning" variant="outline" @click="handleRestore(row)">恢复</t-button>
            </template>
          </ConfigurableTable>
        </ConfigurableTTable>
      </div>
      <div v-if="backups.length === 0" class="backup-empty">
        暂无备份记录
      </div>
    </t-card>

    <t-dialog attach="body" v-model:visible="importDialogVisible" header="选择要导入的工作表" width="min(92vw, 520px)" :close-on-overlay-click="false">
      <div class="import-sheet-tip">该 Excel 中包含以下业务表，勾选后将整表替换对应数据（库存汇总为系统计算表，默认不导入）：</div>
      <t-checkbox-group v-model="selectedSheets" class="import-sheet-group">
        <t-checkbox v-for="sheet in availableSheets" :key="sheet.name" :value="sheet" class="import-sheet-item">
          <span class="import-sheet-name">
            {{ sheet.matchedByHeader ? `${sheet.name}（识别为${sheet.table}）` : sheet.table }}
          </span>
          <span class="import-sheet-meta">
            {{ sheet.rowCount }} 行
            <t-tag v-if="sheet.systemCalculated" size="small" theme="default" variant="light" class="import-sheet-tag">系统计算表</t-tag>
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
import { computed, ref, onMounted, onBeforeUnmount } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog, alertDialog } from '../utils/dialog'
import { save, open } from '@tauri-apps/plugin-dialog'
import {
  dataApi,
  settingsApi,
  backupApi,
  webdavApi,
  EXPORT_GROUPS,
  type ExcelSheetInfo,
  type ExcelSheetSelection,
  type WebDavConfigView,
  type WebDavRemoteStatus,
} from '../api'
import { isUserCancellation, showDetailedError } from '../utils/errorFeedback'
import { checkAndPrompt } from '../composables/useUpdater'
import { isTauriEnvironment } from '../api'
import { webSyncFromSupabase, webPushPending } from '../api/web/sync'
import { pendingCount } from '../api/web/outbox'
import { restoreSyncBackup } from '../api/web/cache'


const isWeb = !isTauriEnvironment()
const webSyncing = ref(false)
const webRollbacking = ref(false)
// 待同步队列（离线写入的本地变更）：显示积压条数 + 手动补推按钮
const webPending = ref(0)
const webPushing = ref(false)

function loadWebPending() {
  webPending.value = pendingCount()
}

async function handleWebPushPending() {
  if (webPending.value === 0) {
    MessagePlugin.info('没有待推送的本地变更')
    return
  }
  webPushing.value = true
  try {
    const result = await webPushPending()
    loadWebPending()
    if (result.flushed > 0 && result.remaining > 0) {
      MessagePlugin.warning(`已推送 ${result.flushed} 条到云端，仍有 ${result.remaining} 条待重试（云端不可用或拒绝）`)
    } else if (result.flushed > 0) {
      MessagePlugin.success(`已推送 ${result.flushed} 条本地变更到云端`)
    } else {
      MessagePlugin.warning('推送失败：云端不可用或拒绝了变更，请检查网络后重试')
    }
  } catch (error) {
    showDetailedError('推送待同步数据', error, '请确认网络与云端可用。')
  } finally {
    webPushing.value = false
  }
}

async function handleWebSync() {
  webSyncing.value = true
  try {
    // 手动同步用全量：可对账云端删除（增量拉不到被删除的行）。
    const result = await webSyncFromSupabase({ force: true })
    MessagePlugin.success(`同步完成，共 ${result.total} 条数据`)
  } catch (error) {
    showDetailedError('从云端同步数据', error)
  } finally {
    webSyncing.value = false
  }
}

// C-2：force 全量同步前会自动备份本地持库；此按钮回滚到最近一次同步前快照（撤销误同步覆盖）。
async function handleRollbackSync() {
  try {
    await confirmDialog({
      header: '回滚本地数据',
      body: '将本地持库回滚到最近一次「从云端同步」之前的状态，可撤销误操作导致的同步覆盖。云端数据不受影响。',
      confirmText: '确认回滚',
      cancelText: '取消',
    })
  } catch {
    return
  }
  webRollbacking.value = true
  try {
    const result = await restoreSyncBackup()
    if (!result) {
      MessagePlugin.info('暂无可回滚的快照（尚未进行过全量同步）')
      return
    }
    // snapshotId 形如 sync-1724580000000（Unix 毫秒），必须转数字再构造 Date，否则 Invalid Date
    const time = new Date(Number(result.snapshotId.replace('sync-', ''))).toLocaleString()
    MessagePlugin.success(`已回滚到 ${time} 的快照（${result.tableCount} 表 ${result.rowCount} 行）`)
    // 通知各列表页刷新本地数据
    window.dispatchEvent(new CustomEvent('mold:data-synced', { detail: { total: result.rowCount } }))
  } catch (error) {
    showDetailedError('回滚本地数据', error)
  } finally {
    webRollbacking.value = false
  }
}

const checkingUpdate = ref(false)

async function handleCheckUpdate() {
  checkingUpdate.value = true
  try {
    const hasUpdate = await checkAndPrompt(false)
    if (!hasUpdate) {
      MessagePlugin.info('当前已是最新版本')
    }
  } catch (error) {
    showDetailedError('检查更新', error)
  } finally {
    checkingUpdate.value = false
  }
}

const exportGroups = EXPORT_GROUPS
const exportingGroup = ref('')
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
const webdavSaving = ref(false)
const webdavTesting = ref(false)
const webdavUploading = ref(false)
const webdavDownloading = ref(false)
const webdavWriteBusy = computed(
  () => webdavSaving.value || webdavUploading.value || webdavDownloading.value
)
const webdavStatus = ref<WebDavRemoteStatus | null>(null)
const webdavConfig = ref<WebDavConfigView>({
  url: '',
  remotePath: 'mold-management.moldpkg',
  usernameMasked: '',
  credentialsConfigured: false,
  credentialStore: '',
  usingDevelopmentConfig: false,
  autoUploadOnStart: false,
  autoUploadOnExit: false,
  lastEtag: null,
  lastUploadedAt: null,
  lastDownloadedAt: null,
})
const webdavForm = ref({
  url: '',
  remotePath: 'mold-management.moldpkg',
  username: '',
  password: '',
  autoUploadOnStart: false,
  autoUploadOnExit: false,
})

onMounted(async () => {
  if (isWeb) {
    loadWebPending()
    window.addEventListener('mold:data-synced', loadWebPending)
  }
  try {
    const result = await settingsApi.getDataPath()
    dataPath.value = result as string
  } catch (error) {
    showDetailedError('加载数据文件路径', error)
  }
  await loadBackupConfig()
  await loadBackups()
  await loadWebdavConfig()
})

onBeforeUnmount(() => {
  if (isWeb) window.removeEventListener('mold:data-synced', loadWebPending)
})

async function loadWebdavConfig() {
  try {
    const config = await webdavApi.getConfig()
    webdavConfig.value = config
    webdavForm.value = {
      url: config.url,
      remotePath: config.remotePath || 'mold-management.moldpkg',
      username: '',
      password: '',
      autoUploadOnStart: config.autoUploadOnStart,
      autoUploadOnExit: config.autoUploadOnExit,
    }
  } catch (error) {
    showDetailedError('加载 WebDAV 配置', error)
  }
}

async function handleSaveWebdav() {
  const username = webdavForm.value.username.trim()
  const password = webdavForm.value.password
  if ((username && !password) || (!username && password)) {
    MessagePlugin.warning('更新凭据时必须同时填写账户和应用密码')
    return
  }
  webdavSaving.value = true
  try {
    await webdavApi.setConfig({
      url: webdavForm.value.url.trim(),
      remotePath: webdavForm.value.remotePath.trim(),
      username: username || undefined,
      password: password || undefined,
      autoUploadOnStart: webdavForm.value.autoUploadOnStart,
      autoUploadOnExit: webdavForm.value.autoUploadOnExit,
    })
    webdavForm.value.username = ''
    webdavForm.value.password = ''
    await loadWebdavConfig()
    MessagePlugin.success('WebDAV 配置已加密保存')
  } catch (error) {
    showDetailedError('保存 WebDAV 配置', error)
  } finally {
    webdavSaving.value = false
  }
}

async function handleTestWebdav() {
  webdavTesting.value = true
  try {
    webdavStatus.value = await webdavApi.testConnection()
    MessagePlugin.success(webdavStatus.value.exists ? '连接成功，远端已有同步快照' : '连接成功，远端尚无同步快照')
  } catch (error) {
    showDetailedError('测试 WebDAV 连接', error, '请检查 HTTPS 地址、账户与应用密码，并确认 WebDAV 服务可用。')
  } finally {
    webdavTesting.value = false
  }
}

async function handleWebdavUpload(forceOverwrite: boolean) {
  webdavUploading.value = true
  try {
    const result = await webdavApi.upload(forceOverwrite)
    MessagePlugin.success(`上传成功，数据包 ${formatBytes(result.size)}`)
    await loadWebdavConfig()
    webdavStatus.value = await webdavApi.getStatus()
  } catch (error) {
    const reason = String(error || '')
    if (!forceOverwrite && reason.includes('WEBDAV_CONFLICT|')) {
      try {
        await confirmDialog({
          body: `${reason.split('|').slice(1).join('|')}\n\n强制覆盖会替换远端快照，确定继续？`,
          header: '远端数据冲突',
          theme: 'warning',
          confirmText: '强制覆盖远端',
          cancelText: '取消',
        })
        webdavUploading.value = false
        await handleWebdavUpload(true)
        return
      } catch {
        return
      }
    }
    if (!forceOverwrite && reason.includes('WEBDAV_LEGACY_MANIFEST|')) {
      try {
        await confirmDialog({
          body: `${reason.split('|').slice(1).join('|')}\n\n上传将用新版格式替换该远端快照，确定继续？`,
          header: '远端快照为旧版本格式',
          theme: 'warning',
          confirmText: '强制覆盖远端',
          cancelText: '取消',
        })
        webdavUploading.value = false
        await handleWebdavUpload(true)
        return
      } catch {
        return
      }
    }
    showDetailedError('上传 WebDAV 数据快照', error, '请先测试连接；若远端已变化，建议先下载确认再上传。')
  } finally {
    webdavUploading.value = false
  }
}

async function handleWebdavDownload() {
  try {
    await confirmDialog({
      body: '下载远端完整数据包将替换当前数据库和全部附件。系统会先创建本地联合备份，确定继续？',
      header: '确认从 WebDAV 恢复',
      theme: 'warning',
      confirmText: '下载并恢复',
      cancelText: '取消',
    })
  } catch {
    return
  }
  webdavDownloading.value = true
  try {
    await webdavApi.download()
    MessagePlugin.success('下载恢复成功，SHA-256 校验通过')
    window.location.reload()
  } catch (error) {
    showDetailedError('下载并恢复 WebDAV 数据', error, '请确认远端快照完整；本地数据不会在下载或校验失败时被替换。')
  } finally {
    webdavDownloading.value = false
  }
}

function formatBytes(size: number | null | undefined) {
  if (size == null) return '—'
  if (size < 1024) return `${size} B`
  if (size < 1024 * 1024) return `${(size / 1024).toFixed(1)} KB`
  if (size < 1024 * 1024 * 1024) return `${(size / 1024 / 1024).toFixed(1)} MB`
  return `${(size / 1024 / 1024 / 1024).toFixed(2)} GB`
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
    const result = await backupApi.toggleLock(index)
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
      theme: 'warning',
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
    await dataApi.exportPackage(filePath)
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
      body: '完整数据包将同时替换当前 Excel 和全部附件。当前数据集会先创建联合备份，确定继续？',
      header: '确认导入完整数据包',
      theme: 'warning',
      confirmText: '确定导入',
      cancelText: '取消',
    })
    const result = await dataApi.importPackage(filePath as string)
    const statsText = Object.entries(result.stats)
      .map(([name, count]) => `${name}: ${count} 条`)
      .join('\n')
    await alertDialog({
      body: `完整数据包导入成功！\n附件：${result.attachmentCount} 个\n\n${statsText}`,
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
      theme: 'warning',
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
      body: `确定将数据文件切换到：\n${newPath}\n\n修改后需要重启应用才能生效。`,
      header: '确认修改',
      theme: 'warning',
      confirmText: '确定',
      cancelText: '取消',
    })

    const result = await settingsApi.setDataPath(newPath)
    if (result.success) {
      dataPath.value = result.filePath
      MessagePlugin.success('数据文件已更新，请重启应用')
    }
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('切换数据文件', error)
  }
}
</script>

<style scoped>
.settings-page {
  width: 100%;
  height: 100%;
  min-height: 0;
  overflow: auto;
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  grid-auto-rows: max-content;
  align-content: start;
  gap: 14px;
  padding: 1px;
  box-sizing: border-box;
  scrollbar-gutter: stable;
}

.settings-card {
  min-width: 0;
  margin: 0;
}

.settings-card :deep(.t-card__header) {
  padding: 13px 16px;
}

.settings-card :deep(.t-card__body) {
  padding: 14px 16px;
  overflow: visible;
}

.backup-records-card :deep(.t-card__body) {
  overflow: hidden;
}

.card-header {
  display: flex;
  align-items: center;
  gap: 8px;
  color: var(--text-primary);
  font-size: 15px;
  font-weight: 600;
}

.action-group {
  display: grid;
  gap: 8px;
}

.secondary-action-group {
  margin-top: 16px;
  padding-top: 14px;
  border-top: 1px solid var(--border);
}

.action-group-title {
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 600;
}

.action-buttons {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-bottom: 2px;
}

.backup-action {
  margin-top: 10px;
  margin-bottom: 0;
}

.action-desc {
  color: var(--text-muted);
  font-size: 12px;
  line-height: 1.65;
}

.action-desc p {
  margin: 0;
}

.web-pending-alert {
  margin-bottom: 10px;
}


.path-config {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 10px;
}

.current-path {
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 8px;
}

.label {
  flex-shrink: 0;
  color: var(--text-secondary);
  font-size: 13px;
}

.path-tag {
  min-width: 0;
  max-width: min(400px, 100%);
  overflow: hidden;
  justify-content: flex-start;
  font-family: "Cascadia Mono", "Segoe UI Mono", monospace;
  font-size: 12px;
}

.path-text {
  display: block;
  min-width: 0;
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.path-actions {
  flex-shrink: 0;
}

.settings-card :deep(.t-form-item) {
  margin-bottom: 12px;
}

.settings-card :deep(.t-form-item:last-child) {
  margin-bottom: 0;
}

.backup-config {
  margin-bottom: 0;
}

.header-status-tag {
  margin-left: auto;
}

.webdav-alert {
  margin-bottom: 14px;
}

.webdav-form {
  max-width: 760px;
}

.webdav-form :deep(.t-input) {
  max-width: 560px;
}

.credential-status-row,
.sync-policy-row {
  min-width: 0;
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}

.webdav-actions {
  margin-top: 4px;
  margin-bottom: 12px;
}

.webdav-status {
  margin-bottom: 12px;
}

.etag-text {
  display: inline-block;
  max-width: 320px;
  overflow: hidden;
  color: var(--text-secondary);
  font-family: "Cascadia Mono", "Segoe UI Mono", monospace;
  font-size: 12px;
  text-overflow: ellipsis;
  vertical-align: bottom;
  white-space: nowrap;
}

.form-tip {
  margin-left: 10px;
  color: var(--text-muted);
  font-size: 12px;
}

.backup-path-row {
  min-width: 0;
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.backup-path-row .path-tag {
  flex: 1 1 220px;
}

.backup-policy-tag {
  margin-left: 8px;
}

.refresh-button {
  margin-left: auto;
}

.backup-table-scroll {
  width: 100%;
  overflow: auto;
  overscroll-behavior: contain;
  scrollbar-gutter: stable;
  scrollbar-width: thin;
  scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
}

.backup-table {
  width: 100%;
  min-width: 600px;
}

.backup-table-scroll :deep(.t-table) {
  width: 100%;
  min-width: 600px;
}

.backup-table-scroll :deep(.t-table__th.t-table__fixed-right),
.backup-table-scroll :deep(.t-table__td.t-table__fixed-right) {
  border-left: 1px solid var(--border);
}

.backup-empty {
  padding: 20px;
  color: var(--text-muted);
  text-align: center;
}

.import-sheet-tip {
  color: var(--text-secondary);
  font-size: 13px;
  margin-bottom: 10px;
}

.import-sheet-group {
  display: grid;
  grid-template-columns: 1fr;
  gap: 4px 12px;
  max-height: 320px;
  overflow: auto;
  padding: 2px;
}

.import-sheet-item {
  height: 34px;
  margin-right: 0;
}

.import-sheet-name {
  color: var(--text-primary);
}

.import-sheet-meta {
  margin-left: 8px;
  color: var(--text-muted);
  font-size: 12px;
}

.import-sheet-tag {
  margin-left: 6px;
}

.export-group-button {
  min-width: 88px;
}

@media (min-width: 1100px) {
  .backup-records-card {
    grid-column: 1 / -1;
  }
}
</style>
