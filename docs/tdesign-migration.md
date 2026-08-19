# TDesign 桌面端迁移记录

> 分支：`feat/tdesign-desktop`
> 目标：将 Tauri 桌面端（Vue3 + Element Plus + vxe-table）完整迁移到 tdesign-vue-next，保持全部业务功能与数据层（Rust/Supabase）不变。

## 迁移范围

| 类别 | 内容 | 状态 |
|------|------|------|
| 依赖 | element-plus / @element-plus/icons-vue / vxe-table / xe-utils → tdesign-vue-next / tdesign-icons-vue | ✅ |
| 布局 | App.vue 迁移为 t-layout/t-aside/t-menu；useTheme 暗色改 `td-theme-dark` | ✅ |
| 基础组件 | DataPage、GlobalSearch、ThemeToggle、FullscreenToggle、errorFeedback | ✅ |
| 表格体系 | ConfigurableTable / ConfigurableVxeTable / DataTable / StockTable（TDesign Table + columnController + 列宽持久化）、useTablePreferences、useHighlight、tableFilters | ✅ |
| 业务视图 | ScrewSpec、Punch、Die、Belt、MainMold、Scissor、UpperPunch、Inventory | ✅ |
| 系统视图 | Settings、DataBackup、OperationLog、PageManagement、BoxLabel、Agent | ✅ |
| 强交互组件 | RelatedDataDialog、ScrewAttachmentWorkspace、AttachmentCanvas、ToleranceKeyboard、SpecInput、ToleranceDisplay、PrintSettingsDialog | ✅ |
| 打印 | usePrint 迁移到 MessagePlugin；print.css 浮层类名换为 TDesign | ✅ |

## 组件映射速查

| Element Plus | TDesign |
|--------------|---------|
| el-card | t-card（`:shadow="never"` → `:bordered="false"`；header 用 `#header` 插槽） |
| el-dialog | t-dialog（`v-model` → `v-model:visible` 或 `:visible`+`@update:visible`；`title` → `:header`；`append-to-body` 默认；`:close-on-click-modal` → `:close-on-overlay-click`） |
| el-form | t-form（`:model` → `:data`；`label-width` 兼容） |
| el-form-item | t-form-item（`:prop` → `name`） |
| el-input | t-input（`prefix-icon` 用 `#prefix-icon` 插槽；textarea 改用 `t-textarea`） |
| el-input-number | t-input-number |
| el-select / el-option | t-select / t-option（`allow-create` → `creatable`；`default-first-option` 移除） |
| el-radio-group / el-radio | t-radio-group / t-radio（`v-model` → `v-model:value`） |
| el-checkbox-group | t-checkbox-group（`v-model` → `v-model:value`） |
| el-switch | t-switch（`inline-prompt active-text/inactive-text` → `:label="['开','关']"`） |
| el-tag | t-tag（`type` → `theme`；`effect="plain"` → `variant="light"`；`effect="dark"` → `variant="dark"`） |
| el-alert | t-alert（`type` → `theme`；`:closable` → `:close-btn`；`show-icon` 默认，移除） |
| el-descriptions / -item | t-descriptions / t-descriptions-item |
| el-collapse / -item | t-collapse / t-collapse-panel（`:name` → `:value`；header 用 `#header` 插槽） |
| el-pagination | t-pagination（`v-model:current-page` → `v-model:current`；`:page-sizes` → `:page-size-options`） |
| el-table / el-table-column | t-table / t-table-column（`border` → `bordered`；`prop` → `key`；cell 用 `#cell="{ row }"`） |
| el-input-tag | t-select `multiple creatable filterable`（近似替代） |
| el-icon + 组件 | t-icon `name="xxx"` |
| vxe-table | t-table（`border` → `bordered`，`round` 移除，`stripe`/`size` 保留） |
| ElMessage | MessagePlugin |
| ElMessageBox.confirm | `confirmDialog({ body, header, theme, confirmText, cancelText })` 封装 |
| ElMessageBox.alert | `alertDialog({ body, header, theme })` 封装 |
| ElMessageBox.prompt | `promptDialog({ body, header, placeholder, confirmText })` 封装 |
| FormInstance | FormInstanceFunctions |
| `formRef.validate(cb)` | `const r = await formRef.validate(); if (r !== true) return` |
| v-loading | `<t-loading :loading :show-overlay>` |

## 关键注意点

1. **暗色模式**：`td-theme-dark` 类名由 `useTheme` 统一切换；暗色样式已包含在 `tdesign-vue-next/es/style/index.css`，**不要**单独引入 `dark.css`（该路径不存在，会导致 vite 构建失败）。

2. **dialog 的 visible 绑定**：若 `modelValue` 作为 prop 传入，**禁止**直接写 `v-model:visible="modelValue"`（props 只读，vite 编译报错）。应写 `:visible="modelValue" @update:visible="emit('update:modelValue', $event)"`。

3. **`<el-xxx` 子串替换陷阱**：批量替换 `<el-form` 会连带把 `<el-form-item` 替换成 `<t-form-item`（子串匹配），`<el-radio` 同理会连带 `<el-radio-group`。替换后需检查闭合标签 `</el-form-item>`、`</el-radio>` 是否同步处理。

4. **文本图标**：t-icon 图标名与 Element 图标名不同，需查表：
   `MagicStick→magic`、`Upload→upload`、`Download→download`、`Plus→add`、`Delete→delete`、`Setting→settings`、`EditPen→edit`、`Refresh→refresh`、`Search→search`、`Connection/Link→link`、`Printer→printer`、`View→view`、`Paperclip→paperclip`、`Box→box`、`Document→document`、`Folder→folder`、`ChatDotRound→chat`、`Promotion→send`、`User→user`、`WarningFilled→error-circle-filled`、`Back→back`、`Close→close`、`Lock/Unlock→lock-on/lock-off`、`Platform→desktop`、`Clock→time`、`CopyDocument→copy`、`RefreshRight→refresh`、`Check→check`、`EditPen→pen-brush`、`Crop→rectangle`、`TopRight→arrow-right-up`、`Loading→loading`、`ZoomIn/Out→zoom-in/out`、`ArrowLeft/Right→arrow-left/right`、`Pointer→cursor`。

5. **confirmDialog 取消识别**：部分视图用 `isUserCancellation(error)`（识别 `'cancel'`/`'close'`）判断取消。若 `confirmDialog` reject 的是 `new Error('cancel')`，`isUserCancellation` 无法识别，会误报错误。要么 reject 字符串 `'cancel'`，要么用 `error instanceof Error && error.message === 'cancel'` 判断。**建议统一 reject 字符串 `'cancel'`**，与 `isUserCancellation` 兼容。

6. **PrintSettingsDialog 的 footer**：t-dialog 用 `#footer` 插槽会覆盖默认 footer，无需 `:footer="false"`。

## 验证命令

```bash
# 类型检查
npx vue-tsc --noEmit -p tsconfig.app.json --incremental false

# 完整构建（vue-tsc + tsc node + vite build）
npm run build
```

当前 vue-tsc 与 vite build 均已通过。
