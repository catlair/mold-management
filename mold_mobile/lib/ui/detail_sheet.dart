/// 记录详情：通用底部弹层（非螺丝表）+ 螺丝专属全屏详情页（含关联冲头/牙板）。
library;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/attachment_service.dart';
import '../services/auth_service.dart';
import 'theme.dart';
import 'widgets/tolerance_text.dart';

/// 通用底部弹层：显示一条记录的全部字段（非螺丝表使用）。
void showDetailSheet(
  BuildContext context,
  TableDef table,
  Map<String, Object?> row,
) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _DetailSheet(table: table, row: row),
  );
}

/// 螺丝专属全屏详情页（含关联冲头/牙板列表）。
Future<void> showScrewDetail(
  BuildContext context,
  Map<String, Object?> row,
) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => _ScrewDetailPage(row: row)),
  );
}

/// 冲头/牙板全屏详情页（含关联螺丝列表，可点击进入螺丝详情）。
Future<void> showToolDetail(
  BuildContext context,
  TableDef table,
  Map<String, Object?> row,
) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _ToolDetailPage(table: table, row: row),
    ),
  );
}

/// 冲头/牙板详情页：记录字段 + 关联螺丝列表。
class _ToolDetailPage extends StatefulWidget {
  final TableDef table;
  final Map<String, Object?> row;
  const _ToolDetailPage({required this.table, required this.row});

  @override
  State<_ToolDetailPage> createState() => _ToolDetailPageState();
}

class _ToolDetailPageState extends State<_ToolDetailPage> {
  List<Map<String, Object?>> _screws = [];
  String _err = '';

  bool get _isPunch => widget.table == Tables.punchInfo;

  String _s(String key) => '${widget.row[key] ?? ''}'.trim();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = _s('id');
    try {
      final screws = _isPunch
          ? await DbService.instance.punchesScrews(id)
          : await DbService.instance.diesScrews(id);
      if (!mounted) return;
      setState(() => _screws = screws);
    } catch (e) {
      if (!mounted) return;
      setState(() => _err = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _s('name').isEmpty ? '#${_s('id')}' : _s('name');
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        title: Text(_isPunch ? '冲头详情' : '牙板详情'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          // 记录字段卡片
          _toolFieldsCard(name),
          const SizedBox(height: 10),
          // 关联螺丝卡片
          _screwsCard(),
          if (_err.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('关联螺丝读取失败：$_err',
                  style: TextStyle(color: kWarn, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  /// 记录字段卡片（复用字段展示）。
  Widget _toolFieldsCard(String name) {
    final fields = <Widget>[
      _fieldRow('名称', name),
    ];
    for (final c in widget.table.columns) {
      if (c.key == 'id' || c.key == 'name') continue;
      final v = widget.row[c.key];
      final text = v == null || '$v'.trim().isEmpty ? '—' : '$v';
      fields.add(_fieldRow(c.header, text));
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(children: fields),
      ),
    );
  }

  Widget _fieldRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label,
                style: TextStyle(color: kTextDim, fontSize: 13)),
          ),
          Expanded(
            child: SelectableText(value,
                style: TextStyle(color: kText, fontSize: 14)),
          ),
        ],
      ),
    );
  }

  /// 关联螺丝卡片。
  Widget _screwsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.settings_suggest, color: kPrimary, size: 18),
                const SizedBox(width: 6),
                Text('关联螺丝规格',
                    style: TextStyle(
                        color: kText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                if (_screws.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: kPrimary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('${_screws.length} 个',
                        style: TextStyle(
                            color: kPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (_screws.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text('无关联螺丝',
                    style: TextStyle(color: kTextDim, fontSize: 13)),
              )
            else
              ..._screws.map((r) => _screwTile(r)),
          ],
        ),
      ),
    );
  }

  /// 关联螺丝条目：名称 + 头型/螺纹类型，点击进入螺丝详情。
  Widget _screwTile(Map<String, Object?> r) {
    String f(String k) => '${r[k] ?? ''}'.trim();
    final name = f('name').isEmpty ? '#${f('id')}' : f('name');
    final headType = f('headType');
    final threadType = f('threadType');
    final lines = <String>[
      if (headType.isNotEmpty) '头型 $headType',
      if (threadType.isNotEmpty) '牙型 $threadType',
    ];
    // 关联螺丝条目（简单卡片）
    return InkWell(
      onTap: () => showScrewDetail(context, r),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: kPrimary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: kPrimary.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: TextStyle(
                          color: kText,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  if (lines.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(lines.join('  ·  '),
                        style: TextStyle(
                            color: kTextDim, fontSize: 12.5),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: kTextDim, size: 18),
          ],
        ),
      ),
    );
  }
}

class _DetailSheet extends StatelessWidget {
  final TableDef table;
  final Map<String, Object?> row;
  const _DetailSheet({required this.table, required this.row});

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final c in table.columns) {
      final v = row[c.key];
      final text = v == null || '$v'.trim().isEmpty ? '—' : '$v';
      items.add(_field(c.header, text));
    }
    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (_, controller) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      table.name,
                      style: TextStyle(
                          color: kText,
                          fontSize: 16,
                          fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: kTextDim),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(color: kBorder, height: 1),
            Expanded(
              child: ListView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: items,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label,
                style: TextStyle(color: kTextDim, fontSize: 13)),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(color: kText, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

/// 螺丝详情页：头部规格 + 关联冲头/牙板卡片 + 备注。
class _ScrewDetailPage extends StatefulWidget {
  final Map<String, Object?> row;
  const _ScrewDetailPage({required this.row});

  @override
  State<_ScrewDetailPage> createState() => _ScrewDetailPageState();
}

class _ScrewDetailPageState extends State<_ScrewDetailPage> {
  List<Map<String, Object?>> _punches = [];
  List<Map<String, Object?>> _dies = [];
  bool _loaded = false;
  String _err = '';
  List<ScrewAttachmentMeta> _attachments = [];
  bool _attLoading = false;
  String _attErr = '';

  String _s(String key) => '${widget.row[key] ?? ''}'.trim();

  String get _screwId => _s('id');

  @override
  void initState() {
    super.initState();
    _load();
    _loadAttachments();
  }

  Future<void> _load() async {
    try {
      final id = _screwId;
      final results = await Future.wait([
        DbService.instance.screwPunches(id),
        DbService.instance.screwDies(id),
      ]);
      if (!mounted) return;
      setState(() {
        _punches = results[0];
        _dies = results[1];
        _loaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = '$e';
        _loaded = true;
      });
    }
  }

  Future<void> _loadAttachments() async {
    if (_screwId.isEmpty) return;
    setState(() => _attLoading = true);
    try {
      final list = await AttachmentService.instance.listForScrew(_screwId);
      if (!mounted) return;
      setState(() {
        _attachments = list;
        _attLoading = false;
        _attErr = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _attLoading = false;
        _attErr = '附件读取失败：$e';
      });
    }
  }

  Future<void> _pickAndUpload() async {
    if (!AuthService.instance.isLoggedIn) {
      _toast('附件需登录后上传');
      return;
    }
    if (_screwId.isEmpty) {
      _toast('无法识别螺丝，无法上传附件');
      return;
    }
    try {
      final picked =
          await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      _toast('正在上传…');
      await AttachmentService.instance.upload(
        screwSpecId: _screwId,
        bytes: bytes,
        fileName: picked.name.isNotEmpty ? picked.name : 'attachment.png',
        mimeType: picked.mimeType,
        displayName: picked.name.isNotEmpty ? picked.name : '图片',
      );
      if (!mounted) return;
      _toast('上传成功');
      _loadAttachments();
    } catch (e) {
      if (!mounted) return;
      _toast('上传失败：$e');
    }
  }

  Future<void> _deleteAttachment(ScrewAttachmentMeta meta) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除附件'),
        content: Text('确定删除「${meta.displayName}」吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AttachmentService.instance.delete(meta);
      if (!mounted) return;
      _toast('已删除');
      _loadAttachments();
    } catch (e) {
      if (!mounted) return;
      _toast('删除失败：$e');
    }
  }

  void _viewAttachment(ScrewAttachmentMeta meta) {
    final url = AttachmentService.instance.publicUrl(meta);
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            if (url.isNotEmpty)
              InteractiveViewer(
                child: Image.network(
                  url,
                  errorBuilder: (_, __, ___) => const Center(
                      child: Text('加载失败',
                          style: TextStyle(color: Colors.white))),
                ),
              )
            else
              const Center(
                  child: Text('无法获取图片', style: TextStyle(color: Colors.white))),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: kSurface,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final name = _s('name').isEmpty ? '#${_s('id')}' : _s('name');
    final headType = _s('headType');
    final threadType = _s('threadType');

    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        title: const Text('螺丝详情'),
        actions: [
          IconButton(
            tooltip: '上传附件',
            icon: const Icon(Icons.attach_file),
            onPressed: _pickAndUpload,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          _headerCard(name, headType, threadType),
          const SizedBox(height: 10),
          _specCard(),
          const SizedBox(height: 10),
          if (_loaded && _err.isEmpty) ...[
            _relatedCard(
              icon: Icons.gesture,
              color: kPunch,
              title: '关联冲头',
              rows: _punches,
              fallback: _s('punch'),
              emptyHint: '无关联冲头',
              noneTitle: '无需冲头',
              noneHint: '该螺丝无需额外冲头',
              itemBuilder: (r) => _punchTile(r),
            ),
            const SizedBox(height: 10),
            _relatedCard(
              icon: Icons.grid_on,
              color: kDie,
              title: '关联牙板',
              rows: _dies,
              fallback: _s('die'),
              emptyHint: '无关联牙板',
              noneTitle: '无需牙板',
              noneHint: '该螺丝无需额外牙板',
              itemBuilder: (r) => _dieTile(r),
            ),
            const SizedBox(height: 10),
          ] else if (_loaded && _err.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('关联数据读取失败：$_err',
                  style: TextStyle(color: kWarn, fontSize: 13)),
            ),
          _remarkCard(),
          const SizedBox(height: 10),
          _attachmentCard(),
        ],
      ),
    );
  }

  Widget _attachmentCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library_outlined,
                    size: 18, color: kPrimary),
                const SizedBox(width: 6),
                Text('附件（${_attachments.length}）',
                    style: TextStyle(
                        color: kText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 10),
            if (_attLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                    child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2))),
              )
            else if (_attErr.isNotEmpty)
              Text(_attErr,
                  style: TextStyle(color: kWarn, fontSize: 13))
            else if (_attachments.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text('暂无附件，点右上角 + 上传图纸',
                    style: TextStyle(color: kTextDim, fontSize: 13)),
              )
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _attachments.map((m) {
                  final url = AttachmentService.instance.publicUrl(m);
                  return GestureDetector(
                    onTap: () => _viewAttachment(m),
                    onLongPress: () => _deleteAttachment(m),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: url.isNotEmpty
                              ? Image.network(
                                  url,
                                  width: 76,
                                  height: 76,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(
                                    width: 76,
                                    height: 76,
                                    color: kSurface,
                                    alignment: Alignment.center,
                                    child: const Icon(Icons.broken_image_outlined,
                                        color: Colors.grey),
                                  ),
                                )
                              : Container(
                                  width: 76,
                                  height: 76,
                                  color: kSurface,
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.image_outlined),
                                ),
                        ),
                        const SizedBox(height: 4),
                        SizedBox(
                          width: 76,
                          child: Text(
                            m.fileName.length > 10
                                ? '${m.fileName.substring(0, 10)}…'
                                : m.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: kTextDim, fontSize: 10),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _headerCard(String name, String headType, String threadType) {
    final customer = _s('customer');
    final externalId = _s('externalId');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                style: TextStyle(
                    color: kText,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    height: 1.2)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (headType.isNotEmpty) _tag('头型 $headType', kPrimary),
                if (threadType.isNotEmpty) _tag('牙型 $threadType', kSecondary),
                if (customer.isNotEmpty) _tag(customer, kTagGray),
                if (externalId.isNotEmpty) _tag('外: $externalId', kTagGray),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _specCard() {
    final pairs = <(String, String)>[
      ('牙径', _s('threadDiameter')),
      ('长度', _s('length')),
      ('头/垫片', _s('headSize')),
      ('头高', _s('headHeight')),
      ('光钉长度', _s('shankLength')),
      ('线材', _s('wireMaterial')),
      ('电镀', _s('plating')),
    ];
    final shown = pairs.where((p) => p.$2.isNotEmpty).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('规格参数',
                style: TextStyle(
                    color: kText, fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            _kvGrid(shown),
          ],
        ),
      ),
    );
  }

  Widget _kvGrid(List<(String, String)> pairs) {
    final rows = <Widget>[];
    for (var i = 0; i < pairs.length; i += 2) {
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _kv(pairs[i].$1, pairs[i].$2)),
          if (i + 1 < pairs.length)
            Expanded(child: _kv(pairs[i + 1].$1, pairs[i + 1].$2)),
        ],
      ));
    }
    return Column(
      children: List.generate(rows.length * 2 - 1, (i) {
        if (i.isOdd) return const SizedBox(height: 10);
        return rows[i ~/ 2];
      }),
    );
  }

  Widget _kv(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: kTextDim, fontSize: 12)),
        const SizedBox(height: 2),
        // 非对称公差（如 99+0.05/-0.02）渲染为上下结构，其余值原样。
        ToleranceText(
          value,
          style: TextStyle(
              color: kText, fontSize: 14, fontWeight: FontWeight.w500),
          smallStyle: TextStyle(
              color: kText, fontSize: 10, height: 1.0, fontWeight: FontWeight.w400),
        ),
      ],
    );
  }

  Widget _relatedCard({
    required IconData icon,
    required Color color,
    required String title,
    required List<Map<String, Object?>> rows,
    required String fallback,
    required String emptyHint,
    // 当主表配置为「无」（无需）时：表头改为「无需冲头/无需牙板」，
    // 内容提示「该螺丝无需额外冲头/牙板」，与「无关联(未配置)」明确区分。
    required String noneTitle,
    required String noneHint,
    required Widget Function(Map<String, Object?>) itemBuilder,
  }) {
    final isNone = fallback == '无';
    final hasRows = rows.isNotEmpty;
    final hasFallback = fallback.isNotEmpty && !isNone;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 18),
                const SizedBox(width: 6),
                Text(isNone ? noneTitle : title,
                    style: TextStyle(
                        color: kText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                if (hasRows)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('${rows.length} 个',
                        style: TextStyle(
                            color: color,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (hasRows)
              ...rows.map(itemBuilder)
            else if (hasFallback)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _fallbackTile(fallback),
              )
            else if (isNone)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(noneHint,
                    style: TextStyle(color: kTextDim, fontSize: 13)),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(emptyHint,
                    style: TextStyle(color: kTextDim, fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _punchTile(Map<String, Object?> r) {
    String f(String k) => '${r[k] ?? ''}'.trim();
    final name = f('name').isEmpty ? '#${f('id')}' : f('name');
    final spec = f('spec');
    final material = f('material');
    return _relatedItem(
      title: name,
      lines: [
        if (spec.isNotEmpty && spec != '*') '规格 $spec',
        if (material.isNotEmpty) '材质 $material',
      ],
      stock: _stockInfo(r),
      color: kPunch,
      onTap: () => showToolDetail(context, Tables.punchInfo, r),
    );
  }

  Widget _dieTile(Map<String, Object?> r) {
    String f(String k) => '${r[k] ?? ''}'.trim();
    final name = f('name').isEmpty ? '#${f('id')}' : f('name');
    final machine = f('machineType');
    final wire = f('wireDiameter');
    return _relatedItem(
      title: name,
      lines: [
        if (machine.isNotEmpty) '机型 $machine',
        if (wire.isNotEmpty) '线径 $wire',
      ],
      stock: _stockInfo(r),
      color: kDie,
      onTap: () => showToolDetail(context, Tables.dieInfo, r),
    );
  }

  /// 解析关联项库存：返回 (当前库存, 安全库存, 状态文案, 状态颜色)。
  /// 对齐桌面端：currentStock < safetyStock 时「需入库」(红)，否则「安全」(绿)。
  ({String current, String safety, String status, Color color})? _stockInfo(
      Map<String, Object?> r) {
    String f(String k) => '${r[k] ?? ''}'.trim();
    final current = f('currentStock');
    final safety = f('safetyStock');
    if (current.isEmpty && safety.isEmpty) return null;
    final statusRaw = f('stockStatus');

    Color color;
    String status;
    if (statusRaw.isNotEmpty) {
      final low = statusRaw.contains('需入库') ||
          statusRaw.contains('需订购') ||
          statusRaw.contains('缺') ||
          statusRaw.contains('低');
      status = low ? '需入库' : '安全';
      color = low ? kDanger : kOk;
    } else if (current.isNotEmpty &&
        safety.isNotEmpty &&
        double.tryParse(current) != null &&
        double.tryParse(safety) != null) {
      final low = double.parse(current) < double.parse(safety);
      status = low ? '需入库' : '安全';
      color = low ? kDanger : kOk;
    } else {
      status = '—';
      color = kTextDim;
    }
    return (current: current, safety: safety, status: status, color: color);
  }

  Widget _relatedItem({
    required String title,
    required List<String> lines,
    required ({String current, String safety, String status, Color color})? stock,
    required Color color,
    VoidCallback? onTap,
  }) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title,
                  style: TextStyle(
                      color: kText,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ),
            Icon(Icons.chevron_right,
                color: onTap != null ? color.withValues(alpha: 0.8) : kTextDim,
                size: 18),
          ],
        ),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(lines.join('  ·  '),
              style: TextStyle(color: kTextDim, fontSize: 12.5),
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        ],
        if (stock != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              // 当前库存
              Text('当前库存',
                  style: TextStyle(color: kTextDim, fontSize: 12)),
              const SizedBox(width: 6),
              Text(stock.current.isEmpty ? '—' : stock.current,
                  style: TextStyle(
                      color: stock.color,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              Text('安全库存',
                  style: TextStyle(color: kTextDim, fontSize: 12)),
              const SizedBox(width: 6),
              Text(stock.safety.isEmpty ? '—' : stock.safety,
                  style: TextStyle(
                      color: kText, fontSize: 13.5,
                      fontWeight: FontWeight.w500)),
              const Spacer(),
              _stockBadge(stock),
            ],
          ),
        ],
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: content,
            )
          : InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: content,
              ),
            ),
    );
  }

  Widget _stockBadge(
      ({String current, String safety, String status, Color color}) stock) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: stock.color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: stock.color.withValues(alpha: 0.35)),
      ),
      child: Text(stock.status,
          style: TextStyle(
              color: stock.color, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }

  Widget _fallbackTile(String text) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: kTextDim, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(color: kText, fontSize: 13.5)),
          ),
        ],
      ),
    );
  }

  Widget _remarkCard() {
    final remark = _s('remark');
    if (remark.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('备注',
                style: TextStyle(
                    color: kText, fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(remark,
                style: TextStyle(
                    color: kTextDim, fontSize: 13.5, height: 1.5)),
          ],
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 12.5, fontWeight: FontWeight.w500)),
    );
  }
}
