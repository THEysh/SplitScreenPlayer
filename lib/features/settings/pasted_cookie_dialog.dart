import 'package:material_ui/material_ui.dart';

import '../../core/services/cookie_store.dart';

/// 粘贴 Cookie 对话框：域名 + `name=value; ...` 字符串。
class PastedCookieDialog extends StatefulWidget {
  const PastedCookieDialog({
    super.key,
    required this.existing,
    this.initialDomain,
    this.initialCookie,
  });

  final Map<String, String> existing;

  /// 可选：从剪贴板预填的域名与 Cookie。
  final String? initialDomain;
  final String? initialCookie;

  @override
  State<PastedCookieDialog> createState() => _PastedCookieDialogState();
}

class _PastedCookieDialogState extends State<PastedCookieDialog> {
  late final TextEditingController _domainController;
  late final TextEditingController _cookieController;

  @override
  void initState() {
    super.initState();
    final initialDomain = (widget.initialDomain?.trim().isNotEmpty ?? false)
        ? widget.initialDomain!.trim()
        : (widget.existing.keys.isNotEmpty
              ? widget.existing.keys.first
              : 'bilibili.com');
    _domainController = TextEditingController(text: initialDomain);
    _cookieController = TextEditingController(
      text: widget.initialCookie ?? widget.existing[initialDomain] ?? '',
    );
  }

  void _onDomainChanged(String domain) {
    final normalized =
        domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    final saved = widget.existing[normalized];
    if (saved != null) {
      _cookieController.text = saved;
    }
    setState(() {});
  }

  void _selectDomain(String domain) {
    _domainController.text = domain;
    final saved = widget.existing[domain];
    if (saved != null) {
      _cookieController.text = saved;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _domainController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 440.0);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('粘贴 Cookie'),
      content: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _domainController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '域名',
                hintText: 'bilibili.com / 91porn.com / pornhub.com（留空 Cookie 表示删除该站）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: _onDomainChanged,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: CookieStore.quickCookieDomains.map((domain) {
                final selected =
                    _domainController.text.trim().toLowerCase() == domain;
                return ChoiceChip(
                  key: Key('pasted-cookie-domain-chip-$domain'),
                  label: Text(domain, style: const TextStyle(fontSize: 11)),
                  selected: selected,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => _selectDomain(domain),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _cookieController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Cookie 字符串',
                hintText: 'SESSDATA=...; bili_jct=...',
                helperText: '从浏览器开发者工具复制（可带 Cookie: 前缀），分号分隔。'
                    '粘贴的 Cookie 保存在应用配置中（明文），不参与 yt-dlp；'
                    'B站至少需要 SESSDATA，91porn / Pornhub 填整段 Cookie。',
                helperMaxLines: 4,
                border: OutlineInputBorder(),
                isDense: true,
              ),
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
          onPressed: () => Navigator.of(context).pop(
            (
              domain: _domainController.text,
              cookie: _cookieController.text,
            ),
          ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
