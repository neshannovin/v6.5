import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/support_bundle.dart';
import '../widgets/ambient.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key, required this.state});
  final AppState state;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final _scroll = ScrollController();
  String _query = '';
  bool _follow = true;
  String _level = 'ALL';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Color _levelColor(String lvl) {
    final t = widget.state.theme;
    switch (lvl) {
      case 'ERROR':
        return const Color(0xFFFF6B81);
      case 'WARN':
        return const Color(0xFFFFB84D);
      case 'DEBUG':
        return t.muted;
      default:
        return t.accent;
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final s = st.s;
    final t = st.theme;
    final q = _query.toLowerCase();
    final lines = st.logs.where((l) {
      if (_level != 'ALL' && l.level != _level) return false;
      return q.isEmpty || l.text.toLowerCase().contains(q);
    }).toList();

    if (_follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Text(s.t('logs'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
            const Spacer(),
            IconButton(
              tooltip: st.tr('کپی بسته پشتیبانی پالایش‌شده', 'Copy redacted support bundle'),
              icon: const Icon(Icons.copy_all_rounded),
              onPressed: () async {
                final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                  title: Text(st.tr('خروجی تشخیصی', 'Diagnostic export')),
                  content: Text(st.tr(
                    'تا ۲۰۰ خط از گزارش‌های فیلترشده و اطلاعات نسخه کپی می‌شود. لینک‌ها، شناسه‌ها و کلیدهای شناخته‌شده پوشانده می‌شوند؛ قبل از ارسال بازبینی کنید. پالایش صددرصدی گزارش‌های ناشناخته تضمین نمی‌شود.',
                    'Copies up to 200 filtered log lines and version information. Known links, IDs and keys are masked. Review before sharing; arbitrary third-party logs cannot be guaranteed fully redacted.')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('select'))),
                  ],
                ));
                if (confirmed != true) return;
                await Clipboard.setData(ClipboardData(text: supportBundle(profiles: st.profiles,
                  logs: lines, status: st.status, capabilities: st.coreCapabilities, mode: st.mode)));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('copied'))));
              },
            ),
            IconButton(
              tooltip: s.t('clear'),
              icon: const Icon(Icons.delete_sweep_rounded),
              onPressed: st.clearLogs,
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: s.t('search'),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _level,
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('ALL')),
                  DropdownMenuItem(value: 'INFO', child: Text('INFO')),
                  DropdownMenuItem(value: 'WARN', child: Text('WARN')),
                  DropdownMenuItem(value: 'ERROR', child: Text('ERROR')),
                  DropdownMenuItem(value: 'DEBUG', child: Text('DEBUG')),
                ],
                onChanged: (v) => setState(() => _level = v ?? 'ALL'),
              ),
            ),
            const SizedBox(width: 4),
            FilterChip(
              label: Text(s.t('autoScroll')),
              selected: _follow,
              onSelected: (v) => setState(() => _follow = v),
            ),
          ]),
          const SizedBox(height: 10),
          Expanded(
            child: GlassCard(
              theme: t,
              padding: const EdgeInsets.all(10),
              child: lines.isEmpty
                  ? Center(child: Text(s.t('empty'), style: TextStyle(color: t.muted)))
                  : Directionality(
                      textDirection: TextDirection.ltr,
                      child: ListView.builder(
                        controller: _scroll,
                        itemCount: lines.length,
                        itemBuilder: (context, i) {
                          final l = lines[i];
                          final time =
                              '${l.time.hour.toString().padLeft(2, '0')}:${l.time.minute.toString().padLeft(2, '0')}:${l.time.second.toString().padLeft(2, '0')}';
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: SelectableText.rich(
                              TextSpan(children: [
                                TextSpan(text: '$time ', style: TextStyle(color: t.muted)),
                                TextSpan(
                                  text: '${l.level.padRight(5)} ',
                                  style: TextStyle(color: _levelColor(l.level), fontWeight: FontWeight.w700),
                                ),
                                TextSpan(text: l.text),
                              ]),
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
