import 'package:material_ui/material_ui.dart';

/// 支持视频源状态卡片的状态色
const Color sourceGreen = Color(0xFF4ADE80);
const Color sourceAmber = Color(0xFFFBBF24);
const Color sourceBlue = Color(0xFF60A5FA);
const Color sourceRed = Color(0xFFF87171);
const Color sourceGrey = Color(0xFF9CA3AF);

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

/// 单个视频源行：图标 + 名称 + 说明 + 状态胶囊
class SourceStatusRow extends StatelessWidget {
  const SourceStatusRow({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.status,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String description;
  final String status;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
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
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            margin: const EdgeInsets.only(top: 1),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
