import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/video_quality.dart';
import '../../providers/settings_provider.dart';

/// 全局视频清晰度上限设置：最高可用（默认）或手动封顶，控制画质与流量
class VideoQualityTile extends ConsumerWidget {
  const VideoQualityTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quality = ref.watch(settingsProvider.select((s) => s.videoQuality));
    return ListTile(
      title: const Text('视频清晰度上限'),
      subtitle: Text(
        '当前：${quality.label} · ${_describe(quality)}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Colors.white60),
      ),
      trailing: OutlinedButton(
        key: const Key('video-quality-config-button'),
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: const TextStyle(fontSize: 12),
        ),
        onPressed: () => _pickQuality(context, ref, quality),
        child: const Text('修改'),
      ),
    );
  }

  static String _describe(VideoQualityPreference quality) {
    if (quality == VideoQualityPreference.max) {
      return '请求站点最高画质（Cobalt 支持到 4K/8K；B站单文件最高 1080P），流量也最大';
    }
    return '限制为不超过 ${quality.label}；站点无此档位时自动选较低一档';
  }

  Future<void> _pickQuality(
    BuildContext context,
    WidgetRef ref,
    VideoQualityPreference current,
  ) async {
    final selected = await showDialog<VideoQualityPreference>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('视频清晰度上限'),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in VideoQualityPreference.values)
                  ListTile(
                    dense: true,
                    key: Key('video-quality-option-${item.id}'),
                    title: Text(item.label),
                    subtitle: item == VideoQualityPreference.max
                        ? const Text(
                            '由站点与账号权限决定，优先最高画质',
                            style: TextStyle(fontSize: 11),
                          )
                        : null,
                    trailing: item == current
                        ? const Icon(Icons.check, color: Color(0xFF60A5FA))
                        : null,
                    onTap: () => Navigator.of(dialogContext).pop(item),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (selected != null && selected != current) {
      await ref.read(settingsProvider.notifier).setVideoQuality(selected);
    }
  }
}
