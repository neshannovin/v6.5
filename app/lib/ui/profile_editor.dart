import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../models/profile.dart';
import '../widgets/ambient.dart';

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({super.key, required this.state, required this.initial});
  final AppState state;
  final Profile initial;

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  final _form = GlobalKey<FormState>();
  late final Profile p = widget.initial;
  late final _name = TextEditingController(text: p.name);
  late final _domains = TextEditingController(text: p.domains.join(', '));
  late final _link = TextEditingController(text: p.shareLink);
  late final _rules = TextEditingController(text: p.customRules.join('\n'));
  bool _saving = false;
  String? _saveError;
  late final _key = TextEditingController(text: p.key);
  late final _resolvers = TextEditingController(text: p.resolvers);
  late final _socks = TextEditingController(text: '${p.socksPort}');
  late final _http = TextEditingController(text: '${p.httpPort}');
  late final _advanced = TextEditingController(
      text: p.advanced.isEmpty ? '' : const JsonEncoder.withIndent('  ').convert(p.advanced));
  bool _showKey = false;
  String? _advancedError;

  static const _encryptions = <int, String>{
    0: 'None',
    1: 'XOR',
    2: 'ChaCha20',
    3: 'AES-128-GCM',
    4: 'AES-192-GCM',
    5: 'AES-256-GCM',
  };

  static const _strategies = <int, String>{
    9: 'Common Score (9)',
    6: 'Loss → Latency (6)',
    5: 'Hybrid (5)',
    4: 'Lowest Latency (4)',
    3: 'Least Loss (3)',
    7: 'Least-loss top random (7)',
    8: 'Least-loss top RR (8)',
    2: 'Round Robin (2)',
    1: 'Random (1)',
  };

  @override
  void dispose() {
    for (final c in [_name, _domains, _key, _resolvers, _socks, _http, _advanced, _link, _rules]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    Map<String, dynamic> adv = <String, dynamic>{};
    final raw = _advanced.text.trim();
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) throw const FormatException('object expected');
        adv = Map<String, dynamic>.from(decoded);
      } catch (e) {
        setState(() => _advancedError = '$e');
        return;
      }
    }
    if (!p.isDns && _link.text.trim() != p.shareLink) {
      setState(() { _saving = true; _saveError = null; });
      try {
        final imported = await widget.state.bridge.importLinks(_link.text.trim());
        if (imported.length != 1) throw const FormatException('Expected exactly one share link');
        final parsed = imported.single;
        p..kind = parsed.kind..shareLink = parsed.shareLink;
        adv = {...parsed.advanced, ...adv};
      } catch (e) {
        if (mounted) setState(() => _saveError = '$e');
        return;
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      if (!mounted) return;
    }
    p
      ..customRules = _rules.text.split('\n').map((v) => v.trim())
          .where((v) => v.isNotEmpty && !v.startsWith('#')).toList()
      ..name = _name.text.trim().isEmpty ? 'Sohrabi' : _name.text.trim()
      ..domains = _domains.text
          .split(RegExp(r'[,\s]+'))
          .map((d) => d.trim())
          .where((d) => d.isNotEmpty)
          .toList()
      ..key = _key.text.trim()
      ..resolvers = _resolvers.text
      ..socksPort = int.tryParse(_socks.text) ?? 10808
      ..httpPort = int.tryParse(_http.text) ?? 0
      ..advanced = adv;
    Navigator.of(context).pop(p);
  }

  Widget _dropdown<T>({
    required String label,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state.s;
    final t = widget.state.theme;
    String? req(String? v) => (v == null || v.trim().isEmpty) ? s.t('required') : null;

    Widget section(String title, IconData icon, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: GlassCard(
            theme: t,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Icon(icon, color: t.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800))),
                ]),
                const SizedBox(height: 12),
                ...children,
              ],
            ),
          ),
        );

    const gap = SizedBox(height: 12);

    return Directionality(
      textDirection: s.isFa ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: t.background.first,
        appBar: AppBar(
          title: Text(p.name.isEmpty ? s.t('addProfile') : p.name),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Icons.check_rounded), label: Text(s.t('save'))),
            ),
          ],
        ),
        body: Stack(children: [
          Positioned.fill(child: AmbientBackground(theme: t, animate: false)),
          Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                section(s.t('app'), Icons.badge_rounded, [
                  TextFormField(controller: _name, decoration: InputDecoration(labelText: s.t('name'))),
                  if (p.isDns) ...[
                  gap,
                  TextFormField(
                    controller: _domains,
                    validator: req,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(labelText: s.t('domains'), hintText: 't.example.com'),
                  ),
                  gap,
                  _dropdown<int>(
                    label: s.t('encryption'),
                    value: p.encryption,
                    items: [
                      for (final e in _encryptions.entries) DropdownMenuItem<int>(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => p.encryption = v ?? 1),
                  ),
                  gap,
                  TextFormField(
                    controller: _key,
                    obscureText: !_showKey,
                    textDirection: TextDirection.ltr,
                    validator: (v) => p.encryption == 0 ? null : req(v),
                    decoration: InputDecoration(
                      labelText: s.t('key'),
                      suffixIcon: IconButton(
                        icon: Icon(_showKey ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                        onPressed: () => setState(() => _showKey = !_showKey),
                      ),
                    ),
                  ),
                  ],
                ]),
                  // DNS-only credentials remain untouched for proxy profiles.
                if (p.isDns) section(s.t('resolvers'), Icons.dns_rounded, [
                  TextFormField(
                    controller: _resolvers,
                    validator: req,
                    minLines: 5,
                    maxLines: 14,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                    decoration: InputDecoration(labelText: s.t('resolverList'), alignLabelWithHint: true),
                  ),
                ]),
                if (p.isDns) section(s.t('preset'), Icons.auto_mode_rounded, [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final id in ['auto', 'balanced', 'turbo', 'survival', 'stealth'])
                      ChoiceChip(
                        label: Text(s.t(id)),
                        selected: p.preset == id,
                        onSelected: (_) => setState(() => p.preset = id),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Text(s.t('presetHelp'), style: TextStyle(color: t.muted, fontSize: 12)),
                  gap,
                  _dropdown<int?>(
                    label: s.t('strategy'),
                    value: p.strategy,
                    items: [
                      DropdownMenuItem<int?>(value: null, child: Text(s.t('default'))),
                      for (final e in _strategies.entries) DropdownMenuItem<int?>(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => p.strategy = v),
                  ),
                  gap,
                  _dropdown<int?>(
                    label: s.t('duplication'),
                    value: p.duplication,
                    items: [
                      DropdownMenuItem<int?>(value: null, child: Text(s.t('default'))),
                      for (final n in [1, 2, 3, 4, 5]) DropdownMenuItem<int?>(value: n, child: Text('×$n')),
                    ],
                    onChanged: (v) => setState(() => p.duplication = v),
                  ),
                ]),

                if (!p.isDns) section(widget.state.tr('لینک پروتکل', 'Protocol link'), Icons.link_rounded, [
                  Text(p.protocol.toUpperCase(), style: TextStyle(color: t.secondary)),
                  gap,
                  TextFormField(controller: _link, minLines: 2, maxLines: 5,
                    validator: req, textDirection: TextDirection.ltr,
                    decoration: InputDecoration(labelText: widget.state.tr('لینک کامل', 'Full share link'))),
                  if (!widget.state.available(p))
                    Text(widget.state.tr('این موتور نصب نیست؛ پروفایل نگهداری می‌شود ولی قابل اتصال نیست.',
                      'This engine is absent; the profile is stored but cannot connect.'),
                      style: TextStyle(color: t.accent)),
                ]),
                if (!p.isDns) section(widget.state.tr('قطب‌نمای مسیر', 'Route compass'), Icons.alt_route_rounded, [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final route in ['global', 'iran', 'custom'])
                      ChoiceChip(
                        label: Text(route == 'iran' ? widget.state.tr('ایران مستقیم', 'Iran direct') :
                          route == 'custom' ? widget.state.tr('سفارشی', 'Custom') : widget.state.tr('جهانی', 'Global')),
                        selected: p.routing == route,
                        onSelected: (_) => setState(() => p.routing = route)),
                  ]),
                  if (p.routing == 'custom') ...[
                    gap,
                    TextFormField(controller: _rules, minLines: 3, maxLines: 8,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(labelText: widget.state.tr('قواعد مسیر؛ هر خط یک قاعده',
                        'Rules; one rule per line'), hintText: 'direct:domain:example.ir\nproxy:full:api.example.com\nblock:keyword:ads\ndirect:192.0.2.0/24')),
                  ],
                  gap,
                  Text(widget.state.tr('پس از اتصال بعدی اعمال می‌شود. بدون فایل‌های geodata، ایران مستقیم فقط دامنه‌های .ir است؛ پوشش IP و دسته‌بندی به هر دو فایل داده نیاز دارد. خطای قاعده در گزارش هسته نمایش داده می‌شود.',
                    'Applies on next connect. Iran direct uses .ir only without geodata assets; full IP/category rules require both assets. geosite selectors need geodata. Rule errors appear in core logs.'), style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
                if (!p.isDns) section(widget.state.tr('تنظیم شبکه و TLS', 'Network & TLS tuning'), Icons.wifi_tethering_rounded, [
                  _dropdown<String>(label: widget.state.tr('قطعه‌بندی TLS', 'TLS fragmentation'),
                    value: p.fragment,
                    items: [for (final v in ['off', 'balanced', 'strong']) DropdownMenuItem(value: v, child: Text(v))],
                    onChanged: (v) => setState(() => p.fragment = v ?? 'off')),
                  gap,
                  _dropdown<String>(label: widget.state.tr('نوع شبکه', 'Network hint'),
                    value: p.network,
                    items: [for (final v in ['auto', 'wifi', 'cellular']) DropdownMenuItem(value: v, child: Text(v))],
                    onChanged: (v) => setState(() => p.network = v ?? 'auto')),
                  gap,
                  Text(widget.state.tr('خاموش سازگارتر است؛ قطعه‌بندی فقط روی انتقال‌های پشتیبانی‌شده اعمال می‌شود و تضمین عبور نیست.',
                    'Off is most compatible. Fragmentation applies only to supported transports; stronger tuning is not a bypass guarantee.'),
                    style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
                if (!p.isDns) section(widget.state.tr('درخواست‌های حریم خصوصی', 'Privacy policy requests'), Icons.verified_user_outlined, [
                  SwitchListTile(contentPadding: EdgeInsets.zero, value: p.blockIPv6,
                    title: Text(widget.state.tr('مسدودسازی IPv6 در مسیر تحت کنترل', 'Block IPv6 in managed traffic')),
                    onChanged: (v) => setState(() => p.blockIPv6 = v)),
                  SwitchListTile(contentPadding: EdgeInsets.zero, value: p.blockSTUN,
                    title: Text(widget.state.tr('مسدودسازی STUN در مسیر تحت کنترل', 'Block STUN in managed traffic')),
                    onChanged: (v) => setState(() => p.blockSTUN = v)),
                  Text(widget.state.tr(
                    'قواعد IPv6 و STUN در Xray اجرا می‌شوند، نه لزوماً کل دستگاه. قفل دائمی اندروید تنظیم سیستم است. فایروال ویندوز فقط با اجرای دستی scoped-kill-switch.ps1 توسط مدیر فعال می‌شود؛ فیلد killSwitch به‌تنهایی اثری ندارد.',
                    'IPv6/STUN are managed Xray rules, not proof of device-wide protection. Android lockdown is an OS action. Windows firewall is a manual Administrator opt-in via scoped-kill-switch.ps1; the stored killSwitch flag alone does nothing.'),
                    style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
                section(p.isDns ? s.t('dnsTurbo') : widget.state.tr('درگاه‌های محلی', 'Local listeners'), Icons.bolt_rounded, [
                  if (p.isDns) SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: p.fakeDns,
                    title: Text(s.t('fakeDns')),
                    onChanged: (v) => setState(() => p.fakeDns = v),
                  ),
                  if (p.isDns) SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: p.localDns,
                    title: Text('${s.t('localDns')} (127.0.0.1:${p.localDnsPort})'),
                    onChanged: (v) => setState(() => p.localDns = v),
                  ),
                  gap,
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        controller: _socks,
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          return n == null || n < 1 || n > 65535 ? '1–65535' : null;
                        },
                        decoration: InputDecoration(labelText: s.t('socksPort')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _http,
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          return n == null || n < 0 || n > 65535 ? '0–65535' : null;
                        },
                        decoration: InputDecoration(labelText: s.t('httpPort')),
                      ),
                    ),
                  ]),
                ]),
                section(s.t('advanced'), Icons.science_rounded, [
                  TextField(
                    controller: _advanced,
                    minLines: 3,
                    maxLines: 12,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                    decoration: InputDecoration(
                      hintText: s.t('advancedHint'),
                      errorText: _advancedError,
                    ),
                  ),
                ]),
                if (_saveError != null) Text(_saveError!, style: TextStyle(color: t.accent)),
                if (_saving) const LinearProgressIndicator(),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
