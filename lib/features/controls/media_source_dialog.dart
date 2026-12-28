import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/media_item.dart';
import '../../core/utils/video_url_detector.dart';
import '../../providers/clipboard_banner_provider.dart';
import '../../providers/settings_provider.dart';
import '../iptv/iptv_sheet.dart';

/// 弹窗：为指定窗口选择本地视频、系统相册视频、收藏源或网络 URL
Future<MediaItem?> showMediaSourceDialog({
  required BuildContext context,
  required WidgetRef ref,
  required int slotId,
  bool focusUrl = false,
  bool appendMode = false,
}) {
  return showDialog<MediaItem>(
    context: context,
    builder: (context) => _MediaSourceDialog(
      slotId: slotId,
      focusUrl: focusUrl,
      appendMode: appendMode,
    ),
  );
}

class _MediaSourceDialog extends ConsumerStatefulWidget {
  const _MediaSourceDialog({
    required this.slotId,
    required this.focusUrl,
    required this.appendMode,
  });

  final int slotId;
  final bool focusUrl;
  final bool appendMode;

  @override
  ConsumerState<_MediaSourceDialog> createState() => _MediaSourceDialogState();
}

class _MediaSourceDialogState extends ConsumerState<_MediaSourceDialog> {
  final _urlController = TextEditingController();
  final _titleController = TextEditingController();
  bool _saveToFavorites = false;
  String? _errorText;
  bool _isPicking = false;
  String? _clipboardSuggestion;

  @override
  void initState() {
    super.initState();
    final pending = ref.read(clipboardBannerProvider).detectedUrl;
    if (pending != null && pending.isNotEmpty) {
      _clipboardSuggestion = pending;
      // 打开手动导入弹窗时自动收起顶部横幅，避免 iOS 焦点与粘贴弹窗冲突
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(clipboardBannerProvider.notifier).dismiss();
      });
    }
  }

  static const _sampleStreams = <({String label, String url})>[
    (
      label: 'Big Buck Bunny (MP4)',
      url:
          'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4',
    ),
    (
      label: 'Elephants Dream (MP4)',
      url:
          'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4',
    ),
    (
      label: 'For Bigger Blazes (MP4)',
      url:
          'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4',
    ),
  ];

  @override
  void dispose() {
    _urlController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickLocalFile() async {
    setState(() {
      _isPicking = true;
      _errorText = null;
    });
    try {
      final item = await ref.read(mediaPickerProvider).pickLocalVideo();
      if (!mounted) return;
      if (item != null) {
        if (_saveToFavorites) {
          await ref.read(settingsProvider.notifier).addFavoriteSource(item);
        }
        if (mounted) Navigator.of(context).pop(item);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = '打开本地文件失败：$e');
    } finally {
      if (mounted) {
        setState(() => _isPicking = false);
      }
    }
  }

  Future<void> _submitUrl() async {
    // 优先提取分享口令中的视频链接（兼容抖音/B站/TikTok/X 整段分享文案），再回退清洗纯 URL
    final extracted = extractVideoUrlFromText(_urlController.text);
    final raw = extracted ??
        _urlController.text
            .trim()
            .replaceAll(RegExp(r'^[\s"“”' "'" r']+|[\s"“”' "'" r']+$'), '')
            .replaceAll(RegExp(r'[\r\n]+'), '');
    final uri = Uri.tryParse(raw);
    if (raw.isEmpty || uri == null || !uri.hasScheme) {
      setState(() => _errorText = '请输入有效的视频链接（例如 http:// 或 https://...）');
      return;
    }
    ref.read(clipboardBannerProvider.notifier).markHandled(raw);
    final item = ref.read(mediaPickerProvider).fromNetworkUrl(
          raw,
          title: _titleController.text,
        );
    if (_saveToFavorites) {
      await ref.read(settingsProvider.notifier).addFavoriteSource(item);
    }
    if (mounted) {
      Navigator.of(context).pop(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(
      settingsProvider.select((s) => s.favoriteSources),
    );

    final screenWidth = MediaQuery.sizeOf(context).width;
    final dialogWidth = (screenWidth - 48).clamp(280.0, 500.0);

    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(
        widget.appendMode
            ? '向窗口 ${widget.slotId + 1} 队列添加视频'
            : '为窗口 ${widget.slotId + 1} 加载视频源',
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: _isPicking ? null : _pickLocalFile,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('选择本地视频文件'),
                  ),
                  if (!widget.appendMode)
                    OutlinedButton.icon(
                      onPressed: () {
                        final parentContext = Navigator.of(context).context;
                        Navigator.of(context).pop();
                        showIptvSheet(
                          context: parentContext,
                          targetSlotId: widget.slotId,
                        );
                      },
                      icon: const Icon(Icons.live_tv_rounded, size: 18),
                      label: const Text('IPTV / M3U 频道'),
                    ),
                ],
              ),
              if (favorites.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1),
                ),
                const Text(
                  '常用收藏视频源（点击直接加载）：',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final fav in favorites)
                      ActionChip(
                        avatar: const Icon(
                          Icons.star_rounded,
                          size: 15,
                          color: Colors.amberAccent,
                        ),
                        label: Text(
                          fav.title,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () => Navigator.of(context).pop(fav),
                      ),
                  ],
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Divider(height: 1),
              ),
              const Text(
                '网络视频 URL（支持 MP4 / MKV / HLS / Jellyfin / B站与直播 / YouTube / X）',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
              if (_clipboardSuggestion != null) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(
                      Icons.content_paste_go_rounded,
                      size: 15,
                      color: Color(0xFF60A5FA),
                    ),
                    label: Text(
                      '填入剪贴板：${summarizeVideoUrl(_clipboardSuggestion!)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () {
                      _urlController.text = _clipboardSuggestion!;
                      setState(() => _errorText = null);
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _urlController,
                autofocus: widget.focusUrl,
                decoration: InputDecoration(
                  hintText: 'https://example.com/video.mp4',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _errorText,
                ),
                onSubmitted: (_) => _submitUrl(),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  hintText: '可选标题（留空则自动提取文件名）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _submitUrl(),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _saveToFavorites,
                onChanged: (v) => setState(() => _saveToFavorites = v ?? false),
                title: const Text(
                  '同时保存到常用视频源收藏夹',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '快速填入公开测试流：',
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final sample in _sampleStreams)
                    ActionChip(
                      label: Text(
                        sample.label,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () {
                        _urlController.text = sample.url;
                        _titleController.text = sample.label;
                        setState(() => _errorText = null);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitUrl,
          child: const Text('加载 URL'),
        ),
      ],
    );
  }
}
