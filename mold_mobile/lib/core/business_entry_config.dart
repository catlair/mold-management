/// 通用业务录入配置：为皮带/主模具/剪刀/上冲等「无重复检测、自由文本录入」
/// 的业务组提供配置化录入支持（对齐 PC 端表单，全为自由文本输入）。
///
/// ID 前缀对齐桌面端 get_sheet_prefix；云端 next_id seq 名见 [seqName]。
library;

import 'constants.dart';

class BusinessEntryConfig {
  /// 资源名（如 '皮带'）。
  final String resourceName;
  final TableDef infoTable;
  final TableDef inTable;
  final TableDef outTable;
  final TableDef stockTable;
  /// 子表中关联主表的列 key（如 beltId）。
  final String itemIdKey;
  /// 子表库存汇总表中关联主表的列 key（如 beltId）。
  final String stockIdKey;
  /// 主表 ID 前缀（如 PD）。
  final String infoPrefix;
  /// 入库表 ID 前缀（如 PG）。
  final String inPrefix;
  /// 使用/领用表 ID 前缀（如 PS）。
  final String outPrefix;
  /// 云端 next_id 序列名（主表/入库/使用）。
  final String seqName;
  final String inSeqName;
  final String outSeqName;
  /// 入库动作文案（如 '皮带入库'）。
  final String inLabel;
  /// 使用/领用动作文案（如 '皮带使用'）。
  final String outLabel;

  const BusinessEntryConfig({
    required this.resourceName,
    required this.infoTable,
    required this.inTable,
    required this.outTable,
    required this.stockTable,
    required this.itemIdKey,
    required this.stockIdKey,
    required this.infoPrefix,
    required this.inPrefix,
    required this.outPrefix,
    required this.seqName,
    required this.inSeqName,
    required this.outSeqName,
    required this.inLabel,
    required this.outLabel,
  });
}

/// 4 个自由录入业务组配置（皮带/主模具/剪刀/上冲）。
/// 冲头/牙板有重复检测与专用页面，不在此列。
const List<BusinessEntryConfig> kBusinessEntryConfigs = [
  BusinessEntryConfig(
    resourceName: '皮带',
    infoTable: Tables.beltInfo,
    inTable: Tables.beltIn,
    outTable: Tables.beltOut,
    stockTable: Tables.beltStock,
    itemIdKey: 'beltId',
    stockIdKey: 'beltId',
    infoPrefix: 'PD',
    inPrefix: 'PG',
    outPrefix: 'PS',
    seqName: 'belt',
    inSeqName: 'belt_in',
    outSeqName: 'belt_usage',
    inLabel: '皮带入库',
    outLabel: '皮带使用',
  ),
  BusinessEntryConfig(
    resourceName: '主模具',
    infoTable: Tables.mainMoldInfo,
    inTable: Tables.mainMoldIn,
    outTable: Tables.mainMoldOut,
    stockTable: Tables.mainMoldStock,
    itemIdKey: 'mainMoldId',
    stockIdKey: 'mainMoldId',
    infoPrefix: 'ZM',
    inPrefix: 'ZG',
    outPrefix: 'ZS',
    seqName: 'main_mold',
    inSeqName: 'main_mold_in',
    outSeqName: 'main_mold_usage',
    inLabel: '主模具入库',
    outLabel: '主模具使用',
  ),
  BusinessEntryConfig(
    resourceName: '剪刀',
    infoTable: Tables.scissorInfo,
    inTable: Tables.scissorIn,
    outTable: Tables.scissorOut,
    stockTable: Tables.scissorStock,
    itemIdKey: 'scissorId',
    stockIdKey: 'scissorId',
    infoPrefix: 'JD',
    inPrefix: 'JG',
    outPrefix: 'JS',
    seqName: 'scissor',
    inSeqName: 'scissor_in',
    outSeqName: 'scissor_usage',
    inLabel: '剪刀入库',
    outLabel: '剪刀使用',
  ),
  BusinessEntryConfig(
    resourceName: '上冲',
    infoTable: Tables.upperPunchInfo,
    inTable: Tables.upperPunchIn,
    outTable: Tables.upperPunchOut,
    stockTable: Tables.upperPunchStock,
    itemIdKey: 'upperPunchId',
    stockIdKey: 'upperPunchId',
    infoPrefix: 'SC',
    inPrefix: 'SG',
    outPrefix: 'SS',
    seqName: 'upper_punch',
    inSeqName: 'upper_punch_in',
    outSeqName: 'upper_punch_usage',
    inLabel: '上冲入库',
    outLabel: '上冲使用',
  ),
];

/// 按信息表名查找业务录入配置（无则返回 null，表示该表只读）。
BusinessEntryConfig? entryConfigOf(TableDef table) {
  for (final c in kBusinessEntryConfigs) {
    if (c.infoTable.name == table.name) return c;
  }
  return null;
}
