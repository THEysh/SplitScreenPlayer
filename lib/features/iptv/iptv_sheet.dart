import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/iptv_channel.dart';
import '../../providers/iptv_provider.dart';
import '../../providers/layout_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/slot_providers.dart';

/// 展示 IPTV / M3U 频道管理面板（支持单点入窗 & 多选一键填满所有可见分屏窗口）
Future<void> showIptvSheet({
  required BuildContext context,
  int? targetSlotId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF121722),
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    isScrollControlled: true,
    builder: (_) => _IptvSheet(targetSlotId: targetSlotId),
  );
}

class _IptvSheet extends ConsumerStatefulWidget {
  const _IptvSheet({this.targetSlotId});

  final int? targetSlotId;

  @override
  ConsumerState<_IptvSheet> createState() => _IptvSheetState();
}

class _IptvSheetState extends ConsumerState<_IptvSheet> {
  final _searchController = TextEditingController();
  String _selectedGroup = '全部';
  final Map<String, IptvChannel> _selectedByUrl = {};

  List<IptvChannel>? _cachedSourceChannels;
  Set<String> _cachedGroups = const {'全部'};
  String? _cachedFilterGroup;
  String? _cachedFilterQuery;
  List<IptvChannel> _cachedFiltered = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(iptvProvider.notifier).ensureLoaded();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importLocalM3u() async {
    final picked = await ref.read(mediaPickerProvider).pickM3uFile();
    if (picked == null || !mounted) return;
    setState(() {
      _selectedGroup = '全部';
      _selectedByUrl.clear();
    });
    await ref.read(iptvProvider.notifier).addSource(
          uri: picked.path,
          isLocalFile: true,
          name: picked.name,
        );
  }

  Future<void> _showAddOnlineDialog() async {
    final result = await showDialog<({String url, String name})>(
      context: context,
      builder: (_) => const _AddOnlineM3uDialog(),
    );
    if (result == null || !mounted) return;
    setState(() {
      _selectedGroup = '全部';
      _selectedByUrl.clear();
    });
    await ref.read(iptvProvider.notifier).addSource(
          uri: result.url,
          isLocalFile: false,
          name: result.name,
        );
  }

  Future<void> _playSingle(IptvChannel channel) async {
    final slotId = widget.targetSlotId ?? ref.read(layoutProvider).activeSlotId;
    final item = ref.read(mediaPickerProvider).fromNetworkUrl(
          channel.url,
          title: channel.name,
          httpHeaders: channel.httpHeaders,
          isLive: true,
        );
    if (mounted) Navigator.of(context).pop();
    await ref.read(slotsProvider.notifier).openMedia(slotId, item);
  }

  Future<void> _fillVisibleSlots() async {
    if (_selectedByUrl.isEmpty) return;
    final selectedList = _selectedByUrl.values.toList(growable: false);
    final layout = ref.read(layoutProvider);
    final slots = ref.read(slotsProvider);
    final visible = layout.visibleSlotIds;

    // 优先填入空窗，剩余依次覆盖可见窗口；仅激活首个填入窗口，避免焦点漂移
    final targetOrder = <int>[
      ...visible.where((id) => !slots[id].hasMedia),
      ...visible.where((id) => slots[id].hasMedia),
    ];

    final picker = ref.read(mediaPickerProvider);
    final slotsNotifier = ref.read(slotsProvider.notifier);
    final count = selectedList.length < targetOrder.length
        ? selectedList.length
        : targetOrder.length;

    if (mounted) Navigator.of(context).pop();

    // 并发填窗：多路直播同时建连起播，避免串行等待累加耗时
    await Future.wait([
      for (var i = 0; i < count; i++)
        slotsNotifier.openMedia(
          targetOrder[i],
          picker.fromNetworkUrl(
            selectedList[i].url,
            title: selectedList[i].name,
            httpHeaders: selectedList[i].httpHeaders,
            isLive: true,
          ),
          activateSlot: i == 0,
        ),
    ]);
  }

  void _toggleChannelSelection(IptvChannel channel) {
    setState(() {
      if (_selectedByUrl.containsKey(channel.url)) {
        _selectedByUrl.remove(channel.url);
      } else {
        _selectedByUrl[channel.url] = channel;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final iptv = ref.watch(iptvProvider);
    final notifier = ref.read(iptvProvider.notifier);
    final visibleCount = ref.watch(
      layoutProvider.select((l) => l.visibleSlotIds.length),
    );

    if (!identical(_cachedSourceChannels, iptv.channels)) {
      _cachedSourceChannels = iptv.channels;
      _cachedGroups = <String>{'全部', for (final c in iptv.channels) c.group};
      _cachedFilterGroup = null;
      _cachedFilterQuery = null;
    }
    final groups = _cachedGroups;
    final activeGroup = groups.contains(_selectedGroup) ? _selectedGroup : '全部';
    final query = _searchController.text.trim().toLowerCase();

    if (_cachedFilterGroup != activeGroup || _cachedFilterQuery != query) {
      _cachedFilterGroup = activeGroup;
      _cachedFilterQuery = query;
      _cachedFiltered = iptv.channels.where((c) {
        if (activeGroup != '全部' && c.group != activeGroup) return false;
        if (query.isNotEmpty &&
            !c.name.toLowerCase().contains(query) &&
            !c.group.toLowerCase().contains(query)) {
          return false;
        }
        return true;
      }).toList(growable: false);
    }
    final filtered = _cachedFiltered;

    final sheetHeight =
        (MediaQuery.sizeOf(context).height * 0.78).clamp(360.0, 640.0);

    return SafeArea(
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            _buildHeader(context, iptv),
            if (iptv.sources.isNotEmpty) _buildSourceBar(iptv, notifier),
            if (iptv.channels.isNotEmpty)
              _buildSearchAndGroups(groups, activeGroup, visibleCount),
            if (iptv.errorMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  iptv.errorMessage!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
            const Divider(height: 1),
            Expanded(child: _buildBody(iptv, filtered)),
            if (_selectedByUrl.isNotEmpty) _buildSelectionBar(visibleCount),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, IptvState iptv) {
    final isCompact = MediaQuery.sizeOf(context).width < 460;
    final importButtons = <Widget>[
      TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: const TextStyle(fontSize: 12),
        ),
        onPressed: iptv.isLoading ? null : _importLocalM3u,
        icon: const Icon(Icons.file_open_outlined, size: 15),
        label: const Text('本地 M3U'),
      ),
      FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: const TextStyle(fontSize: 12),
        ),
        onPressed: iptv.isLoading ? null : _showAddOnlineDialog,
        icon: const Icon(Icons.add_link_rounded, size: 15),
        label: const Text('在线订阅'),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.live_tv_rounded,
                size: 20,
                color: Color(0xFF3B82F6),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'IPTV / M3U 频道 (${iptv.channels.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!isCompact) ...importButtons,
              IconButton(
                tooltip: '关闭',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          if (isCompact)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: Row(
                children: [
                  importButtons[0],
                  const SizedBox(width: 8),
                  importButtons[1],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSourceBar(IptvState iptv, IptvNotifier notifier) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          for (final source in iptv.sources)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InputChip(
                selected: source.id == iptv.selectedSourceId,
                label: Text(
                  '${source.name} (${source.channelCount})',
                  style: const TextStyle(fontSize: 11),
                ),
                onPressed: () {
                  setState(() {
                    _selectedGroup = '全部';
                    _selectedByUrl.clear();
                  });
                  notifier.selectSource(source.id);
                },
                onDeleted: () => notifier.deleteSource(source.id),
              ),
            ),
          if (iptv.selectedSource != null)
            IconButton(
              tooltip: '刷新当前频道源',
              visualDensity: VisualDensity.compact,
              onPressed: iptv.isLoading ? null : notifier.refreshSelectedSource,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchAndGroups(
    Set<String> groups,
    String activeGroup,
    int visibleCount,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '搜索频道名或分组（支持勾选多路一键填满当前 $visibleCount 窗）',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear_rounded, size: 16),
                    )
                  : null,
              isDense: true,
              border: const OutlineInputBorder(),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
            ),
          ),
        ),
        if (groups.length > 2)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                for (final g in groups)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(g, style: const TextStyle(fontSize: 11)),
                      selected: activeGroup == g,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _selectedGroup = g),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBody(IptvState iptv, List<IptvChannel> filtered) {
    if (iptv.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (iptv.sources.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.live_tv_outlined, size: 42, color: Colors.white30),
              const SizedBox(height: 10),
              const Text(
                '导入本地 .m3u / .m3u8 / .txt 频道表，或添加在线 IPTV 订阅链接\n支持勾选多路直播一键填满当前分屏 / 自由网格',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _importLocalM3u,
                    icon: const Icon(Icons.file_open_outlined, size: 17),
                    label: const Text('导入本地 M3U / TXT'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _showAddOnlineDialog,
                    icon: const Icon(Icons.add_link_rounded, size: 17),
                    label: const Text('添加在线订阅链接'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (filtered.isEmpty) {
      return const Center(
        child: Text('没有匹配的频道', style: TextStyle(color: Colors.white54)),
      );
    }

    return ListView.separated(
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final channel = filtered[index];
        final isChecked = _selectedByUrl.containsKey(channel.url);
        return ListTile(
          dense: true,
          leading: Checkbox(
            value: isChecked,
            onChanged: (_) => _toggleChannelSelection(channel),
          ),
          title: Text(
            channel.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          subtitle: Text(
            '${channel.group} · ${channel.url}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white38),
          ),
          trailing: FilledButton.tonal(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(fontSize: 11),
            ),
            onPressed: () => _playSingle(channel),
            child: const Text('播放'),
          ),
          onTap: () => _playSingle(channel),
        );
      },
    );
  }

  Widget _buildSelectionBar(int visibleCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      decoration: const BoxDecoration(
        color: Color(0xFF161C28),
        border: Border(top: BorderSide(color: Color(0xFF232936))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '已勾选 ${_selectedByUrl.length} 个频道（当前布局共 $visibleCount 个窗口）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: () => setState(_selectedByUrl.clear),
            child: const Text('清空'),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: _fillVisibleSlots,
            icon: const Icon(Icons.grid_view_rounded, size: 16),
            label: const Text('一键填窗播放'),
          ),
        ],
      ),
    );
  }
}

class _AddOnlineM3uDialog extends StatefulWidget {
  const _AddOnlineM3uDialog();

  @override
  State<_AddOnlineM3uDialog> createState() => _AddOnlineM3uDialogState();
}

class _AddOnlineM3uDialogState extends State<_AddOnlineM3uDialog> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _urlController.text.trim();
    final uri = Uri.tryParse(url);
    if (url.isEmpty ||
        uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(() => _errorText = '请输入有效的 http:// 或 https:// 订阅地址');
      return;
    }
    Navigator.of(context).pop((url: url, name: _nameController.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 440.0);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('添加在线 M3U / IPTV 订阅'),
      content: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _urlController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'https://example.com/playlist.m3u',
                border: const OutlineInputBorder(),
                isDense: true,
                errorText: _errorText,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                hintText: '订阅名称（可选）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('导入'),
        ),
      ],
    );
  }
}
