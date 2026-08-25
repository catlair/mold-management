/// TDesign UI 试水演示页（分支 feat/mobile-tdesign-ui）。
/// 用「螺丝规格」业务场景展示 tdesign_flutter 组件观感，便于评估是否全端切换。
/// 仅本页使用 TDesign 组件，不影响既有 Material 页面；评估后可整页删除。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import 'theme.dart';

class TDesignDemoPage extends StatefulWidget {
  const TDesignDemoPage({super.key});

  @override
  State<TDesignDemoPage> createState() => _TDesignDemoPageState();
}

class _TDesignDemoPageState extends State<TDesignDemoPage> {
  String _filter = '全部';
  bool _onlyStock = false;
  final _searchCtrl = TextEditingController();

  static const List<Map<String, Object>> _specs = [
    {'id': 'LS0007', 'name': '4.2 × 13', 'stock': 128, 'tag': '冲头', 'hot': true},
    {'id': 'LS0019', 'name': '4.2 × 12', 'stock': 0, 'tag': '冲头', 'hot': false},
    {'id': 'LS0063', 'name': '4.8 × 16', 'stock': 64, 'tag': '牙板', 'hot': false},
    {'id': 'LS0112', 'name': '5.0 × 20', 'stock': 12, 'tag': '主模具', 'hot': true},
  ];

  List<Map<String, Object>> get _filtered {
    return _specs.where((s) {
      if (!_filterIsAll && s['tag'] != _filter) return false;
      if (_onlyStock && (s['stock'] as int) <= 0) return false;
      final kw = _searchCtrl.text.trim();
      if (kw.isNotEmpty && !(s['name'] as String).contains(kw) && !(s['id'] as String).contains(kw)) {
        return false;
      }
      return true;
    }).toList();
  }

  bool get _filterIsAll => _filter == '全部';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 按应用配色定制的 TDesign 令牌（仅暗色需要覆盖；浅色用官方默认）。
  TDThemeData _tdTheme(bool dark) {
    final TDThemeData base = TDThemeData.defaultData();
    if (!dark) return base;
    Color soft(Color c, double a) => c.withValues(alpha: a);
    return base.copyWithTDThemeData('mold-dark', colorMap: <String, Color>{
      // 背景/容器：对齐应用卡片体系
      'bgColorPage': kBg,
      'bgColorContainer': kCard,
      'bgColorSecondaryContainer': kSurface,
      'bgColorContainerHover': kSurface,
      'bgColorContainerActive': kCard,
      'whiteColor1': kCard,
      // 品牌 → 应用主色
      'brandNormalColor': kPrimary,
      'brandHoverColor': kPrimary,
      'brandActiveColor': kPrimary,
      'brandFocusColor': kPrimary,
      'brandDisabledColor': soft(kPrimary, 0.35),
      'brandLightColor': soft(kPrimary, 0.16),
      'brandColorLightHover': soft(kPrimary, 0.24),
      // 语义色 → 应用语义色
      'successNormalColor': kOk,
      'successLightColor': soft(kOk, 0.18),
      'warningNormalColor': kWarn,
      'warningLightColor': soft(kWarn, 0.18),
      'errorNormalColor': kDanger,
      'errorLightColor': soft(kDanger, 0.16),
      // 文字：暗色下改浅色系
      'fontGyColor1': kText,
      'fontGyColor2': kTextDim,
      'fontGyColor3': kTextDim,
      'fontGyColor4': kTextDim,
      // 分隔线/中性面
      'grayColor1': kSurface,
      'grayColor2': kBorder,
      'grayColor3': kBorder,
    });
  }

  void _toast(String msg) {
    TDToast.showText(msg, context: context);
  }

  Future<void> _confirmDelete(Map<String, Object> s) async {
    await showDialog(
      context: context,
      builder: (_) => TDConfirmDialog(
        title: '删除规格',
        content: '确定删除 ${s['id']}（${s['name']}）吗？该操作不可恢复。',
        buttonText: '删除',
        showCloseButton: true,
        action: () {
          Navigator.pop(context);
          _toast('已删除 ${s['id']}（演示）');
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 暗色模式：把 TDesign 令牌整体映射到应用配色（消除白卡黑字割裂感）；
    // 浅色模式：沿用官方默认主题（视觉已验证可接受）。
    final bool dark = identical(kBg, kBgDark);
    return TDTheme(
      data: _tdTheme(dark),
      child: Scaffold(
        backgroundColor: kBg,
        appBar: TDNavBar(
          title: 'TDesign 组件试水',
          backgroundColor: kSurface,
          titleColor: kText,
          useDefaultBack: true,
          backIconColor: kText,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            _buildSearchBar(),
            const SizedBox(height: 12),
            _buildFilterRow(),
            const SizedBox(height: 12),
            _buildSpecList(),
            const SizedBox(height: 16),
            _buildFormSection(),
            const SizedBox(height: 16),
            _buildButtonShowcase(),
          ],
        ),
      ),
    );
  }

  // 搜索框：TDInput
  Widget _buildSearchBar() {
    return TDInput(
      controller: _searchCtrl,
      hintText: '搜索规格名称 / 库存码',
      leftIcon: const Icon(Icons.search),
      backgroundColor: kCard,
      onChanged: (_) => setState(() {}),
    );
  }

  // 筛选：TDTag 选择态 + TDSwitch
  Widget _buildFilterRow() {
    const groups = ['全部', '冲头', '牙板', '主模具'];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                for (final g in groups)
                  GestureDetector(
                    onTap: () => setState(() => _filter = g),
                    child: TDTag(
                      g,
                      theme: (_filterIsAll ? g == '全部' : g == _filter)
                          ? TDTagTheme.primary
                          : TDTagTheme.defaultTheme,
                      size: TDTagSize.large,
                    ),
                  ),
              ],
            ),
          ),
          TDText('仅看有货', style: TextStyle(color: kTextDim, fontSize: 13)),
          const SizedBox(width: 6),
          SizedBox(
            height: 24,
            child: FittedBox(
              child: TDSwitch(
                isOn: _onlyStock,
                onChanged: (v) {
                  setState(() => _onlyStock = v);
                  return v;
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 列表：TDCellGroup / TDCell + TDTag
  Widget _buildSpecList() {
    final items = _filtered;
    if (items.isEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: 4),
        child: const TDEmpty(emptyText: '无匹配规格'),
      );
    }
    return TDCellGroup(
      title: '螺丝规格表（${items.length}）',
      theme: TDCellGroupTheme.cardTheme,
      cells: [
        for (final s in items)
          TDCell(
            title: '${s['name']}',
            description: '客户库存码 ${s['id']} · 库存 ${s['stock']} 支',
            noteWidget: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s['hot'] == true) ...[
                  const TDTag('常用', theme: TDTagTheme.warning, size: TDTagSize.small),
                  const SizedBox(width: 6),
                ],
                (s['stock'] as int) > 0
                    ? const TDTag('在库', theme: TDTagTheme.success, size: TDTagSize.small)
                    : const TDTag('缺货', theme: TDTagTheme.danger, size: TDTagSize.small),
              ],
            ),
            arrow: true,
            onClick: (cell) => _toast('查看 ${s['id']}（演示）'),
            onLongPress: (cell) => _confirmDelete(s),
          ),
      ],
    );
  }

  // 表单控件：TDInput / TDSwitch / TDStepper 等
  Widget _buildFormSection() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TDText('快速录入（演示）',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kText)),
          const SizedBox(height: 10),
          TDInput(
            hintText: '规格名称，如 4.2 × 13',
            backgroundColor: Colors.transparent,
          ),
          Divider(height: 1, color: kBorder),
          TDInput(
            hintText: '外部 ID / 备注',
            backgroundColor: Colors.transparent,
          ),
          Divider(height: 1, color: kBorder),
          Row(
            children: [
              TDText('数量', style: TextStyle(color: kTextDim, fontSize: 13)),
              const Spacer(),
              const TDStepper(theme: TDStepperTheme.filled, value: 100, step: 10, min: 0, max: 9999),
            ],
          ),
        ],
      ),
    );
  }

  // 按钮：各形态一览
  Widget _buildButtonShowcase() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TDText('按钮形态',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kText)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TDButton(
                text: '新增记录',
                type: TDButtonType.fill,
                theme: TDButtonTheme.primary,
                onTap: () => _toast('新增（演示）'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TDButton(
                text: '批量导入',
                type: TDButtonType.outline,
                theme: TDButtonTheme.primary,
                onTap: () => _toast('导入（演示）'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TDButton(
                text: '清空日志',
                type: TDButtonType.outline,
                theme: TDButtonTheme.danger,
                onTap: () => _toast('危险操作（演示）'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
