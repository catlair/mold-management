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

## 迁移问题记录

> 迁移期间用户反馈的问题、修复方案与结果。持续更新。

| # | 反馈问题 | 根因 | 修复方案 | 结果 |
|---|----------|------|----------|------|
| 1 | 操作日志页上下溢出、没有滚动条 | OperationLog 的表格容器 `.log-table-wrap` 用了 `overflow:hidden`，把超出视口内容裁掉；项目其它页面统一用 `.record-table-scroll`（`overflow:auto`） | `.log-table-wrap` 的 `overflow:hidden → overflow:auto`，补 `overscroll-behavior/scrollbar-gutter/scrollbar-width` | ✅ 已解决（lint 通过，HMR 生效） |
| 2 | 数据表格操作列没有像饿了么版那样固定 | `ConfigurableTable.vue` 的 `attr()` 只能"连字符→驼峰"，视图用 `class-name="operation-column"`（连字符），`attrStr('className')` 读不到 → `fixed:'right'` 从未设置 | 重写 `attr()`：先按原样查、再尝试 kebab↔camel 双向转换，使 `className/headerClassName` 能读到连字符属性 | ✅ 已解决（TDesign 原生 `fixed='right'` 生效，表格带 `t-table--column-fixed`/`t-table__cell--fixed-right`） |
| 3 | （过程）曾被误判为需手动 CSS sticky 固定操作列 | 误以为 TDesign 固定列需横向溢出 + 手动 sticky | 已**移除**手动 `.operation-column { position: sticky }` 全局样式，完全改用 TDesign 原生 `fixed='right'` | ✅ 已回退（遵循"固定列应 TDesign 原生支持"原则） |
| 4 | mock 浏览器预览下弹「读取全屏状态失败」报错弹窗 | `useFullscreen`/`useDataPage`/`DataPage` 在 `onMounted` 无条件调用 Tauri 的 `getCurrentWindow().isFullscreen()`；非 Tauri 环境下 `getCurrentWindow()` 读 `window.__TAURI_METADATA__` 报 `reading 'metadata'`，触发 `showDetailedError` 弹窗 | 三处统一加 `isTauriEnvironment()` 判断，非 Tauri 环境静默降级（不调用 Tauri API、不弹错、isFullscreen 保持 false） | ✅ 已解决（mock 下 ScrewSpec/Punch 均无弹窗） |
| 5 | 配置管理页上下溢出、没有滚动条 | PageManagement 根元素用自定义 `.configuration-management`，**不是**项目统一的 `.page-container`；App.vue 的 flex 高度链选择器（`.page-container .t-card__body` 等）全部不命中，`t-card__body` 被内容撑高，`.app-main` 的 `overflow:hidden` 裁掉溢出部分 | 根元素改为 `class="page-container configuration-management"`（保留原样式钩子，同时接入 flex 链） | ✅ 已解决（实测 `.configuration-settings` 高度 786、内容 1150、`overflow:auto` 滚动正常，`scrollTop` 可滚动） |
| 6 | 配置管理「页面表格」分类下列配置表全部为空 | 列配置表用了 TDesign **不支持的 `<t-table-column>` 子组件**（TDesign 表格只认 `:columns` prop，不渲染 default slot 内子组件），导致表头/表体全空 | 改为 `:columns="buildColumnTableColumns(table)"` 数组方式，用 `h()` 渲染单元格（列名/显示/排序/筛选开关）；并修正 TDesign `cell(h, params)` 签名（第一个参数是 h 而非 params）；顺带修了模板第 120 行 `t-switch` change 回调的 `SwitchValue→boolean` 类型不匹配 | ✅ 已解决（螺丝规格 17/17、冲头管理 5 表等所有列配置完整显示，vue-tsc + build 通过） |
| 7 | 配置页设了显示/排序/筛选，但对应业务表格没有相关控件 | 迁移时把 vxe 时代的注释和用法带了过来：① `ConfigurableTable` 用 `column.sortable = true`（TDesign 认 `sorter`）；② `filters`/`filterMethod` props 声明了但从未消费（注释称"父级 tableFilters 处理"实为过时）；③ 容器 t-table 没绑 `@change`/`@filter-change`；④ `useTablePreferences` 残留 vxe 死代码（`createVxeCustomConfig`/`resolveColumnResize`） | 按 TDesign 原生重构：① 列配置 `sorter: true` + `filter: { type, list }`；② `buildColumn` 消费 `filters`/`filterMethod`；③ 两个容器（DataTable/ConfigurableVxeTable）`displayData = 搜索→筛选→排序`，绑定 `@change`/`@filter-change`；④ 清理 `useTablePreferences` 的 vxe 死代码与 `tableFilters.ts` 的 `colKey` 适配 | ✅ 已解决（实证：表头出现排序箭头+筛选漏斗，点击排序生效倒序，筛选下拉弹出选项并过滤数据 60→26 行；配置页关排序→业务表格箭头消失，开关联动） |
| 7b | 筛选下拉选项为空（初次正常、改动后变空） | 初版用 `watch` **mutate** `registeredColumn.filter.list`，但 TDesign 列对象是普通对象、不响应深层突变 → 异步数据（`props.filters`）到达后 list 已更新但 TDesign 不重渲染，下拉仍空 | 容器 `registerColumn` 改 **upsert**（同 `colKey` 替换旧列引用），`ConfigurableTable` 改 `watchEffect` 在 `props.filters`/`columnFilterable` 变化时**重建整个列对象**并重新注册 → `resolvedColumns` 引用重建 → TDesign 拿到含最新 `filter.list` 的列 | ✅ 已解决（实证 `column.filter.list` 有"盘头/自攻/镀镍"，点击筛选下拉显示选项，选择后过滤生效） |
| 9 | 筛选后全宽"清空筛选"结果行在表格中间、要拖横向滚动条才看到 | TDesign 把筛选结果行渲染成 tbody 内 `td`（`colspan` 全宽）的全宽行，`td` 为 `position:relative` 且宽=整表宽，成为 sticky 包含块，`.t-table__row-filter-inner` 的 `position:sticky` 钉在 td 内随表格滚动，清空按钮滚出视口 | 改为 Element UI 风格：① `filter.type` `single→multiple`（多选）；② `filter.showConfirmAndReset: true` 在下拉内显示"重置/确认"按钮；③ 全局隐藏 `.t-table__first-full-row` 全宽结果行；④ `displayData` 筛选支持多选数组值（`exactFilter`/`fuzzyFilter` 兼容数组），空数组视为无筛选 | ✅ 已解决（实证下拉为 checkbox 多选 + 重置/确认按钮，重置后恢复全部数据，全宽结果行 display:none） |
| 8 | 组件 `ConfigurableVxeTable` 名带 vxe，与实际不符 | 迁移时组件名沿用 vxe 时代命名，内部已是纯 TDesign t-table，名字误导维护 | `git mv` 文件为 `ConfigurableTTable.vue` + 全项目 11 文件同步替换（含 main.ts 全局注册、各视图 import 与标签），纯标识符重命名 | ✅ 已解决（git 识别为 100% 重命名，vue-tsc + build 通过，ScrewSpec 页面实证正常） |
| 10 | 左边菜单栏主题切换按钮点了不弹下拉（用户反馈"主题切换没用"） | TDesign `t-dropdown` 内部 `useElement` 用 `vm.parent.vnode.el.nextElementSibling` 取触发器，但 Trigger 默认 slot 只有一个根元素（button），其 nextElementSibling 是 Teleport 注释 → `triggerEl.value=null` → trigger click 监听器永远不绑，弹窗 visible 始终不变。曾试过 `:popup-props="{ triggerElement: '#theme-toggle-trigger' }"` 让 Popup 自己 querySelector，但 `t-dropdown` 内部用 `isPopupVisible` 接管 visible、且 triggerElement 行为在单子节点下也不可靠 | 改用 `t-popup` + `v-model:visible` 手动控制 + 原生 button 的 `@click="visible=!visible"` 切换，弹层 `attach: () => document.body` 挂到 body 避开 `.app-aside overflow:hidden` 裁剪；`trigger="mousedown"` 让 Popup 跳过未设置的 triggerEl；兜底监听 `document.pointerdown` 点外部关闭 | ✅ 已解决（实证：弹层正常显示在按钮上方，点「深色」整页切暗色，点主色色块整页切主色，刷新后保持） |
| 11 | 主题只支持深浅、不支持换色 | 旧 `useTheme` 只切 `.dark` / `.td-theme-dark` 类，UI 永远是单色（蓝） | `useTheme` 增加 6 套 hue 调色板（蓝/靛/青/绿/紫/暖橙），每套独立维护浅/暗 `--primary` + 8 个 `--td-brand-color-*` CSS 变量；`applyHueVars` 把当前色板以行内 style 写到 `:root`（优先级最高覆盖 App.vue 的 `:root` 主题规则）；ThemeToggle 下拉增加「主色」色块行，色板内是 `preview` 浅色圆点，选中态白边+主色光晕；hue 持久化到 `localStorage` 独立 key | ✅ 已解决（实证：浅+橙、深+紫、深+蓝、浅+绿 等组合正常生效，整页色温/侧栏/按钮/链接/选中背景随之变；切换后刷新仍保持） |
| 12 | 螺丝规格工具栏布局丑陋、图标不全 | 标题与按钮挤在一行无间距；「问 AI」纯文字无图标；标题图标用 `document` 不够直观 | 标题区包 `.card-header-left` 容器（flex + gap:16px 与右侧分离）；问 AI 加 `chat` 图标 + `variant="outline"` 描边样式；标题图标换 `setting`（齿轮）+ 品牌色加粗字号；补充 `.card-header` / `.card-header-left` 样式 | ✅ 已解决（HMR 生效） |
| 13 | 打印按钮图标不显示 | 打印按钮用了 `<t-icon name="printer" />`，但 TDesign 图标库中打印图标的正确名称是 `print`（不是 `printer`） | 通过 TDesign MCP search-icon 确认正确名为 `print`，将 `name="printer"` 改为 `name="print"` | ✅ 已解决（HMR 生效，打印按钮显示打印机图标） |
| 14 | 侧边栏底部主题切换弹窗定位错误（点击底部却弹到顶部） | **根因**：`t-popup` 的默认 slot 才是触发器元素（Popper 定位参考点），但原代码把 `button` 放在 `t-popup` 外面、只用了 `#content` slot → TDesign 找不到触发器 → Popper 定位参考点错误 → 弹层飘到页面顶部。之前尝试改 placement/offset 无效，因为触发器引用本身就是错的 | 将 `button` 从 `t-popup` 外部移入其**默认 slot**（即作为 `t-popup` 的直接子元素），移除无效的 `trigger="mousedown"`（默认 slot 触发不需要）；保留 `placement="top"` + offset + show-arrow + attach:body | ✅ 已解决（根因修复：Popper 现在能正确获取 button 位置） |
| 15 | DataTable 列少时右侧大片空白（皮带/冲头/牙板等管理页） | DataTable.vue 强制 `.t-table__content > table { table-layout: fixed; width: auto }`，表格宽度 = 各列 width 之和；列数少时远小于容器宽度 → 右侧空白 | 在 DataTable.vue 源头改为 `width: 100%; min-width: max-content`：列少时填满容器（消除空白），列多时至少撑到内容宽度（保留横向滚动 + 固定列 sticky 特性）；同步清理 Belt.vue 之前临时加的 `width:auto!important` 冗余 hack（改 `.stock-center :deep(.t-table){width:100%}` 让 flex 容器内也填满） | ✅ 已解决（全局一处修复覆盖全部 7 个 DataTable 视图：ScrewSpec/Punch/Die/UpperPunch/MainMold/Scissor/Belt） |
| 16 | t-button 图标与文字垂直未对齐（数据备份等页面按钮丑陋） | TDesign 的 `t-button` 默认插槽不是 inline-flex 布局，导致 `<t-icon>` + 文字垂直偏移（图标偏上） | 在 `src/style.css` 全局加 `.t-button { display:inline-flex; align-items:center; justify-content:center; gap:4px; }` 一处修复覆盖全部页面所有带图标按钮 | ✅ 已解决 |
| 17 | 其余 6 个业务页工具栏未美化（只有 ScrewSpec 改了） | Punch/Die/UpperPunch/MainMold/Scissor/Belt 的 card-header 还是旧样式：标题无 .card-header-left 包裹、问 AI 无图标、打印用错误 icon 名 printer、整体布局不协调 | 批量统一 6 个页面的 header 模板：① 标题包 `.card-header-left`（flex+gap 与右侧分离）；② 问 AI 加 `chat` 图标 + `variant="outline"`；③ Punch/Die 打印按钮 `printer` → `print` | ✅ 已解决（全部 7 个业务页工具栏统一风格） |
| 18 | 刷新报错（Vite 500 Internal Server Error，整页崩溃白屏） | **根因**：`src/App.vue` 的 `.collapse-btn` 样式编辑时 `replace_in_file` 只匹配到首个 `}`，导致原块内 `color/background/border/flex-shrink` 属性"溢出"成游离 CSS + 多出 `}` → PostCSS 编译 `Unexpected }` 失败 | 重写 `.collapse-btn` 块，把溢出的属性合并回块内，删除多余 `}`；用 Node 脚本扫描 `<style>` 块大括号配对（depth 最终须为 0）验证 | ✅ 已解决 |
| 19 | t-button 图标与文字垂直未对齐（数据备份等页面，图标偏上/偏下） | **根因链**：① `src/style.css` 从未被 `main.ts` 导入，所有全局样式规则都没生效；② 修复时需区分两种 TDesign 按钮结构——`#icon` 插槽用法（图标是 `button` 直接子元素）vs 默认插槽用法（图标在 `.t-button__text` 内部）；③ TDesign SVG 图标视觉重心偏上，需 `transform: translateY` 微调但不能过量 | ① `main.ts` 加 `import './style.css'`；② `.t-button{display:inline-flex!important;align-items:center!important}`；③ `.t-button .t-button__text{display:inline-flex!important;align-items:center!important;gap:4px}`；④ `.t-button .t-icon{flex-shrink:0!important}`（已去掉 translateY 偏移，纯 flex 居中即可） | ✅ 已解决（实证：计算样式 translateY 已无，图标与文字垂直居中） |
| 20 | 冲头页面布局与螺丝规格页面不一致（标题和按钮无间距） + 冲头不应有打印按钮（仅牙板/螺丝规格需打印） | Punch.vue 缺 `.card-header`/`.card-header-left` 样式（模板用了但样式没补）；且冲头误加了打印按钮 | ① 删除 Punch.vue 的打印按钮；② 给 Punch/UpperPunch/MainMold/Scissor/Belt/Die 共 6 个页面补 `.card-header`+`.card-header-left` 样式（flex+gap:16px、标题 15px/600 品牌色图标 20px），与 ScrewSpec 统一 | ✅ 已解决（HMR 生效） |
| 21 | 侧栏分组标题占整体比例过多 + 「数据管理」标题冗余 | `.menu-group-title` padding `8px/2px` 偏大；另有一处 `系统功能`/`数据管理` 分组标题视觉冗余 | ① 压缩 `.menu-group-title` 行高 16px、padding `2px/0`（折叠态同步 `2px/0`）；② 去掉「数据管理」分组标题 | ✅ 已解决 |
| 22 | 配置管理/数据与备份/操作日志需收进二级菜单，且子项图标不能和父级一样 | 原先三者是平铺的一级菜单项；收进 `t-submenu` 后父级 `系统管理` 用 `setting` 图标，子项也误用 `setting` 导致视觉重复；TDesign 默认子菜单缩进过大（约 32px） | ① 用 `t-submenu value="system"` 把三项收为子菜单；② 配置管理→`control-platform`、数据与备份→`cloud`、操作日志→`history`，父级保留 `setting`；③ 子项 `.t-menu__item` 覆写 `padding-left:16px`（适度缩进，避免默认过大）；注意：只改 `.t-menu__item` 的 padding-left，不要叠加 `.t-menu__content` 缩进，否则图标整体右移变歪 | ✅ 已解决（HMR 生效，图标与一级对齐、文字略缩进） |
| 23 | 主题切换面板点击闪退 + hover 间隙闪烁 + 需 hover 和 click 都生效 | ① 早期 `trigger="click"` 与 `@click.stop` 双重切换导致闪退；② 鼠标从图标移到面板途中经过 8px offset 间隙，`mouseleave` 立即关闭循环成闪烁；③ 用户习惯点击但默认仅 hover | ThemeToggle 改 `trigger="manual"` 完全自控；引入 `hovered`+`pinned` 双状态：`mouseenter/leave` 控制 hover 显示、点击 `toggle` 钉住、点外部或选模式关闭；加 150ms hover-intent 延迟（`hideTimer`）消除间隙闪烁；offset `[0,8]→[0,0]` | ✅ 已解决（实证：hover 悬停即显、移开即隐；点击钉住保持；途经间隙不闪） |
| 24 | 操作列（编辑/删除）布局反复丑陋：按钮竖排、固定宽度过大留空白、加 CSS 后固定列背景错乱 | ① TDesign 表格 `fixed='right'` 的操作列单元格内按钮默认 block 竖排；② 早期尝试 `style.css` 全局 `.operation-column{flex}` / `background:transparent` / cell 内 `padding-right` 等外部 hack，要么不生效要么破坏固定列斑马纹背景 | **最终正确方案**：① 按钮改 `variant="outline"` 描边小按钮（清晰不笨重）；② 在 `ConfigurableTable.vue` 的 `cell` 渲染函数内，对带 `operation-column` 类的列自动用 `h('div',{style:'display:inline-flex;align-items:center;gap:6px'}, vnodes)` 包一层实现横排——**不依赖外部 CSS、不影响固定列布局**；③ 操作列统一设 `:width="110"` 贴合内容宽度，右侧留白由表格自身布局自然产生；④ 彻底撤销 background/nowrap/padding-right 等外部 hack | ✅ 已解决（实证：按钮横排一行、列宽合适、固定列斑马纹背景正常、无右侧白块） |
| 25 | 部分图标是饿了么（Element Plus）才有的，迁移后不显示（空占位） | TDesign 图标名与 Element 图标名不同，迁移时部分沿用了 Element 图标名，TDesign 图标库不存在这些名字 → `<use>` 引用的 symbol 不存在，图标渲染为空 | 用脚本对比全仓 `t-icon name="..."` 与 `node_modules/tdesign-icons-vue/esm/components` 清单，找出 8 个缺失名并替换：`box→file-add`、`document→document-update`、`file-off→file-blocked`、`magic→chat-filled`（AI 助手 5 处含动态 `:name`）、`paperclip→file-attachment`（3 处）、`view→browse`（2 处）、`warning→error-circle-filled`、`computer→desktop`（ThemeToggle fallback） | ✅ 已解决（Playwright 实测首页 89 图标 / 数据与备份 49 / AI 助手 34 全部 `missingCount:0`） |
| 26 | 弹窗底部水平滚动条（螺丝规格弹窗） | TDesign `.t-row` 栅格默认 `margin-left/right: -8px` gutter 负边距，把内容往两侧各撑出 8px，`.t-dialog__body` 恒定横向溢出 8px → 底部水平滚动条 | `style.css`：`.screw-spec-dialog .t-dialog__body` 改 `overflow-x:hidden!important; overflow-y:auto!important`；新增 `.screw-spec-dialog .t-row{margin-left:0!important;margin-right:0!important}` 抵消负边距 | ✅ 已解决（Playwright 三档视口 hasHScroll 全 false） |
| 27 | 弹窗整体上下滚动（用户要求只内容滚、外层不滚） | TDesign dialog 结构 `.t-dialog__wrap`→`.t-dialog__position`→`.t-dialog`，`wrap` 默认 `overflow:auto` + 上下 padding（810+96=906>900 多出 6px）导致整体可滚 | `style.css`：`.screw-spec-dialog .t-dialog__wrap{overflow:hidden!important; display:flex!important; align-items:center; justify-content:center; padding:0!important}`；`.t-dialog__position{overflow:visible!important; padding:0!important; margin:0!important}` | ✅ 已解决（wrap 不可滚、body 内内容正常滚） |
| 28 | t-tag `theme="info"` 路径文字白字透明不可见（数据与备份页路径标签） | TDesign 1.x `t-tag` theme 仅 `default/primary/warning/danger/success`，**无 info**；而 `.t-tag` 基础文字色是白色 `--td-text-color-anti` → `theme="info"` 渲染成白字+透明背景 | ① `style.css` 全局补 `.t-tag--info` 配色（dark 蓝底白字 / light 浅蓝底蓝字 / outline / light-outline，用 `--td-brand-color` 系列自动适配深浅与 hue）；② DataBackup 两处路径 tag 显式 `variant="light"`；③ "恢复默认"按钮 `theme="info"→default`（t-button 也无 info） | ✅ 已解决（浅色 rgb(217,225,255)底蓝字 / 深色深蓝底亮蓝字，均清晰可读） |
| 29 | 次要按钮过重：TDesign `plain` 属性不存在，全部回退成实心 | TDesign Button 边框变体是 `variant="outline"`（合法值 `base/outline/dashed/text`），EP 的 `plain` 不识别 | ① DataBackup：保留 4 主操作实心（导出完整数据包/保存配置×2/立即备份），14 个次要按钮改 `variant="outline"`；② Agent：7 处 `plain→outline`（顶部 3 + 建议 4 + 配置弹窗 3） | ✅ 已解决（全仓 `<t-button plain` 清零） |
| 30 | 侧边栏 logo 与 build 信息多余（用户要求删除，注意搜索框位置） | 顶部 logo（logo.png+"螺丝管理"）与底部 build-badge（`#GIT_HASH·时间`）占用侧栏空间、视觉冗余 | ① 删 App.vue 中 logo 块与 `.side-foot/.build-badge`；② 删 `BUILD_TIME/GIT_HASH/shortBuildTime/fetch build-info.json` 相关代码与 `.logo*` 死 CSS；③ `.search-wrapper` 顶部 padding `0→12px` 替代 logo 留白（展开/折叠态均适配） | ✅ 已解决（实测 logoExists=false、badgeExists=false、搜索框 12px 留白） |
| 31 | PageManagement 顶部"配置管理"卡片：标题与右侧导入/导出按钮在窄屏重叠（≤800px 标题被按钮压在下方） | `.card-header` 用 `flex + space-between` 但无 `flex-wrap`，`.title-block` 无 `flex/min-width`，窄屏下 title-block 撑满+按钮溢出视口 → 标题与按钮重叠 | ① `.card-header` 加 `flex-wrap: wrap; gap: 16px 20px`；② `.title-block` 加 `flex: 1 1 auto; min-width: 0`；宽屏（1280）保持同行，窄屏（≤800）标题与按钮分两行布局 | ✅ 已解决（实测 700 视口标题 y=41 单独一行、按钮 y=80 第二行，1280 视口同行） |
| 32 | PageManagement 配置表格列名中英文紧凑（"长度length"等上下紧贴） | `.column-name` 是通过 `h('div', { class: 'column-name' })` render 函数渲染到**子组件 ConfigurableTable 内部**，scoped 样式因缺 `data-v-xxx` 完全不生效——`.column-name { display: flex }` 没被应用，实测 `display: block, gap: normal, height: 23px`（一行高）；同时 `<small>` 的 `var(--text-secondary)` 也失效 | 把 `.column-name/strong/small` 样式从 PageManagement scoped 移到 `style.css` 全局：`display:flex; flex-direction:column; gap:6px; align-items:flex-start`；strong 14px text-primary；small 12px text-secondary | ✅ 已解决（实测 height=41px，strong 14px 深色、small 12px 浅灰清晰区分） |
| 33 | PageManagement 顶部"配置管理"卡片：标题与按钮分两行后，标题区无 flex、子元素垂直堆叠；按钮组紧靠标题、卡片右侧大片空白（"头重脚轻"） | ① `.title-block` 不在 `.card-header/header-actions/...` 共享 `display:flex; align-items:center` 的列表里 → 实测 `display: block`，icon + div 垂直堆叠；② `.card-header` 未设 `width: 100%`，被 TDesign `#header` 插槽压缩到只占内容宽度（约 753px 远小于 t-card 1212px 宽）→ actions 紧贴 title 右边、卡片右侧空 434px | ① `.card-header` 加 `width: 100%` 让其占满 t-card header；② `.title-block` 单独加 `display: flex; align-items: center`（继承外层 gap:12px）让 icon + 文字水平排列 | ✅ 已解决（实测 1440 视口：cardHeader 1162、titleBlock 855、actions 1104-1391 贴右、icon 22x22 与标题横排间距 12px） |
| 34 | 表格"列悬停高亮"功能未实现（Settings 开关打开但鼠标悬停无效果） | DataTable.vue mousemove handler 用 `.t-table__td/.t-table__th/.t-table__tr` 等旧选择器，**TDesign 当前表格用原生 `<table><tbody><tr><td><th>`，无自定义 row/cell 类名**，所有 querySelector 找不到元素 → 高亮失效 | DataTable.vue:① `closest('td, th')` 替换 `closest('.t-table__td, .t-table__th')`；② `querySelectorAll('tr > td/th')` 替换 `.t-table__tr > td/th`；③ padding 规则 `.t-table__td → .t-table__body td` | ✅ 已解决（实测触发 mousemove 后 26 个 td 加 `dt-col-hl`，背景色 `rgb(232, 240, 254)` 浅蓝色生效） |
| 35 | 表格无横竖分隔线（迁移后看着像没线，不符合业务期望） | TDesign 表格默认无边框（设计风格），但业务表格期望 EP 风格有横竖分隔线 | DataTable.vue 表格 table 加 `border-collapse: collapse; border-spacing: 0`；td/th 加 `border-bottom: 1px solid var(--border)` 与 `border-right: 1px solid var(--border)`；最后一列 `border-right: 0`、表头 `border-top: 0`（贴边） | ✅ 已解决（实测 td 横竖边 0.8px solid `rgb(223, 228, 234)`，截图显示清晰的横竖分隔线） |
| 36 | 表格配色不够淡，想参考 Element Plus 风格（斑马纹/边框/高亮） | TDesign 默认斑马纹 `#f5f6f7`、边框 `#dfe4ea` 都偏深，el-table 更柔和：斑马纹 `#fafafa`、边框 `#ebeef5` | App.vue 调 `--table-stripe-bg: #fbfcfd → #fafafa`、`--border: #dfe4ea → #e7eaf0`；DataTable 加 `.t-table--striped tbody tr:nth-child(even) td { background: var(--table-stripe-bg) }` 覆盖（TDesign 斑马纹类名是 `--striped` 非 `--stripe`，背景在 td 上） | ✅ 已解决（实测斑马纹 `#fafafa`、边框 `#e7eaf0`、截图显示表格更柔和） |
| 37 | 行悬停与列高亮特异性冲突：列高亮被行悬停覆盖 | 行悬停 `.dt-wrap tbody tr:hover td` 特异性 (0,3,3)，列高亮 `td.dt-col-hl` 特异性 (0,3,1) 较低 → 即使后写仍被覆盖 | DataTable 列高亮选择器加 `.t-table` 前缀：`.dt-wrap :deep(.t-table td.dt-col-hl)` → (0,4,1) > 行悬停 (0,3,3)，列高亮优先 | ✅ 已解决（实测鼠标悬停第3行：列高亮格 `rgb(227,237,251)`、行悬停格 `rgb(234,240,247)`，列优先且两者协调） |

## 验证命令

```bash
# 类型检查
npx vue-tsc --noEmit -p tsconfig.app.json --incremental false

# 完整构建（vue-tsc + tsc node + vite build）
npm run build
```

当前 vue-tsc 与 vite build 均已通过。
