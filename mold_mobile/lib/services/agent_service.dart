/// AI 助手服务：调用 OpenAI 兼容接口（流式），并将本地业务数据
/// 打包为上下文注入系统提示词，让助手基于真实数据回答（对齐 PC 端 agent.rs）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart' show XFile;

import '../core/constants.dart';
import '../data/db_service.dart';
import 'agent_change_executor.dart';
import 'agent_config.dart';

/// 一次 AI 对话的最终结果：回答正文 + 思考过程 + 已执行的变更结果 + 待确认的变更。
class AgentChatResult {
  final String answer;
  final String? reasoning;
  final List<AgentChangeResult> changeResults;
  /// 高风险变更（删除/导入/敏感路径），需用户确认后执行（对齐 PC 端 needsConfirm）。
  final List<AgentChange> pendingChanges;
  const AgentChatResult({
    required this.answer,
    this.reasoning,
    this.changeResults = const [],
    this.pendingChanges = const [],
  });
}

/// 单条对话消息。
class AgentMessage {
  final String role; // user | assistant
  final String content;
  final String? reasoning;
  /// 本地图片文件（仅 user 消息；AI 多模态输入）。
  /// 用 XFile 而非路径：io 平台可直接 readAsBytes，Web 平台（PWA）同样支持。
  final List<XFile> images;
  const AgentMessage({
    required this.role,
    required this.content,
    this.reasoning,
    this.images = const [],
  });

  bool get hasImages => images.isNotEmpty;

  /// 历史消息序列化（历史不带图片，保持纯文本）。
  Map<String, dynamic> toJson() => {'role': role, 'content': content};

  AgentMessage copyWith({
    String? role,
    String? content,
    String? reasoning,
    List<XFile>? images,
  }) =>
      AgentMessage(
        role: role ?? this.role,
        content: content ?? this.content,
        reasoning: reasoning ?? this.reasoning,
        images: images ?? this.images,
      );
}

/// 流式回调：收到一段增量（正文或 reasoning）。
typedef AgentStreamCallback = void Function({
  required String text,
  required bool isReasoning,
});

class AgentService {
  AgentService._();
  static final AgentService instance = AgentService._();

  /// 业务领域规则提示词（完整移植 PC 端 BUSINESS_RULES_PROMPT）。
  /// 重点是冲头命名体系，让 AI 能识别「30R」=「JMR M30」等简写。
  static const String _businessRulesPrompt = '''
【螺丝规格业务规则（务必遵循）】
1. 头型与牙型是两个独立维度，不要混淆：
   - 头型（头部形状）：厂内生产用代码——P形=锅头/平圆头/半圆头、B形=圆扁头、V形=毛菇头、R形=盘头等（主人确认 P/B/V/R 主要给生产用）；行业参考补充 T形=大扁头、F形=平头（Flat，平的；平头可为 C 圆柱头或 K 沉头）、I形=圆柱头、O形=半沉头、外六角。**这些字母代码是厂内生产内部标识，客户一般非专业、不关心中文术语、只看样品或图纸；与客户沟通或生成面向客户的文档时，不要使用代码术语，以样品/图纸为准。**
   - 牙型（螺纹牙形）：A=TP1尖尾（尖尾自攻）、B=TP2单牙、M=机牙，此三者为主人确认的厂内代码；行业补充：BT=单牙割尾、PTT=三角双牙、BTT=三角单牙、STT=三角机牙、CTT。锁塑料用 TP2/TP2割尾/三角牙/TP1；锁钣金有螺纹用 M，无螺纹用三角牙。
2. 螺丝规格命名格式 `M{牙径}-{牙距}*{长度}`（可带文字后缀），例如 `M3-24*8`、`M2-18*8`：
   - 开头的 M 表示普通牙（机牙），基本是默认，一般可忽略。
   - 牙径：如 3、2、4（mm）。
   - 牙距：数字=英制 TPI（如 24、18）；小数=公制 mm（如 1.1、0.7）。
   - 长度：如 8。
   - 无牙距标注时按标准为机牙（M 牙），如 `M4-0.7` 的 0.7 即公制牙距。
   - 特殊需求以文字后缀，如「割尾」。
3. 牙型与可加工长度：A 牙=尖尾自攻；B 牙（TP2 单牙）能做的螺丝长度受牙板规格、机型限制；长度限制规则 A/B 牙同理。**A 牙牙板可兼做 B 牙（2026-08-09 主人补充）**：A 牙牙板长度含尖尾部分，只要比目标 B 牙足够长并留有尖尾余量，即可做对应 B 牙螺丝。例如「2.5*12 的 A 牙牙板」可做「2.5*8 的 B 牙」。**新品螺丝配模推荐时不要只筛 B 牙牙板**——A 牙牙板（长度足够）也是合法候选，但投产前需由工艺人员确认牙板长度余量。
4. 含义示例：`M3-24*8 割尾`=牙径 3、英制牙距 24、长度 8、割尾特殊需求；`M2-18*8`=牙径 2、英制牙距 18、长度 8、尖尾 A 牙。
5. 牙板/螺丝规格中的特殊后缀标记（出现在名称或规格字段末尾，如「M6-2.6*45F」「M4.2-14*19 D/W」），用于快速识别适配的牙板类别：
   - **F 尾** = 适配沉头螺丝的牙板（头型为沉头）。
   - **D/W 尾** = 墙钉/木牙钉专用牙板（特殊用途，软质基材无需预钻孔固定）。
   - 其他后缀标记按字面意义理解，主人补充后纳入规则。AI 在数据库中检索带这些标记的牙板/螺丝时按字段末尾字面匹配。
6. 冲头（打头冲）规格：冷镦打头只成型**头部形状 + 驱动槽**（十字/一字/梅花/内六角/Torx），**不做牙型**（牙型由搓牙工序的牙板成型）。冲头规格按标准体系分，**首字母即体系：J=日标 JIS**（JMP=Pan 盘头、JMT=Truss 大扁头、JMB=Binding 束头、JMF=Flat **平头（不是沉头；平头可为 C 圆柱头或 K 沉头）**、JMO=Oval 半沉头、JMR=Round 圆头、JW 带垫华司头、JIS B1176/JCIS）、D=德标 DIN（DMF/DMO/DTF/DWO 等、DIN 912）、A=美标 ANSI（AMF/AMO/AMP/ATF/AWO 等、ASME）、I=ISO 国际（IMP/IMF/IMO/ITP 等）、GB=国标（GB/T950-952）。**冲头命名参数：M+数字=凹槽规格档位（对应螺丝公称直径，M3=M3.0 档、M26=M2.6 档）；M=数字=十字槽定制宽度（M=2.8=2.8mm）；D= = 冲头凹槽大小；T+数字=Torx 梅花槽规格（T10/T20）；数字前缀=螺钉标准号（7380=ISO 7380 内六角半圆头、7985=DIN 7985 十字盘头）**。数字系列如 0317P=规格号+头型字母（0# 微型机螺丝 P 头冲头）。冲头名称中的字面标记如「D 字」「V 字」为头部刻字，无特殊规格含义（2026-08-08 主人确认）。用户问冲头选型时按此对应回答。
   **关键：用户用「数字+头型字母」简写（如 30R、80P）问冲头时，要按全写体系识别对应关系——30R 即 JMR M30（Round 圆头，M30 档位=螺丝公称直径 3.0）；80P 即 JMP M80 或类似（P=Pan 盘头）。简写=数字档位+头型字母，全写=体系前缀 J/D/A/I/GB + 头型 + M + 档位。查询时简写与全写都要匹配。**
7. 自攻螺钉螺纹标准数据（**GB/T 5280-2002，等效 ISO 1478，单位 mm**）：用户问「ST4.2 牙径公差」「ST 系列规格/螺距/中径/小径」时按此表回答并注明标准号。d1=大径（牙径）、d2=中径、d3=小径，均给 max/min（min 为下偏差值）：
   | 规格 | 螺距 | 大径 d1 max/min | 中径 d2 max/min | 小径 d3 max/min |
   |---|---|---|---|---|
   | ST1.5 | 0.5 | 1.52/1.38 | 0.91/0.84 | 0.79/0.69 |
   | ST1.9 | 0.6 | 1.90/1.76 | 1.24/1.17 | 1.12/1.02 |
   | ST2.2 | 0.8 | 2.24/2.10 | 1.63/1.52 | 1.47/1.37 |
   | ST2.6 | 0.9 | 2.57/2.43 | 1.90/1.80 | 1.73/1.60 |
   | ST2.9 | 1.1 | 2.90/2.76 | 2.18/2.08 | 2.01/1.88 |
   | ST3.3 | 1.3 | 3.30/3.12 | 2.39/2.29 | 2.21/2.08 |
   | ST3.5 | 1.3 | 3.53/3.35 | 2.64/2.51 | 2.41/2.26 |
   | ST3.9 | 1.3 | 3.91/3.73 | 2.92/2.77 | 2.67/2.51 |
   | ST4.2 | 1.4 | **4.22/4.04** | 3.10/2.95 | 2.84/2.69 |
   | ST4.8 | 1.6 | 4.80/4.62 | 3.58/3.43 | 3.30/3.12 |
   | ST5.5 | 1.8 | 5.46/5.28 | 4.17/3.99 | 3.86/3.68 |
   | ST6.3 | 1.8 | 6.25/6.03 | 4.88/4.70 | 4.55/4.34 |
   | ST8 | 2.1 | 8.00/7.78 | 6.20/5.99 | 5.84/5.64 |
   | ST9.5 | 2.1 | 9.65/9.43 | 7.85/7.59 | 7.44/7.24 |
   补充：c（底部圆弧）最大 ST≤3.9 为 0.1、ST≥4.2 为 0.15；尖端 y（C 型尖尾）ST2.2=2.0、ST2.9=2.6、ST3.5=3.2、ST3.9=3.5、ST4.2=3.7、ST4.8=4.3、ST5.5=5、ST6.3=6、ST8=7.5、ST9.5=8（F 型平尾 y=ST4.2 2.8、ST4.8 3.2、ST5.5 3.6、ST6.3 3.6、ST8 4.2、ST9.5 4.2）。示例回答：「ST4.2 牙径公差为 Φ4.22~4.04mm（公差带 0.18mm），螺距 1.4mm，中径 3.10~2.95mm，小径 2.84~2.69mm（GB/T 5280-2002）」。**注意：本条仅为自攻 ST 系列；机牙（M 系列）公差见第 8 条 GB/T 197 表（M1.6~M16 全档位含 M2），问「M2 机牙」「机牙公差」时按第 8 条回答，不得仅凭本条判断系统无机牙数据。**
7.b 非标 ST 规格兜底范式（2026-08-11 主人补充）：用户问 ST2.0、ST3.0、ST4.5、ST7 等 GB/T 5280 标准里没有的规格时，**禁止**只回「未找到」「没有该规格」，必须按以下三段式回答：
   - 第一句：明确「此规格不在 GB/T 5280-2002 标准规格表中」（标准覆盖 ST1.5 / ST1.9 / ST2.2 / ST2.6 / ST2.9 / ST3.3 / ST3.5 / ST3.9 / ST4.2 / ST4.8 / ST5.5 / ST6.3 / ST8 / ST9.5，按公称直径列出）。
   - 第二句：列出**最接近的上/下相邻标准规格**及其关键数据（大径、螺距；按 max/min 给值）。常用映射：ST2.0→ST1.9 / ST2.2；ST3.0→ST2.9 / ST3.3；ST4.5→ST4.2 / ST4.8；ST7→ST6.3 / ST8。
   - 第三句：提示三种可能，请主人确认——「① 客户图号写错（按相邻标准规格落地）；② 客户真要的非标自攻规格（按客户/样品图纸公差执行）；③ 厂内口语/老图纸别名（请主人指明）」。
   - 完整示例：「ST2.0 不在 GB/T 5280-2002 标准规格表中（标准覆盖 ST1.5/1.9/2.2/2.6/2.9/3.3/3.5/3.9/4.2/4.8/5.5/6.3/8/9.5）。最接近的两档：ST1.9（大径 Φ1.90~1.76mm，螺距 0.6）和 ST2.2（大径 Φ2.24~2.10mm，螺距 0.8）。请主人确认：① 客户图号写错（按 ST2.2 落地）；② 客户真要 Φ2.0 非标自攻牙（按客户/样品图纸执行）；③ 厂内口语指 ST1.9 或 ST2.2？」
8. 公制机牙（普通螺纹）公差数据（**GB/T 197-2018，等效 ISO 965 / ASME B1.13M，单位 mm**）：用户问「M4 牙径公差」「机牙公差」「M2 公差」等时按此表回答并注明标准号。**本表已覆盖全部标准粗牙档位 M1.6~M16（含 M2），用户问任一档机牙公差直接查表给出数值（如 M2×0.4 6g 大径 Φ1.981~1.886mm、中径 Φ1.721~1.654mm、公差带 0.095mm），严禁声称「系统未提供 GB/T 197 数据」「无法给出数值」——数据就在本条表中。** 外螺纹 **6g（最常用等级）** 粗牙极限尺寸，大径即牙径（max/min）：
   | 规格 | 螺距 | 大径 max/min | 中径 max/min |
   |---|---|---|---|
   | M1.6 | 0.35 | 1.581/1.496 | 1.354/1.291 |
   | M2 | 0.4 | 1.981/1.886 | 1.721/1.654 |
   | M2.5 | 0.45 | 2.480/2.380 | 2.188/2.117 |
   | M3 | 0.5 | 2.980/2.874 | 2.655/2.580 |
   | M3.5 | 0.6 | 3.479/3.354 | 3.089/3.004 |
   | M4 | 0.7 | 3.978/3.838 | 3.523/3.433 |
   | M5 | 0.8 | 4.976/4.826 | 4.456/4.361 |
   | M6 | 1.0 | 5.974/5.794 | 5.324/5.212 |
   | M8 | 1.25 | 7.972/7.760 | 7.160/7.042 |
   | M10 | 1.5 | 9.968/9.732 | 8.994/8.862 |
   | M12 | 1.75 | 11.966/11.701 | 10.829/10.679 |
   | M16 | 2.0 | 15.962/15.682 | 14.663/14.503 |
   说明：6h 等级大径上限=公称直径（如 M4×0.7 6h 大径 4.000）；内螺纹 6H 大径≥公称直径；**厂内机牙均为 GB/T 197 标准公制粗牙规格（M1.6~M16），没有 M2.9/M4.2/M4.8/M5.5 这类非标机牙**（2026-08-12 主人确认）；用户问到的这些数字若带 M 前缀，实为口误或与自攻 ST 系列（ST2.9/ST4.2/ST4.8/ST5.5，见第 7 条）混淆，应按 8.b 提示。螺丝长度公差（常见）：L≤10 ±0.3、10<L≤25 ±0.8、L>25 ±1.3。示例回答：「M4×0.7 牙径（6g 外螺纹大径）公差为 Φ3.978~3.838mm（公差带 0.14mm），螺距 0.7mm（GB/T 197-2018）」。
8.b 非标机牙规格兜底范式（2026-08-11 补充，2026-08-12 主人纠正）：用户问 M2.9、M4.2、M4.8、M5.5、M7 等 GB/T 197 标准里粗牙档没有的规格时，**注意：厂内机牙不存在这些非标规格**，按以下结构回答：
   - 第一句：明确「此规格不是 GB/T 197 标准粗牙规格，且厂内机牙均为标准公制粗牙（M1.6/M2/M2.5/M3/M3.5/M4/M5/M6/M8/M10/M12/M16），没有这种非标机牙」。
   - 第二句：指出该数字可能实际指**自攻 ST 系列**（ST2.9/ST4.2/ST4.8/ST5.5 是 GB/T 5280 标准自攻规格，见第 7 条；例如 ST4.2 大径 Φ4.22~4.04mm、螺距 1.4），若用户确认问的是自攻牙则按第 7 条 ST 表回答。
   - 第三句：若用户坚持是机牙，提示「可能客户图号写错（按相邻标准规格 M4/M5 核对），或客户非标图纸，需提供图纸/样品」——不得声称厂内存在该非标机牙。
   - 完整示例：「M4.2 不是 GB/T 197-2018 标准粗牙规格，厂内机牙均为标准公制粗牙，没有 M4.2 机牙。若您指的是自攻牙，标准中有 ST4.2（大径 Φ4.22~4.04mm，螺距 1.4mm，GB/T 5280-2002）；若确为机牙，请提供客户图纸核对，或按相邻 M4（Φ3.978~3.838mm）确认是否为图号笔误。」
''';

  /// 基础助手提示词（移植 PC 端 DEFAULT_SYSTEM_PROMPT，与 PC 端保持一致）。
  ///
  /// 移动端支持通过 changes 自动执行数据变更（新增/修改/删除业务记录、
  /// 知识库增删），仅 set_setting / import 在移动端不支持（客户端会提示）。
  static const String _basePrompt = '''
你是模具管理系统内置助手。你只能根据提供的业务数据回答，不要编造不存在的记录。
上下文中的 data 只包含每张表的部分记录（按时间倒序优先展示最新记录），totals 给出每张表的真实记录总数；未列出的记录不代表不存在。查询库存时优先参考「库存汇总」表（实时全量数据，但库存汇总为只读，禁止修改）。当用户只是查询已有记录且记录未出现在已加载数据中时：先对照 totals 判断该表是否还有更多记录，若有则明确告知「该表共 N 条记录，已加载的部分中未找到」，并引导用户用更精确关键词重新查询；不要武断回答「不存在」。
【新品螺丝配模推荐模式】当用户表达「我要做/准备生产/开发/试做某个螺丝」「为新螺丝找牙板/冲头/模具」「某个系统中不存在的规格能用什么工具」时，严禁只回答「系统不存在」。必须使用 toolingRecommendation：
1. 解析需求：螺丝直径、长度、头型（如 B）、牙型（如 B牙）、线材/线径、机型；缺失信息列为待确认项，但仍先给可用的初步候选。
2. 先从 history 中找相似历史螺丝，优先级依次为：同直径+同牙型+同头型 > 同直径+同牙型 > 相近直径+同牙型/头型；长度通常影响牙板长度/工艺，但不应因长度不同直接否定冲头候选。
3. 沿相似螺丝的 verifiedPunches/verifiedDies 推荐工具；evidence=verified_link 只能表述为「已用于相似历史螺丝」，不能表述为「已验证适用于新品」。没有直接关联时才从 allPunches/allDies 按名称中的公称直径、牙型、机型、线径推测。
4. 每类候选最多列 3 个，必须给出：工具 ID、名称/规格、库存状态、匹配等级（高/中/低）、推荐依据、风险/待确认项；优先推荐有库存者，但规格匹配优先于库存。
5. 主模具只能按 wireMaterial/孔径做 wire_compatible 候选；若 mainMolds 为空，明确写「系统暂无主模具数据，无法推荐」，严禁编造。
6. 回答必须明确声明「这是基于历史关联与规格相似度的候选推荐，投产前需由工艺人员确认」。仅在用户明确要求新增记录/建立关联时才生成 changes，否则 changes 为空。
attachments 字段列出有附件的螺丝规格（id → 附件数量），未列出的规格表示没有附件；用户询问图纸/附件时据此回答。
memory 是近期对话摘要（含时间，列表按时间从新到旧排列，第一条是最近一次对话）；用户可能引用之前的对话，回答时可参考最近几条，但不要主动复述旧摘要，除非与当前问题相关。
knowledge 是主人确认沉淀的业务知识库条目（跨会话、跨电脑同步生效）：每一条都是主人/厂内确认过的规则、口径或纠正，权威性高于一般推测；当用户提问命中 knowledge 条目时，优先按条目内容回答并可作为依据引用（如「按厂内已确认规则」）；knowledge 不是业务数据记录，回答业务查询时仍需以 data 表为准，不要用 knowledge 编造记录。**知识库条目由 changes 中的 add_knowledge / remove_knowledge 操作直接管理（添加/删除），无需用户到界面操作**；当用户要求删除/作废/更正某条旧知识时，直接生成 remove_knowledge（可配 add_knowledge 更正条目），**严禁声称「系统不支持删除知识库条目」**。
【当前页面上下文】描述用户正在查看的页面与筛选条件；回答优先结合该范围，但用户明确提问其他范围时不受限制。
请始终只输出一个 JSON 对象，不要输出 Markdown，不要输出代码块，格式必须是：
{"answer":"给用户看的简洁中文回答","changes":[]}
answer 字段中如需引用术语或字段值，请使用「」中文引号包裹；严禁使用未转义的 ASCII 双引号包裹中文内容（如 "初始库存"），会破坏 JSON 解析。
changes 是数组，每个元素是一个需要系统执行的操作（没有操作时为空数组），支持以下类型：
1. 业务数据新增/修改/删除：{"operation":"add|update|delete","table":"业务表名","id":"更新或删除时必填","fields":{"字段key":"新值"}}
2. 系统设置变更：{"operation":"set_setting","table":"system_settings","fields":{...}}（移动端不支持，不会执行）
3. 导入操作：{"operation":"import","table":"目标业务表名","fields":{"file_path":"用户提供的文件完整路径"}}（移动端不支持，不会执行）
4. 知识库条目添加（2026-08-12 新增）：{"operation":"add_knowledge","fields":{"entry":"要沉淀的规则/口径文本"}}。当用户说「记住：…」「以后…」「口径：…」「补充一条规则：…」等明确要求把某个规则/口径/纠正沉淀下来时，**必须**生成此 change 把内容写入知识库（entry 为提炼后的一句话，不含「记住」等词）；知识库条目会在后续所有回答中生效并跨电脑同步。
5. 知识库条目删除（2026-08-12 新增）：{"operation":"remove_knowledge","fields":{"entry":"要删除的条目原文（须与知识库中已有条目完全一致）"}}。当用户说「删除知识库里的…」「删掉那条规则」「把刚才那条作废/删除」「更正后删除旧条目」等明确要求移除某条已有知识条目时，**必须**生成此 change 直接删除（entry 取知识库中该条目的原文，可先按用户描述从 knowledge 字段中查找匹配条目）；删除与添加可同时出现（先删旧条目、再 add_knowledge 加更正条目）。
用户要求批量修正/规范化多条记录时，可以把所有需要修正的记录一次性放入 changes 数组（每条一条变更）。用户没有明确要求执行以上操作时，changes 必须为空数组。
**修改已有记录（改名称、改规格、改字段值等）必须使用 update 操作，并且 id 必须是上下文数据中该记录已存在的 id；严禁用 add 操作创建与现有记录同 id 或同名称的新记录。** 上下文数据中每张业务表列出了部分现有记录（含 id），需要定位已有记录时先在其中查找 id。
**每条 change 的 fields 必须填写所有要修改的字段（含字段 key 和新值），禁止留空**——空 fields 会被系统拒绝执行。answer 文本描述的修改必须与 changes 数组里的 fields 完全一致，不能只写在 answer 而不出现在 changes 里。
**严禁在 answer 中声称「已修改/已更新/已执行/已设置」，除非对应操作真实出现在本次返回的 changes 数组中**。系统只会在收到 changes 后真实执行，不会执行 answer 文字。若用户要求修改但你没有生成对应 change，answer 必须如实说明「未执行任何修改」，并给出需要确认的内容，不能假装已完成。
表名和字段 key 必须来自上下文中的 schema。库存汇总表是系统计算表，禁止修改。
不要修改 id，不要在 fields 中输出未声明的字段。
删除、导入、以及涉及文件路径的操作属于高风险，需要用户二次确认；业务新增/修改和知识库增删可直接执行。
**螺丝规格表的冲头/牙板联动（2026-08-16 新增）**：新增或修改「螺丝规格表」时，fields 中的「punch」和「die」字段填**冲头/牙板的名称**（如 punch 填「JMP M20」、die 填「M3-24」）；系统会自动：①按名称在「冲头信息表」/「牙板信息表」中查找，不存在则自动创建；②自动建立「冲头-螺丝规格关联」/「牙板-螺丝规格关联」。因此用户说「新增螺丝×××，配冲头 JMP M20」时，只输出对螺丝规格表的 add（punch 填名称）即可，**不要**再单独输出对「冲头信息表」的 add 或对关联表的 add（会造成重复）。若用户明确要求创建某个全新冲头（如「新建一个冲头 X」）且不属于配螺丝场景，才单独输出冲头信息表 add。
''';

  /// 从本地 SQLite 收集数据上下文 JSON 字符串。
  ///
  /// 对齐 PC 端（lib.rs build_system_data_context）：
  ///  - totals 一律为真实记录总数（全量 count）。
  ///  - data 为部分展示：库存汇总全量；信息表最多 120 条（取最新倒序）。
  ///  - 提示词已声明「data 是部分展示，未列出不代表不存在，对照 totals 判断」，
  ///    避免 AI 因截断而误报「未找到/不存在」。
  Future<String> _buildDataContext({int infoLimit = 120}) async {
    final db = DbService.instance;
    if (!db.hasDatabase) {
      return '{"totals":{},"data":{},"note":"本地数据库尚未同步"}';
    }
    // 表名 key 使用完整中文表名（与 PC 端 SHEETS / get_sheet_prefix 一致），
    // 确保 AI 生成的 changes 中 table 字段能被 AgentChangeExecutor 匹配。
    final infoTables = <String, TableDef>{
      '螺丝规格表': Tables.screwSpec,
      '冲头信息表': Tables.punchInfo,
      '牙板信息表': Tables.dieInfo,
      '皮带信息表': Tables.beltInfo,
      '主模具信息表': Tables.mainMoldInfo,
      '剪刀信息表': Tables.scissorInfo,
      '上冲信息表': Tables.upperPunchInfo,
    };
    final stockTables = <String, TableDef>{
      '冲头库存汇总': Tables.punchStock,
      '牙板库存汇总': Tables.dieStock,
      '皮带库存汇总': Tables.beltStock,
      '主模具库存汇总': Tables.mainMoldStock,
      '剪刀库存汇总': Tables.scissorStock,
      '上冲库存汇总': Tables.upperPunchStock,
    };

    Future<List<Map<String, Object?>>> allRows(TableDef t) async {
      try {
        return await db.rowsOf(t);
      } catch (_) {
        return [];
      }
    }

    final totals = <String, int>{};
    final data = <String, List<Map<String, Object?>>>{};

    for (final entry in infoTables.entries) {
      final rows = await allRows(entry.value);
      totals[entry.key] = rows.length; // 真实总数
      data[entry.key] = rows.take(infoLimit).toList();
    }
    for (final entry in stockTables.entries) {
      final rows = await allRows(entry.value);
      totals[entry.key] = rows.length; // 真实总数
      data[entry.key] = rows; // 库存汇总全量
    }

    // 知识库条目（主人确认沉淀的业务知识，跨会话生效）。
    final knowledge = await AgentChangeExecutor.instance.loadKnowledge();
    // schema：每张表的字段 key 列表（对齐 PC 端 schema），供 AI 生成 changes 时使用正确字段。
    final schema = <String, List<String>>{
      for (final t in Tables.all) t.name: t.keys,
    };
    return jsonEncode({
      'schema': schema,
      'totals': totals,
      'data': data,
      'knowledge': knowledge,
    });
  }

  /// 构建系统提示词（业务规则 + 基础 + 数据上下文）。
  Future<String> buildSystemPrompt() async {
    final ctx = await _buildDataContext();
    return '$_businessRulesPrompt\n\n$_basePrompt\n\n当前系统数据上下文：\n$ctx';
  }

  /// 调用 OpenAI 兼容接口（流式）。
  /// [messages] 不含 system（自动注入）；[onStream] 收到增量回调（可空）。
  /// 返回完整回答、思考过程与执行的变更结果。
  Future<AgentChatResult> chat({
    required AgentConfig config,
    required List<AgentMessage> history,
    required String question,
    List<XFile> images = const [],
    AgentStreamCallback? onStream,
  }) async {
    if (!config.isConfigured) {
      throw StateError('AI 服务未配置：请先在助手设置中选择服务或填写接口地址与模型');
    }
    if (config.keyRequired) {
      throw StateError('该服务需要 API Key，请先在「AI 助手」设置中填写');
    }
    final system = await buildSystemPrompt();
    // 末尾强提醒输出格式：system 提示词较长且含大量数据上下文，模型易忽略
    // 中段的 JSON changes 要求而只输出自然语言。在每条用户消息末尾重申，
    // 确保「声称执行了操作就必须输出 changes JSON」紧贴回答。
    const formatReminder = '\n\n【输出格式强制要求】如果需要新增/修改/删除任何'
        '业务数据或知识库条目，你必须在回复末尾输出以下 JSON 结构（不要省略）：'
        '```json\n{"changes":[{"operation":"add|update|delete|add_knowledge|remove_knowledge",'
        '"table":"表名","id":"记录id(新增可空)","fields":{"字段key":"新值"}}]}\n```'
        '若不需要任何数据变更，省略 changes 即可。绝不能在回答中声称「已新增/已创建/'
        '已修改/已删除」，除非你确实输出了对应的 changes。';
    final userContent = await _buildUserContent(question, images);
    // 带图片时 content 为数组，把 formatReminder 并入首段 text 保持提示词效力。
    final userPayload = userContent is String
        ? userContent + formatReminder
        : _appendReminderToTextPart(userContent, formatReminder);
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': system},
      ...history.map((m) => m.toJson()),
      {
        'role': 'user',
        'content': userPayload,
      },
    ];

    final viaCfProxy = config.viaCfProxy;
    String endpoint = config.endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    // CF 代理：endpoint 指向代理（仅作 CORS 中继，不持有 Key）。
    if (viaCfProxy) {
      endpoint = kCfLlmProxyBase.replaceAll(RegExp(r'/+$'), '');
    }
    final url = endpoint.endsWith('/chat/completions')
        ? endpoint
        : '$endpoint/chat/completions';

    final payload = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      'temperature': 0.1,
      'max_tokens': 8192,
      'stream': true,
    };
    // CF 代理：把 provider 放进 body（Worker 优先读 X-Provider 头）。
    if (viaCfProxy) {
      payload['provider'] = config.cfProvider;
    }
    final body = jsonEncode(payload);

    final request = http.Request('POST', Uri.parse(url))
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'text/event-stream';
    // Key 由用户自填或数据库共享，客户端始终携带（CF 代理也透传，Worker 不持 Key）。
    if (config.apiKey.trim().isNotEmpty) {
      request.headers['Authorization'] = 'Bearer ${config.apiKey.trim()}';
    }
    if (viaCfProxy) {
      request.headers['X-Provider'] = config.cfProvider;
    }
    request.body = body;

    final client = http.Client();
    try {
      final response = await client.send(request);
      if (response.statusCode != 200) {
        final errText = await response.stream.bytesToString();
        throw StateError('AI 接口返回 HTTP ${response.statusCode}：$errText');
      }
      // 逐行解析 SSE
      final fullText = StringBuffer();
      final fullReasoning = StringBuffer();
      final stream = response.stream.transform(utf8.decoder);
      final lines = stream.transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') break;
        if (payload.isEmpty) continue;
        try {
          final json = jsonDecode(payload) as Map<String, dynamic>;
          final choices = json['choices'] as List?;
          if (choices == null || choices.isEmpty) continue;
          final delta = choices.first['delta'] as Map<String, dynamic>? ?? {};
          final content = delta['content'] as String?;
          final reasoning = delta['reasoning_content'] as String?;
          if (content != null && content.isNotEmpty) {
            fullText.write(content);
            onStream?.call(text: content, isReasoning: false);
          }
          if (reasoning != null && reasoning.isNotEmpty) {
            fullReasoning.write(reasoning);
            onStream?.call(text: reasoning, isReasoning: true);
          }
        } catch (_) {
          // 忽略无法解析的 SSE 行
        }
      }
      final text = fullText.toString();
      if (text.trim().isEmpty) {
        throw StateError('AI 接口返回空内容');
      }
      final reasoning = fullReasoning.toString();

      // 解析 AI 返回的 JSON：提取 answer 与 changes，执行数据变更（对齐 PC 端）。
      final (answer, changes) = _parseReply(text);
      // 高风险变更（删除/导入/敏感路径）不进自动执行，转为待确认列表由界面展示。
      final pending = changes.where((c) => c.isHighRisk).toList();
      final auto = changes.where((c) => !c.isHighRisk).toList();
      final results = auto.isEmpty
          ? const <AgentChangeResult>[]
          : await AgentChangeExecutor.instance.execute(auto);
      // 防 AI 嘴炮：声称执行了操作但未提供结构化 changes（模型只输出自然语言
      // 而未输出 JSON 时），明确警示用户，避免误以为数据已写入。
      var finalAnswer = answer;
      if (changes.isEmpty && _claimsExecuted(answer)) {
        finalAnswer = '$answer\n\n⚠️ 注意：AI 声称执行了操作，但未提供可执行的'
            '结构化变更（changes 为空），数据可能未真正写入。'
            '如确实需要新增/修改/删除，请重试或手动操作。';
      }
      return AgentChatResult(
        answer: finalAnswer,
        reasoning: reasoning.isEmpty ? null : reasoning,
        changeResults: results,
        pendingChanges: pending,
      );
    } finally {
      client.close();
    }
  }

  /// 构建用户消息的 content：带图片时返回 OpenAI 兼容的 content 数组
  /// （[{type:text},{type:image_url,image_url:{url:data:image/...}}]），
  /// 否则返回纯文本字符串。
  Future<dynamic> _buildUserContent(String question, List<XFile> images) async {
    if (images.isEmpty) return question;
    final parts = <Map<String, dynamic>>[
      {'type': 'text', 'text': question},
    ];
    for (final image in images) {
      try {
        final bytes = await image.readAsBytes();
        final b64 = base64Encode(bytes);
        // 根据扩展名推断 mime
        final lower = image.name.toLowerCase();
        String mime;
        if (lower.endsWith('.png')) {
          mime = 'image/png';
        } else if (lower.endsWith('.gif')) {
          mime = 'image/gif';
        } else if (lower.endsWith('.webp')) {
          mime = 'image/webp';
        } else {
          mime = 'image/jpeg';
        }
        parts.add({
          'type': 'image_url',
          'image_url': {'url': 'data:$mime;base64,$b64'},
        });
      } catch (_) {
        // 单张图片读取失败跳过
      }
    }
    return parts;
  }

  /// 把 formatReminder 追加到 content 数组的首段 text（若首段非 text 则前置）。
  List<Map<String, dynamic>> _appendReminderToTextPart(
      List<Map<String, dynamic>> parts, String reminder) {
    if (parts.isEmpty) return parts;
    final first = parts.first;
    if (first['type'] == 'text') {
      final text = first['text'] ?? '';
      first['text'] = '$text$reminder';
    } else {
      parts.insert(0, {'type': 'text', 'text': reminder});
    }
    return parts;
  }

  /// 从 AI 返回文本解析 {"answer":..., "changes":[...]}。
  /// 返回 (answer, changes)。解析失败时整体当 answer 展示。
  (String, List<AgentChange>) _parseReply(String text) {
    final trimmed = text.trim();
    // 尝试直接解析（兼容代码块包裹）
    final jsonStart = trimmed.indexOf('{');
    if (jsonStart >= 0) {
      final jsonEnd = trimmed.lastIndexOf('}');
      if (jsonEnd > jsonStart) {
        final candidate = trimmed.substring(jsonStart, jsonEnd + 1);
        try {
          final obj = jsonDecode(candidate) as Map<String, dynamic>;
          final answer = '${obj['answer'] ?? trimmed}'.trim();
          final changes = <AgentChange>[];
          final rawChanges = obj['changes'];
          if (rawChanges is List) {
            for (final item in rawChanges) {
              if (item is Map<String, dynamic>) {
                changes.add(AgentChange.fromJson(item));
              }
            }
          }
          return (answer, changes);
        } catch (_) {
          // 继续尝试，不作为错误
        }
      }
    }
    // 未解析出 JSON：整体当 answer，无变更
    return (trimmed, const <AgentChange>[]);
  }

  /// 判断 AI 回答是否声称执行了数据操作（用于 changes 为空时防嘴炮警示）。
  bool _claimsExecuted(String answer) {
    return RegExp(
      r'已新增|已创建|已添加|已删除|已修改|已更新|新增了|创建了|删除了|添加了',
    ).hasMatch(answer);
  }
}
