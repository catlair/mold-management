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
            <t-icon name="download" />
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

    <t-alert v-if="isWeb" theme="info" title="浏览器版本：数据备份/恢复采用 JSON 备份（Supabase 云端为真源），并支持基于浏览器 IndexedDB 的自动备份与备份记录（仅存于本机）。桌面端专属的「数据文件配置」与 WebDAV 同步不可用。Excel 导入/导出与完整数据包备份可用。" class="webdav-alert" />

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
            <t-icon name="refresh" />
            从云端同步数据
          </t-button>
          <t-button
            variant="outline"
            :disabled="webPending === 0"
            :loading="webPushing"
            @click="handleWebPushPending"
          >
            <t-icon name="upload" />
            推送待同步数据{{ webPending > 0 ? `（${webPending}）` : '' }}
          </t-button>
          <t-button variant="outline" theme="warning" :loading="webRollbacking" @click="handleRollbackSync">
            <t-icon name="rollback" />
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
          <p>从 Supabase 云端拉取全部业务数据到本地浏览器（首次全量，之后按更新时间增量；手动同步为全量并自动补推本地待同步变更）。列表页读取本地缓存，同步后可看到其他设备的最新变更。</p>
          <p>断网时的增删改会先保存到本机并排队，「推送待同步数据」只上推不拉取；推送成功后其他设备即可看到。「回滚」将本地缓存退回最近一次全量同步之前的状态，不影响云端。</p>
        </div>
      </div>
    </t-card>

    <t-card v-if="!isWeb" class="settings-card">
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

    <t-card v-if="!isWeb" class="settings-card webdav-card">
      <template #header>
        <div class="card-header">
          <t-icon name="link" />
          <span>WebDAV 数据同步</span>
          <t-tag v-if="webdavConfig.credentialsConfigured" size="small" theme="success" class="header-status-tag">
            {{ webdavConfig.usingDevelopmentConfig ? '开发配置' : '已加密保存' }}
          </t-tag>
        </div>
      </template>
      <t-alert
        title="本地数据库始终是运行时主数据；WebDAV 仅同步完整数据包快照。"
        theme="info"
        :close-btn="false"
        class="webdav-alert"
      />
      <t-form label-width="118px" class="webdav-form">
        <t-form-item label="服务器地址">
          <t-input v-model="webdavForm.url" placeholder="https://example.com/dav/" clearable />
        </t-form-item>
        <t-form-item label="远端文件">
          <t-input v-model="webdavForm.remotePath" placeholder="mold-management.moldpkg" clearable />
        </t-form-item>
        <t-form-item label="已保存账户">
          <div class="credential-status-row">
            <t-tag :theme="webdavConfig.credentialsConfigured ? 'success' : 'info'">
              {{ webdavConfig.usernameMasked || '尚未配置' }}
            </t-tag>
            <span class="form-tip">填写下面两项会替换已保存凭据，留空则保持不变</span>
          </div>
        </t-form-item>
        <t-form-item label="新账户">
          <t-input v-model="webdavForm.username" autocomplete="off" placeholder="留空保持现有账户" clearable />
        </t-form-item>
        <t-form-item label="新应用密码">
          <t-input
            v-model="webdavForm.password"
            type="password"
            autocomplete="new-password"
            placeholder="留空保持现有密码"
            show-password
            clearable
          />
        </t-form-item>
        <t-form-item label="自动同步">
          <div class="sync-policy-row">
            <t-checkbox v-model="webdavForm.autoUploadOnStart">启动后上传</t-checkbox>
            <t-checkbox v-model="webdavForm.autoUploadOnExit">退出时上传</t-checkbox>
          </div>
        </t-form-item>
      </t-form>
      <div class="action-buttons webdav-actions">
        <t-button theme="primary" :loading="webdavSaving" :disabled="webdavWriteBusy && !webdavSaving" @click="handleSaveWebdav">
          <t-icon name="check" />
          保存配置
        </t-button>
        <t-button variant="outline" :loading="webdavTesting" @click="handleTestWebdav">
          <t-icon name="link" />
          测试连接
        </t-button>
        <t-button
          theme="success"
          variant="outline"
          :loading="webdavUploading"
          :disabled="webdavWriteBusy && !webdavUploading"
          @click="handleWebdavUpload(false)"
        >
          <t-icon name="upload" />
          上传当前数据
        </t-button>
        <t-button
          theme="warning"
          variant="outline"
          :loading="webdavDownloading"
          :disabled="webdavWriteBusy && !webdavDownloading"
          @click="handleWebdavDownload"
        >
          <t-icon name="download" />
          下载并恢复
        </t-button>
      </div>
      <div v-if="webdavStatus" class="webdav-status" aria-live="polite">
        <t-descriptions :column="2" border size="small">
          <t-descriptions-item label="远端状态">
            <t-tag :theme="webdavStatus.exists ? 'success' : 'info'">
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

    <t-card v-if="!isWeb" class="settings-card webdav-card">
      <template #header>
        <div class="card-header">
          <t-icon name="desktop" />
          <span>Supabase 云端同步</span>
          <t-tag v-if="supabaseConfig.configured" size="small" theme="success" class="header-status-tag">
            已配置
          </t-tag>
          <t-tag v-else size="small" theme="info" class="header-status-tag">
            未配置
          </t-tag>
        </div>
      </template>
      <t-alert
        title="Supabase Postgres 为云端真源；本地 SQLite 始终保留完整副本（云端不可用时本地数据仍可用）。附件存 Storage，本地同步保留。"
        theme="success"
        :close-btn="false"
        class="webdav-alert"
      />
      <!-- 离线模式：完全离线使用，云端读写全部暂停（本地读写/outbox 入队照常） -->
      <div class="auth-status-row offline-row">
        <t-tag :theme="offlineMode ? 'warning' : 'default'" size="medium">
          {{ offlineMode ? '离线模式：已断开云端（本地照常使用，退出后自动补推）' : '在线模式：自动与云端同步' }}
        </t-tag>
        <t-button
          size="small"
          :theme="offlineMode ? 'primary' : 'default'"
          variant="outline"
          :loading="offlineSwitching"
          @click="toggleOfflineMode"
        >
          <template #icon><t-icon :name="offlineMode ? 'cloud' : 'cloud-off'" /></template>
          {{ offlineMode ? '退出离线模式' : '切换为离线版本' }}
        </t-button>
      </div>
      <t-alert
        v-if="offlineMode"
        title="离线模式说明：所有新增/编辑/删除只保存在本机并进入待推送队列；云端同步、手动拉取、补推与更新检查全部暂停。退出离线模式后会自动把队列中的变更补推到云端。适合完全断网或不想联网的场景。"
        theme="warning"
        :close-btn="false"
        class="webdav-alert"
      />
      <div class="auth-status-row">
        <t-tag :theme="loggedIn ? 'success' : 'default'" size="medium">
          {{ loggedIn ? `已登录：${email}` : '未登录（仅本地数据可用，云端同步已暂停）' }}
        </t-tag>
        <t-button
          v-if="loggedIn"
          size="small"
          theme="default"
          variant="outline"
          @click="handleLogout"
        >
          <template #icon><t-icon name="poweroff" /></template>
          退出登录
        </t-button>
        <t-button
          v-else
          size="small"
          theme="primary"
          @click="goLogin"
        >
          <template #icon><t-icon name="login" /></template>
          去登录
        </t-button>
      </div>
      <t-form label-width="118px" class="webdav-form">
        <t-form-item label="项目地址">
          <t-input v-model="supabaseForm.url" placeholder="https://xxxx.supabase.co" clearable />
        </t-form-item>
        <t-form-item label="Service Key">
          <t-input
            v-model="supabaseForm.serviceKey"
            type="password"
            autocomplete="new-password"
            placeholder="service_role / secret key（后端双写用，仅存本地配置）"
            clearable
          />
        </t-form-item>
      </t-form>
      <div class="action-buttons webdav-actions">
        <t-button theme="primary" :loading="supabaseSaving" @click="handleSaveSupabase">
          <t-icon name="check" />
          保存配置
        </t-button>
        <t-button variant="outline" :loading="supabaseTesting" @click="handleTestSupabase">
          <t-icon name="link" />
          测试连接
        </t-button>
        <t-button
          theme="warning"
          variant="outline"
          :loading="supabasePulling"
          @click="handlePullSupabase"
        >
          <t-icon name="download" />
          拉取云端到本地
        </t-button>
        <t-button
          variant="outline"
          :disabled="supabasePending === 0"
          :loading="supabaseRetrying"
          @click="handleRetrySupabaseOutbox"
        >
          <t-icon name="refresh" />
          补推待同步
        </t-button>
      </div>
      <div v-if="supabasePending > 0" class="webdav-status" aria-live="polite">
        <t-alert
          :title="`有 ${supabasePending} 条本地变更尚未推送到云端（云端不可用时自动排队，网络恢复后点「补推待同步」或重启应用会自动重试）`"
          theme="warning"
          :close-btn="false"
        />
      </div>
      <div v-if="supabaseDead > 0" class="webdav-status" aria-live="polite">
        <t-alert
          :title="`有 ${supabaseDead} 条本地变更多次推送失败已停止自动重试！本地数据仍保留，但云端没有这些数据——请检查网络/登录状态后重新操作这些记录，或在 Supabase 控制台核对失败原因`"
          theme="error"
          :close-btn="false"
        />
      </div>
      <div v-if="supabaseTestResult" class="webdav-status" aria-live="polite">
        <t-descriptions :column="2" border size="small">
          <t-descriptions-item label="连接状态">
            <t-tag :theme="supabaseTestResult.success ? 'success' : 'danger'">
              {{ supabaseTestResult.success ? '连接成功' : '连接失败' }}
            </t-tag>
          </t-descriptions-item>
          <t-descriptions-item label="云端螺丝数">
            {{ supabaseTestResult.screwCount ?? '—' }}
          </t-descriptions-item>
        </t-descriptions>
      </div>
      <div class="action-desc">
        <p>双写模式：桌面端每次保存数据同时写入本地 SQLite 与云端 Supabase；云端不可用时本地写入不中断，恢复后自动补推。Service Key 保存在本地配置（.dev / 配置目录），不会暴露到公开客户端。</p>
      </div>
    </t-card>

    <t-card v-if="!isWeb" class="settings-card">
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
          <t-tag v-if="isWeb" size="small" theme="info" class="header-status-tag">IndexedDB 本机存储</t-tag>
        </div>
      </template>
      <div v-if="!isWeb" class="backup-config">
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
      <div v-else class="backup-config">
        <t-form label-width="120px">
          <t-form-item label="自动备份">
            <t-switch v-model="webBackupForm.enabled" />
          </t-form-item>
          <t-form-item label="备份间隔">
            <t-input-number
              v-model="webBackupForm.intervalHours"
              :min="1"
              :max="744"
              :step="1"
              theme="column"
              suffix="小时"
            />
          </t-form-item>
          <t-form-item label="保留份数">
            <t-input-number
              v-model="webBackupForm.keepCount"
              :min="1"
              :max="200"
              :step="1"
              theme="column"
              suffix="份"
            />
          </t-form-item>
          <t-form-item label="备份策略">
            <t-tag theme="success">登录同步成功后自动备份</t-tag>
            <t-tag theme="success" class="backup-policy-tag">按间隔自动备份</t-tag>
          </t-form-item>
        </t-form>
        <div class="action-buttons backup-action">
          <t-button theme="primary" variant="outline" :loading="savingWebBackupConfig" @click="handleSaveWebBackupConfig">
            <t-icon name="check" />
            保存配置
          </t-button>
        </div>
      </div>
      <div class="action-desc">
        <template v-if="!isWeb">
          <p>每次备份生成一个单文件 ZIP（包含 Excel 与全部附件），备份记录按保留份数自动清理。</p>
        </template>
        <template v-else>
          <p>快照保存到浏览器 IndexedDB（仅本机），包含全部业务表数据（不含附件）；内容未变化时自动跳过，超出保留份数自动清理最旧的未锁定记录。</p>
          <p>清除浏览器站点数据会删除这些快照，重要节点请配合「导出完整数据包」留存文件副本。</p>
        </template>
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
            :title="isWeb ? '校验值' : 'MD5'"
            :width="isWeb ? '20%' : '34%'"
            min-width="120"
            show-overflow="tooltip"
          />
          <ConfigurableTable
            v-if="isWeb"
            field="row_count"
            title="数据行数"
            width="12%"
            min-width="80"
            align="center"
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
                <t-button v-if="isWeb && !row.locked" size="small" theme="danger" variant="outline" @click="handleDeleteBackup(row)">删除</t-button>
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
import { computed, ref, onMounted, onBeforeUnmount } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { confirmDialog, alertDialog } from '../utils/dialog'
import { save, open } from '@tauri-apps/plugin-dialog'
import {
  dataApi,
  settingsApi,
  backupApi,
  webdavApi,
  supabaseApi,
  allowDeleteApi,
  EXPORT_GROUPS,
  type ExcelSheetInfo,
  type ExcelSheetSelection,
  type WebDavConfigView,
  type WebDavRemoteStatus,
  type SupabaseConfigView,
  type SupabaseTestResult,
} from '../api'
import { isUserCancellation, showDetailedError } from '../utils/errorFeedback'
import { useAuthSession } from '../composables/useAuthSession'
import { isTauriEnvironment, offlineModeApi } from '../api'
import { pickWebFile, downloadBlob } from '../api/web/fileDialog'
import { webExportBackup, webParseBackup, webRestoreBackup } from '../api/web/backup'
import { exportGroupXlsx, parseXlsxFile, importXlsxRows } from '../api/web/excel'
import { webSyncFromSupabase, webPushPending } from '../api/web/sync'
import { pendingCount } from '../api/web/outbox'
import { restoreSyncBackup } from '../api/web/cache'


const isWeb = !isTauriEnvironment()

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
// Web 端自动备份配置（IndexedDB 快照；配置存 localStorage）
const savingWebBackupConfig = ref(false)
const webBackupForm = ref({ enabled: true, intervalHours: 12, keepCount: 10 })
// Web 端云端同步：手动全量拉取 / 仅推送待同步队列 / 回滚同步前快照
const webSyncing = ref(false)
const webPushing = ref(false)
const webRollbacking = ref(false)
const webPending = ref(0)

function loadWebPending() {
  webPending.value = pendingCount()
}

async function handleWebSync() {
  webSyncing.value = true
  try {
    const result = await webSyncFromSupabase({ force: true })
    MessagePlugin.success(`同步完成，共 ${result.total} 条数据`)
  } catch (error) {
    showDetailedError('从云端同步数据', error)
  } finally {
    loadWebPending()
    webSyncing.value = false
  }
}

async function handleWebPushPending() {
  if (webPending.value === 0) {
    MessagePlugin.info('没有待推送的本地变更')
    return
  }
  webPushing.value = true
  try {
    const result = await webPushPending()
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
    loadWebPending()
    webPushing.value = false
  }
}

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
    const time = new Date(Number(result.snapshotId.replace('sync-', ''))).toLocaleString()
    MessagePlugin.success(`已回滚到 ${time} 的快照（${result.tableCount} 表 ${result.rowCount} 行）`)
    window.dispatchEvent(new CustomEvent('mold:data-synced', { detail: { total: result.rowCount } }))
  } catch (error) {
    showDetailedError('回滚本地数据', error)
  } finally {
    webRollbacking.value = false
  }
}
const importDialogVisible = ref(false)
const importSourcePath = ref('')
const webExcelFile = ref<File | null>(null)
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

// ---- 离线模式（完全离线使用） ----
const offlineMode = ref(false)
const offlineSwitching = ref(false)

async function loadOfflineMode() {
  try {
    offlineMode.value = await offlineModeApi.get()
  } catch {
    offlineMode.value = false
  }
}

async function toggleOfflineMode() {
  if (offlineSwitching.value) return
  offlineSwitching.value = true
  const target = !offlineMode.value
  try {
    await offlineModeApi.set(target)
    offlineMode.value = target
    if (target) {
      MessagePlugin.success('已切换为离线版本：本地照常使用，云端同步已暂停')
    } else {
      MessagePlugin.success('已退出离线模式：正在恢复云端同步并补推本地变更')
      // 退出离线模式：立即补推队列 + 拉取云端（fire-and-forget，sync-bar 展示进度）
      try {
        await supabaseApi.retryOutbox()
      } catch {
        // 补推失败不阻塞，自动同步会重试
      }
      if (!isTauriEnvironment()) {
        webSyncFromSupabase().catch(() => {})
      }
    }
  } catch (error) {
    showDetailedError('切换离线模式', error)
  } finally {
    offlineSwitching.value = false
  }
}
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
// Supabase 双写同步状态
const supabaseSaving = ref(false)
const supabaseTesting = ref(false)
const supabasePulling = ref(false)
const supabaseConfig = ref<SupabaseConfigView>({ url: '', configured: false })
const supabaseForm = ref({ url: '', serviceKey: '' })
const supabaseTestResult = ref<SupabaseTestResult | null>(null)
const supabasePending = ref(0)
const supabaseDead = ref(0)
const supabaseRetrying = ref(false)

// 登录会话状态：未登录时本地数据可用，云端同步受限（提示登录）。
const router = useRouter()
const authSession = useAuthSession()
const { loggedIn, email } = authSession

function requireLogin(): boolean {
  if (authSession.loggedIn.value) return true
  MessagePlugin.warning('请先登录后使用云端同步功能')
  router.push('/login')
  return false
}

function goLogin() {
  router.push('/login')
}

async function handleLogout() {
  try {
    await authSession.logout()
    MessagePlugin.success('已退出登录，云端同步暂停')
  } catch (error) {
    showDetailedError('退出登录', error)
  }
}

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

onMounted(async () => {
  await authSession.init()
  await loadOfflineMode()
  if (isWeb) {
    // 浏览器版本：无桌面文件系统/WebDAV，但有 IndexedDB 自动备份与备份记录
    await loadWebBackupConfig()
    await loadBackups()
    loadWebPending()
    window.addEventListener('mold:data-synced', loadWebPending)
    return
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
  await loadSupabaseConfig()
  await loadSupabaseOutbox()
  await loadAllowDelete()
})

async function loadWebBackupConfig() {
  try {
    const config = await backupApi.getConfig()
    webBackupForm.value = {
      enabled: config.enabled !== false,
      intervalHours: Number(config.intervalHours) || 12,
      keepCount: Number(config.keepCount) || 10,
    }
  } catch (error) {
    showDetailedError('加载自动备份配置', error)
  }
}

async function handleSaveWebBackupConfig() {
  const form = webBackupForm.value
  if (!Number.isFinite(form.intervalHours) || form.intervalHours < 1) {
    MessagePlugin.warning('备份间隔至少为 1 小时')
    return
  }
  if (!Number.isFinite(form.keepCount) || form.keepCount < 1) {
    MessagePlugin.warning('保留份数至少为 1')
    return
  }
  savingWebBackupConfig.value = true
  try {
    await (backupApi.setConfig as (patch: { enabled: boolean; intervalHours: number; keepCount: number }) => Promise<any>)({
      enabled: form.enabled,
      intervalHours: Math.round(form.intervalHours),
      keepCount: Math.round(form.keepCount),
    })
    MessagePlugin.success(form.enabled ? '自动备份配置已保存' : '已关闭自动备份')
  } catch (error) {
    showDetailedError('保存自动备份配置', error)
  } finally {
    savingWebBackupConfig.value = false
  }
}

async function loadSupabaseConfig() {
  try {
    const config = await supabaseApi.getConfig()
    supabaseConfig.value = config
    supabaseForm.value = { url: config.url || '', serviceKey: '' }
  } catch (error) {
    showDetailedError('加载 Supabase 配置', error)
  }
}

async function loadSupabaseOutbox() {
  try {
    const status = await supabaseApi.getOutboxStatus()
    supabasePending.value = status.pending || 0
    supabaseDead.value = (status as { dead?: number }).dead || 0
  } catch {
    supabasePending.value = 0
    supabaseDead.value = 0
  }
}

async function handleRetrySupabaseOutbox() {
  if (offlineMode.value) {
    MessagePlugin.warning('离线模式已开启：云端补推已暂停（本地数据照常保存）')
    return
  }
  if (!requireLogin()) return
  supabaseRetrying.value = true
  try {
    const result = await supabaseApi.retryOutbox()
    supabasePending.value = result.remain || 0
    if (result.sent > 0) {
      MessagePlugin.success(`已补推 ${result.sent} 条变更到云端`)
    }
    if (result.remain > 0) {
      MessagePlugin.warning(`仍有 ${result.remain} 条待推送（云端不可用或拒绝）`)
    } else {
      MessagePlugin.success('待推送队列已清空')
    }
  } catch (error) {
    showDetailedError('重试云端推送', error, '请确认网络与云端可用。')
  } finally {
    supabaseRetrying.value = false
  }
}

async function handleSaveSupabase() {
  supabaseSaving.value = true
  try {
    if (!supabaseForm.value.url.trim()) {
      MessagePlugin.warning('请输入 Supabase 项目地址')
      return
    }
    await supabaseApi.setConfig(supabaseForm.value.url.trim(), supabaseForm.value.serviceKey.trim())
    await loadSupabaseConfig()
    MessagePlugin.success('Supabase 配置已保存')
  } catch (error) {
    showDetailedError('保存 Supabase 配置', error)
  } finally {
    supabaseSaving.value = false
  }
}

async function handleTestSupabase() {
  if (!requireLogin()) return
  supabaseTesting.value = true
  try {
    supabaseTestResult.value = await supabaseApi.testConnection()
    if (supabaseTestResult.value.success) {
      MessagePlugin.success(`连接成功，云端螺丝 ${supabaseTestResult.value.screwCount ?? 0} 条`)
    } else {
      MessagePlugin.error('连接失败，请检查地址与 Service Key')
    }
  } catch (error) {
    supabaseTestResult.value = { success: false }
    showDetailedError('测试 Supabase 连接', error, '请检查项目地址与 Service Key 是否正确。')
  } finally {
    supabaseTesting.value = false
  }
}

async function handlePullSupabase() {
  if (offlineMode.value) {
    MessagePlugin.warning('离线模式已开启：云端拉取已暂停（本地数据照常可用）')
    return
  }
  if (!requireLogin()) return
  supabasePulling.value = true
  try {
    const result = await supabaseApi.pull()
    // 如实报告本次同步的实际动作：补齐（本地曾缺行）、废弃清理（云端软删标记）、
    // 未消除差异（只报告，不自动删本地数据）。此前只显示「拉取 N 条」，
    // 掩盖了「本地只剩最近变动的几行」这类落后状态。
    const notes = [`已从云端拉取 ${result.total} 条记录到本地`]
    if (result.repaired?.length) notes.push(`${result.repaired.length} 张表本地缺行已全量补齐`)
    if (result.buried) notes.push(`清理 ${result.buried} 条云端已废弃记录`)
    MessagePlugin.success(notes.join('；'))
    const localOnly = (result.drift ?? [])
      .filter((d) => d.kind === 'localOnly')
      .reduce((sum, d) => sum + (d.count ?? 0), 0)
    const stillMissing = (result.drift ?? []).filter((d) => d.kind === 'missing')
    if (localOnly > 0) {
      MessagePlugin.warning(`有 ${localOnly} 条本地记录云端不存在（已保留未删除，可能是本地新增未同步）`)
    }
    if (stillMissing.length > 0) {
      MessagePlugin.warning(
        `${stillMissing.map((d) => d.sheet).join('、')} 补齐后仍少于云端，请人工核对云端数据`,
      )
    }
    supabaseTestResult.value = { success: true, screwCount: result.tables?.['螺丝规格表'] ?? 0 }
  } catch (error) {
    showDetailedError('拉取 Supabase 数据', error, '请确认云端已建表且连接正常。')
  } finally {
    supabasePulling.value = false
  }
}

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
    const row = backups.value[index]
    const result = isWeb && row?.id != null
      ? await backupApi.toggleLock(row.id)
      : await backupApi.toggleLock(index)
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

async function handleDeleteBackup(backup: any) {
  try {
    await confirmDialog({
      body: `确定要删除此备份吗？\n${backup.backup_time}（${backup.backup_reason}）\n\n删除后不可恢复。`,
      header: '确认删除备份',
      theme: 'danger',
      confirmText: '确定删除',
      cancelText: '取消',
    })
    await backupApi.deleteBackup(backup.id)
    MessagePlugin.success('备份已删除')
    await loadBackups()
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('删除备份记录', error)
  }
}

async function handleRestore(backup: any) {
  if (isWeb) {
    try {
      await confirmDialog({
        body: `确定要恢复此备份吗？\n${backup.backup_time}（${backup.backup_reason}）\n\n快照将按主键合并回云端与本地（不会删除快照之后新增的数据）；恢复前会自动备份当前数据。`,
        header: '确认恢复',
        confirmText: '确定恢复',
        cancelText: '取消',
      })
      await backupApi.restore(backup.id)
      MessagePlugin.success('恢复成功')
      window.location.reload()
    } catch (error) {
      if (!isUserCancellation(error)) showDetailedError('恢复数据备份', error)
    }
    return
  }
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
  // Web 端：导出 JSON 备份（webExportBackup），不依赖 Tauri 文件系统。
  if (isWeb) {
    packageExporting.value = true
    try {
      const data = await webExportBackup()
      const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
      downloadBlob(
        new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }),
        `mold-data-${timestamp}.json`,
      )
      MessagePlugin.success(`已导出 ${Object.keys(data.tables).length} 个业务表（JSON 备份）`)
    } catch (error) {
      showDetailedError('导出数据备份', error)
    } finally {
      packageExporting.value = false
    }
    return
  }
  packageExporting.value = true
  try {
    const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
    const filePath = await save({
      defaultPath: `mold-data-package-${timestamp}.moldpkg`,
      filters: [{ name: '模具完整数据包', extensions: ['moldpkg'] }]
    })
    if (!filePath) return
    const exportResult = await dataApi.exportPackage(filePath)
    if (!exportResult?.success) {
      throw new Error('导出失败：当前环境不支持或云端未配置（完整数据包导出仅桌面端可用）')
    }
    MessagePlugin.success('完整数据包导出成功')
  } catch (error) {
    if (!isUserCancellation(error)) showDetailedError('导出完整数据包', error)
  } finally {
    packageExporting.value = false
  }
}

async function handleImportPackage() {
  // Web 端：从 JSON 备份恢复（webRestoreBackup）。
  if (isWeb) {
    packageImporting.value = true
    try {
      const file = await pickWebFile('.json,application/json')
      if (!file) return
      const data = await webParseBackup(file)
      await confirmDialog({
        body: `将从备份恢复 ${Object.keys(data.tables).length} 个业务表（按主键 upsert，覆盖本地已同步的同 id 数据）。确定继续？`,
        header: '确认导入备份',
        confirmText: '确定导入',
        cancelText: '取消',
      })
      const summary = await webRestoreBackup(data)
      const total = Object.values(summary).reduce((n, c) => n + c, 0)
      await alertDialog({
        body: `备份恢复成功！共恢复 ${total} 条数据。`,
        header: '导入结果',
        theme: 'success',
      })
      window.location.reload()
    } catch (error) {
      if (!isUserCancellation(error)) showDetailedError('导入数据备份', error)
    } finally {
      packageImporting.value = false
    }
    return
  }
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
      confirmText: '确定导入',
      cancelText: '取消',
    })
    const result = await dataApi.importPackage(filePath as string)
    if (!result?.success) {
      throw new Error('导入失败：当前环境不支持或云端未配置（完整数据包导入仅桌面端可用）')
    }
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
    if (isWeb) {
      // Web 端：直接生成并下载 Blob（不经过 Tauri save）。
      const blob = await exportGroupXlsx(groupId)
      const timestamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)
      downloadBlob(blob, `${groupId}-${timestamp}.xlsx`)
      MessagePlugin.success(`「${groupId}」导出成功`)
      return
    }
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
  // Web 端：用浏览器文件选择替代 Tauri open。
  if (isWeb) {
    importing.value = true
    try {
      // 仅支持 .xlsx（ExcelJS/WASM 解析均不读旧版 .xls）
      const file = await pickWebFile('.xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
      if (!file) return
      const sheets = await parseXlsxFile(file)
      if (sheets.length === 0) {
        MessagePlugin.warning('Excel 中未识别到任何业务工作表（表名须为中文表名）')
        return
      }
      importSourcePath.value = ''
      webExcelFile.value = file
      availableSheets.value = sheets.map((s) => ({
        name: s.sheetName,
        table: s.sheetName,
        matchedByHeader: false,
        rowCount: s.rows.length,
        systemCalculated: false,
      }))
      selectedSheets.value = sheets.map((s) => ({ name: s.sheetName, table: s.sheetName }))
      importDialogVisible.value = true
    } catch (error) {
      if (!isUserCancellation(error)) showDetailedError('读取 Excel 工作表', error)
    } finally {
      importing.value = false
    }
    return
  }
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
    if (isWeb) {
      // Web 端：直接从已解析文件导入到 Supabase。
      const file = webExcelFile.value
      if (!file) throw new Error('未选择 Excel 文件')
      const all = await parseXlsxFile(file)
      const pickSet = new Set(selectedSheets.value.map((s) => s.table))
      const toImport = all.filter((s) => pickSet.has(s.sheetName))
      const stats = await importXlsxRows(toImport)
      // 每表汇总：成功/失败条数；任一失败则不能按纯成功提示
      const totalOk = stats.reduce((n, s) => n + s.ok, 0)
      const totalFailed = stats.reduce((n, s) => n + s.failed, 0)
      const statsText = stats
        .map((s) => `${s.sheet}: 共 ${s.total} 条，成功 ${s.ok}，失败 ${s.failed}`)
        .join('\n')
      if (totalFailed > 0) {
        await alertDialog({
          body: `导入完成：成功 ${totalOk} 条，失败 ${totalFailed} 条（失败表已保留原数据）。\n\n${statsText}`,
          header: '导入结果',
          theme: 'warning',
        })
      } else {
        await alertDialog({
          body: `导入成功！共 ${totalOk} 条。\n\n${statsText}`,
          header: '导入结果',
          theme: 'success',
        })
      }
      window.location.reload()
      return
    }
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

onBeforeUnmount(() => {
  if (isWeb) window.removeEventListener('mold:data-synced', loadWebPending)
})
</script>

<style scoped>
.auth-status-row {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-bottom: 14px;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: 10px;
  background: var(--surface-muted);
}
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
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.secondary-action-group {
  margin-top: 20px;
  padding-top: 18px;
  border-top: 1px solid var(--border);
}

.action-group-title {
  color: var(--text-secondary);
  font-size: 14px;
  font-weight: 600;
  padding-bottom: 2px;
}

.action-buttons {
  display: flex;
  flex-wrap: wrap;
  gap: 12px;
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

.backup-table-scroll :deep(.t-table__body) {
  overflow-x: visible !important;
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
