import 'package:material_ui/material_ui.dart';

import '../../core/services/cookie_store.dart';

/// 粘贴 / 编辑单站 Cookie 对话框：支持全平台快捷切换与单站清除。
class PastedCookieDialog extends StatefulWidget {
  const PastedCookieDialog({
    super.key,
    required this.existing,
    this.initialDomain,
    this.initialCookie,
  });

  final Map<String, String> existing;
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

  String get _normalizedDomain => _domainController.text
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'^\.+'), '');

  void _onDomainChanged(String domain) {
    final normalized =
        domain.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    final saved = widget.existing[normalized];
    if (saved != null) _cookieController.text = saved;
    setState(() {});
  }

  void _selectDomain(String domain) {
    _domainController.text = domain;
    _cookieController.text = widget.existing[domain] ?? '';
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
    final width = (MediaQuery.sizeOf(context).width - 40).clamp(260.0, 460.0);
    final hasExisting = widget.existing.containsKey(_normalizedDomain);
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('配置站点登录凭证'),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _domainController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '站点域名',
                  hintText: '如 bilibili.com / youtube.com / 91porn.com',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: _onDomainChanged,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: CookieStore.supportedPlatforms.map((p) {
                  final selected = _normalizedDomain == p.domain;
                  final configured = widget.existing.containsKey(p.domain);
                  return ChoiceChip(
                    key: Key('pasted-cookie-domain-chip-${p.domain}'),
                    label: Text(
                      configured ? '✓ ${p.label}' : p.label,
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _selectDomain(p.domain),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cookieController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Cookie 字符串',
                  hintText: '直接粘贴浏览器复制的 Cookie（留空保存即删除该站）',
                  helperText: '支持分号分隔的 name=value; ... 或带 Cookie: 前缀；按域名独立保存，互不影响。',
                  helperMaxLines: 3,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (hasExisting)
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              (domain: _domainController.text, cookie: ''),
            ),
            child: const Text(
              '移除此站',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            (domain: _domainController.text, cookie: _cookieController.text),
          ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
