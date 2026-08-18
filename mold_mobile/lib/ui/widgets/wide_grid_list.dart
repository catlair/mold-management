/// 宽屏适配列表容器：手机（≤840px）保持 ListView.builder 懒加载，
/// 宽屏（PC/平板浏览器）切换为多列 Wrap 网格，充分利用横向空间。
/// 用 Wrap（而非 GridView）避免卡片高度不一导致的固定 aspect 溢出。
library;

import 'package:flutter/material.dart';

import '../theme.dart';

class WideGridList extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Future<void> Function()? onRefresh;
  final EdgeInsets padding;
  final double maxItemWidth;

  const WideGridList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.onRefresh,
    this.padding = const EdgeInsets.only(top: 4, bottom: 20),
    this.maxItemWidth = 360,
  });

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 840;
    if (!wide) {
      return RefreshIndicator(
        color: kPrimary,
        onRefresh: onRefresh ?? () async {},
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        ),
      );
    }
    return RefreshIndicator(
      color: kPrimary,
      onRefresh: onRefresh ?? () async {},
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final cols = (width / maxItemWidth).ceil().clamp(1, 6);
          final itemWidth =
              (width - (cols - 1) * 12 - 8) / cols; // 左右留 4
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: padding,
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < itemCount; i++)
                  SizedBox(width: itemWidth, child: itemBuilder(context, i)),
              ],
            ),
          );
        },
      ),
    );
  }
}
