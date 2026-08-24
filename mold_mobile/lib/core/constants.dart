/// 业务表定义（与桌面端 excel.rs `SHEETS` 完全一致）。
/// 表名 = 中文 sheet 名；列名 = 英文 key。schema 天然兼容，不重建表。
library;

class ColumnDef {
  final String header; // 中文表头（显示用）
  final String key; // 英文列名（SQL 用）
  const ColumnDef(this.header, this.key);
}

class TableDef {
  final String name; // 表名（中文）
  final List<ColumnDef> columns;
  const TableDef(this.name, this.columns);

  List<String> get keys => columns.map((c) => c.key).toList();
}

/// 7 组业务（36 张表），顺序与桌面端 SHEETS 一致。
class Tables {
  static const screwSpec = TableDef('螺丝规格表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('客户名', 'customer'),
    ColumnDef('外部ID', 'externalId'),
    ColumnDef('客户库存码', 'customerInventoryCode'),
    ColumnDef('螺丝名称', 'name'),
    ColumnDef('螺丝头型', 'headType'),
    ColumnDef('冲头', 'punch'),
    ColumnDef('牙型', 'threadType'),
    ColumnDef('牙板', 'die'),
    ColumnDef('头/垫片大小', 'headSize'),
    ColumnDef('头高', 'headHeight'),
    ColumnDef('长度', 'length'),
    ColumnDef('牙径', 'threadDiameter'),
    ColumnDef('光钉长度', 'shankLength'),
    ColumnDef('线材', 'wireMaterial'),
    ColumnDef('电镀', 'plating'),
    ColumnDef('其他备注', 'remark'),
  ]);

  static const punchInfo = TableDef('冲头信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('规格', 'spec'),
    ColumnDef('材质', 'material'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const punchIn = TableDef('冲头入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('冲头ID', 'punchId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const punchOut = TableDef('冲头领用记录', [
    ColumnDef('领用ID', 'id'),
    ColumnDef('冲头ID', 'punchId'),
    ColumnDef('领用人', 'user'),
    ColumnDef('领用数量', 'quantity'),
    ColumnDef('领用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const punchRel = TableDef('冲头-螺丝规格关联', [
    ColumnDef('关联ID', 'id'),
    ColumnDef('冲头ID', 'punchId'),
    ColumnDef('螺丝规格ID', 'screwSpecId'),
    ColumnDef('备注', 'remark'),
  ]);
  static const punchStock = TableDef('冲头库存汇总', [
    ColumnDef('冲头ID', 'punchId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  static const dieInfo = TableDef('牙板信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('机型', 'machineType'),
    ColumnDef('线径', 'wireDiameter'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const dieIn = TableDef('牙板入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('牙板ID', 'dieId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const dieOut = TableDef('牙板领用记录', [
    ColumnDef('领用ID', 'id'),
    ColumnDef('牙板ID', 'dieId'),
    ColumnDef('领用人', 'user'),
    ColumnDef('领用数量', 'quantity'),
    ColumnDef('领用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const dieRel = TableDef('牙板-螺丝规格关联', [
    ColumnDef('关联ID', 'id'),
    ColumnDef('牙板ID', 'dieId'),
    ColumnDef('螺丝规格ID', 'screwSpecId'),
    ColumnDef('备注', 'remark'),
  ]);
  static const dieStock = TableDef('牙板库存汇总', [
    ColumnDef('牙板ID', 'dieId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  static const beltInfo = TableDef('皮带信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('适用机器', 'machine'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const beltIn = TableDef('皮带入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('皮带ID', 'beltId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const beltOut = TableDef('皮带使用记录', [
    ColumnDef('使用ID', 'id'),
    ColumnDef('皮带ID', 'beltId'),
    ColumnDef('使用人', 'user'),
    ColumnDef('使用数量', 'quantity'),
    ColumnDef('使用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const beltStock = TableDef('皮带库存汇总', [
    ColumnDef('皮带ID', 'beltId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  static const mainMoldInfo = TableDef('主模具信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('孔径', 'holeDiameter'),
    ColumnDef('对应线材', 'wireMaterial'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const mainMoldIn = TableDef('主模具入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('主模具ID', 'mainMoldId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const mainMoldOut = TableDef('主模具使用记录', [
    ColumnDef('使用ID', 'id'),
    ColumnDef('主模具ID', 'mainMoldId'),
    ColumnDef('使用人', 'user'),
    ColumnDef('使用数量', 'quantity'),
    ColumnDef('使用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const mainMoldRel = TableDef('主模具-线材关联', [
    ColumnDef('关联ID', 'id'),
    ColumnDef('主模具ID', 'mainMoldId'),
    ColumnDef('线材规格', 'wireMaterial'),
    ColumnDef('备注', 'remark'),
  ]);
  static const mainMoldStock = TableDef('主模具库存汇总', [
    ColumnDef('主模具ID', 'mainMoldId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  static const scissorInfo = TableDef('剪刀信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('口径', 'diameter'),
    ColumnDef('对应线材', 'wireMaterial'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const scissorIn = TableDef('剪刀入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('剪刀ID', 'scissorId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const scissorOut = TableDef('剪刀使用记录', [
    ColumnDef('使用ID', 'id'),
    ColumnDef('剪刀ID', 'scissorId'),
    ColumnDef('使用人', 'user'),
    ColumnDef('使用数量', 'quantity'),
    ColumnDef('使用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const scissorRel = TableDef('剪刀-线材关联', [
    ColumnDef('关联ID', 'id'),
    ColumnDef('剪刀ID', 'scissorId'),
    ColumnDef('线材规格', 'wireMaterial'),
    ColumnDef('备注', 'remark'),
  ]);
  static const scissorStock = TableDef('剪刀库存汇总', [
    ColumnDef('剪刀ID', 'scissorId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  static const upperPunchInfo = TableDef('上冲信息表', [
    ColumnDef('内部ID', 'id'),
    ColumnDef('名称', 'name'),
    ColumnDef('口径', 'diameter'),
    ColumnDef('对应线材', 'wireMaterial'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('备注', 'remark'),
  ]);
  static const upperPunchIn = TableDef('上冲入库记录', [
    ColumnDef('入库ID', 'id'),
    ColumnDef('上冲ID', 'upperPunchId'),
    ColumnDef('入库数量', 'quantity'),
    ColumnDef('入库时间', 'orderDate'),
    ColumnDef('到货状态', 'status'),
    ColumnDef('备注', 'remark'),
  ]);
  static const upperPunchOut = TableDef('上冲使用记录', [
    ColumnDef('使用ID', 'id'),
    ColumnDef('上冲ID', 'upperPunchId'),
    ColumnDef('使用人', 'user'),
    ColumnDef('使用数量', 'quantity'),
    ColumnDef('使用时间', 'useDate'),
    ColumnDef('备注', 'remark'),
  ]);
  static const upperPunchRel = TableDef('上冲-线材关联', [
    ColumnDef('关联ID', 'id'),
    ColumnDef('上冲ID', 'upperPunchId'),
    ColumnDef('线材规格', 'wireMaterial'),
    ColumnDef('备注', 'remark'),
  ]);
  static const upperPunchStock = TableDef('上冲库存汇总', [
    ColumnDef('上冲ID', 'upperPunchId'),
    ColumnDef('名称', 'name'),
    ColumnDef('当前库存', 'currentStock'),
    ColumnDef('安全库存', 'safetyStock'),
    ColumnDef('库存状态', 'status'),
  ]);

  /// 全部业务表（含建表所需完整列结构），与桌面端 SHEETS 一致。
  static const List<TableDef> all = [
    screwSpec,
    punchInfo,
    punchIn,
    punchOut,
    punchRel,
    punchStock,
    dieInfo,
    dieIn,
    dieOut,
    dieRel,
    dieStock,
    beltInfo,
    beltIn,
    beltOut,
    beltStock,
    mainMoldInfo,
    mainMoldIn,
    mainMoldOut,
    mainMoldRel,
    mainMoldStock,
    scissorInfo,
    scissorIn,
    scissorOut,
    scissorRel,
    scissorStock,
    upperPunchInfo,
    upperPunchIn,
    upperPunchOut,
    upperPunchRel,
    upperPunchStock,
  ];
}

/// 7 组业务入口（UI 导航用）：组名 + 主信息表 + 关联子表。
class BusinessGroup {
  final String name;
  final TableDef infoTable;
  final TableDef? stockTable;
  final List<TableDef> detailTables; // 入库/领用/关联等
  const BusinessGroup({
    required this.name,
    required this.infoTable,
    this.stockTable,
    this.detailTables = const [],
  });
}

const businessGroups = [
  BusinessGroup(
    name: '冲头',
    infoTable: Tables.punchInfo,
    stockTable: Tables.punchStock,
    detailTables: [Tables.punchIn, Tables.punchOut, Tables.punchRel],
  ),
  BusinessGroup(
    name: '牙板',
    infoTable: Tables.dieInfo,
    stockTable: Tables.dieStock,
    detailTables: [Tables.dieIn, Tables.dieOut, Tables.dieRel],
  ),
  BusinessGroup(
    name: '皮带',
    infoTable: Tables.beltInfo,
    stockTable: Tables.beltStock,
    detailTables: [Tables.beltIn, Tables.beltOut],
  ),
  BusinessGroup(
    name: '主模具',
    infoTable: Tables.mainMoldInfo,
    stockTable: Tables.mainMoldStock,
    detailTables: [Tables.mainMoldIn, Tables.mainMoldOut, Tables.mainMoldRel],
  ),
  BusinessGroup(
    name: '剪刀',
    infoTable: Tables.scissorInfo,
    stockTable: Tables.scissorStock,
    detailTables: [Tables.scissorIn, Tables.scissorOut, Tables.scissorRel],
  ),
  BusinessGroup(
    name: '上冲',
    infoTable: Tables.upperPunchInfo,
    stockTable: Tables.upperPunchStock,
    detailTables: [Tables.upperPunchIn, Tables.upperPunchOut, Tables.upperPunchRel],
  ),
];

/// 螺丝规格表详情关联的冲头/牙板信息表名。
const punchInfoTable = '冲头信息表';
const dieInfoTable = '牙板信息表';
