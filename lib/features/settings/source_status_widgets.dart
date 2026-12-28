import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/source_probe_result.dart';

/// 支持视频源状态卡片的状态色
const Color sourceGreen = Color(0xFF4ADE80);
const Color sourceAmber = Color(0xFFFBBF24);
const Color sourceBlue = Color(0xFF60A5FA);
const Color sourceRed = Color(0xFFF87171);
const Color sourceGrey = Color(0xFF9CA3AF);

/// 将探测状态映射到视觉颜色
Color colorForProbeStatus(SourceProbeStatus status) => switch (status) {
      SourceProbeStatus.ok => sourceGreen,
      SourceProbeStatus.checking => sourceBlue,
      SourceProbeStatus.needsAttention => sourceAmber,
      SourceProbeStatus.failed => sourceRed,
      SourceProbeStatus.idle || SourceProbeStatus.skipped => sourceGrey,
    };

/// 分组标题
class SourceGroupHeader extends StatelessWidget {
  const SourceGroupHeader(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF0F131B),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white54,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// 单个视频源行：图标 + 名称 + 说明 + 可选检测链接 + 状态胶囊 + 可选单项重测按钮
class SourceStatusRow extends StatelessWidget {
  const SourceStatusRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.status,
    required this.color,
    this.targetUrl,
    this.isChecking = false,
    this.onRetest,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final String status;
  final Color color;
  final String? targetUrl;
  final bool isChecking;
  final VoidCallback? onRetest;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
                if (targetUrl != null && targetUrl!.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  _ProbeTargetLink(
                    url: targetUrl!.trim(),
                    isChecking: isChecking,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          _StatusBadge(
            label: status,
            color: color,
            isChecking: isChecking,
          ),
          if (onRetest != null) ...[
            const SizedBox(width: 2),
            SizedBox(
              width: 26,
              height: 24,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 15,
                tooltip: '单独重测 $title',
                onPressed: isChecking ? null : onRetest,
                icon: Icon(
                  Icons.refresh_rounded,
                  color: isChecking ? Colors.white24 : Colors.white54,
                ),
              ),
            ),
          ] else
            const SizedBox(width: 4),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _ProbeTargetLink extends StatelessWidget {
  const _ProbeTargetLink({required this.url, required this.isChecking});

  final String url;
  final bool isChecking;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '点击复制：$url',
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () {
          Clipboard.setData(ClipboardData(text: url));
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('已复制检测链接'),
                duration: Duration(milliseconds: 1500),
              ),
            );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(
            children: [
              Icon(
                Icons.link_rounded,
                size: 12,
                color: sourceBlue.withValues(alpha: 0.78),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  isChecking ? '正在检测：$url' : url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: sourceBlue.withValues(alpha: 0.82),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.color,
    required this.isChecking,
  });

  final String label;
  final Color color;
  final bool isChecking;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 1),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isChecking) ...[
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 展示单条视频源的探测详情与排查建议弹窗
Future<void> showSourceProbeDetailDialog(
  BuildContext context,
  SourceProbeResult result, {
  required VoidCallback onRetest,
}) {
  final color = colorForProbeStatus(result.status);
  final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 460.0);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Row(
        children: [
          Expanded(
            child: Text(
              result.id.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          _StatusBadge(
            label: result.displayBadge,
            color: color,
            isChecking: false,
          ),
        ],
      ),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                result.summary,
                style: const TextStyle(fontSize: 13, color: Colors.white),
              ),
              if (result.hint != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: color.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    '排查建议：${result.hint}',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
              ],
              if (result.detail != null) ...[
                const SizedBox(height: 10),
                const Text(
                  '探测日志',
                  style: TextStyle(fontSize: 11, color: Colors.white54),
                ),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1117),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SelectableText(
                    result.detail!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.white60,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            onRetest();
          },
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('重新检测'),
        ),
      ],
    ),
  );
}
