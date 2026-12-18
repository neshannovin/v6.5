import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/geo.dart';
import '../data/flags.dart';
import '../models/profile.dart';
import '../widgets/ambient.dart';

/// Country detail: how many configs, how trustworthy, how fast, how private.
Future<void> showCountrySheet(BuildContext context, AppState state, String iso) {
  state.focus(iso);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ListenableBuilder(listenable: state, builder: (context, _) =>
        _CountrySheet(state: state, iso: iso)),
  ).whenComplete(() => state.focus(null));
}

class _CountrySheet extends StatefulWidget {
  const _CountrySheet({required this.state, required this.iso});
  final AppState state;
  final String iso;
  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  String sort = 'speed';

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final t = state.theme;
    final c = countryOf(widget.iso);
    final stat = state.countryStats[widget.iso];
    final isFa = state.s.isFa;
    final members = List<Profile>.of(stat?.members ?? const [])
      .where((p) => state.health[p.id]?.alive == true).toList();
    int delay(Profile p) => state.health[p.id]?.alive == true ? state.health[p.id]!.delayMs! : 1 << 30;
    switch (sort) {
      case 'security':
        members.sort((a, b) => state.insight(b).securityScore.compareTo(state.insight(a).securityScore));
      case 'stable':
        members.sort((a, b) => (state.health[b.id]?.reliability ?? 0).compareTo(state.health[a.id]?.reliability ?? 0));
      default:
        members.sort((a, b) => delay(a).compareTo(delay(b)));
    }
    return Directionality(
      textDirection: isFa ? TextDirection.rtl : TextDirection.ltr,
      child: DraggableScrollableSheet(
        initialChildSize: 0.62, minChildSize: 0.35, maxChildSize: 0.94, expand: false,
        builder: (context, controller) => Container(
          decoration: BoxDecoration(
            color: t.background.first.withValues(alpha: 0.97),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: t.glassBorder),
          ),
          child: ListView(controller: controller, padding: const EdgeInsets.fromLTRB(18, 10, 18, 24), children: [
            Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(
              color: t.muted, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 14),
            Row(children: [
              FlagIcon(c.iso, width: 60, radius: 8),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.name(isFa), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                Text(state.tr('${stat?.alive ?? 0} کانفیگ سالم از ${stat?.catalogued ?? 0} شناسایی‌شده',
                    '${stat?.alive ?? 0} healthy configs · ${stat?.catalogued ?? 0} discovered'),
                  style: TextStyle(color: t.muted)),
              ])),
              _Ring(value: stat?.confidence ?? 0, color: t.accent, label: state.tr('اطمینان', 'trust')),
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 10, children: [
              _Metric(t: t, icon: Icons.speed_rounded, label: state.tr('میانگین تأخیر', 'Avg delay'),
                value: stat == null || stat.avgDelay == 0 ? '—' : '${stat.avgDelay} ms'),
              _Metric(t: t, icon: Icons.bolt_rounded, label: state.tr('بهترین', 'Best'),
                value: stat == null || stat.bestDelay == 0 ? '—' : '${stat.bestDelay} ms'),
              _Metric(t: t, icon: Icons.verified_rounded, label: state.tr('پایداری', 'Stability'),
                value: '${stat?.reliability ?? 0}%'),
              _Metric(t: t, icon: Icons.shield_rounded, label: state.tr('امنیت', 'Security'),
                value: '${stat?.security ?? 0}/100'),
              _Metric(t: t, icon: Icons.water_drop_outlined, label: state.tr('بدون نشت', 'Leak-safe'),
                value: '${stat?.leakSafePct ?? 0}%'),
              _Metric(t: t, icon: Icons.cloud_outlined, label: 'CDN', value: '${stat?.cdn ?? 0}'),
            ]),
            if (stat != null && stat.protocols.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in stat.protocols.entries)
                  Chip(label: Text('${e.key.toUpperCase()} · ${e.value}'), visualDensity: VisualDensity.compact),
              ]),
            ],
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: FilledButton.icon(
                onPressed: state.busy || members.isEmpty ? null : () async {
                  Navigator.of(context).pop();
                  if (state.status.isActive) await state.disconnect();
                  await state.connect(country: widget.iso);
                },
                icon: const Icon(Icons.flash_on_rounded),
                label: Text(state.tr('اتصال به بهترین ${c.name(true)}', 'Connect best in ${c.en}')),
              )),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: state.tr('سنجش همه', 'Test all'),
                onPressed: () async {
                  for (final p in members.take(12)) {
                    await state.ping(p);
                  }
                },
                icon: const Icon(Icons.network_check_rounded)),
            ]),
            const SizedBox(height: 14),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'speed', label: Text(state.tr('سرعت', 'Speed')), icon: const Icon(Icons.speed_rounded)),
                ButtonSegment(value: 'stable', label: Text(state.tr('ثبات', 'Stable')), icon: const Icon(Icons.timeline_rounded)),
                ButtonSegment(value: 'security', label: Text(state.tr('امنیت', 'Secure')), icon: const Icon(Icons.lock_rounded)),
              ],
              selected: {sort},
              onSelectionChanged: (v) => setState(() => sort = v.first),
            ),
            const SizedBox(height: 8),
            if (members.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 22),
                child: Center(child: Text(
                  state.tr('هنوز کانفیگ سالمی در این کشور تأیید نشده است.',
                      'No working config has been verified in this country yet.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.muted))),
              )
            else
              for (final p in members.take(80)) _ProfileRow(state: state, p: p),
          ]),
        ),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.state, required this.p});
  final AppState state;
  final Profile p;
  @override
  Widget build(BuildContext context) {
    final t = state.theme;
    final h = state.health[p.id];
    final ins = state.insight(p);
    final risk = ins.leakRisk;
    final riskColor = risk == 'low' ? t.accent : risk == 'medium' ? const Color(0xFFFFB84D) : const Color(0xFFFF6B6B);
    final active = state.status.profileId == p.id && state.status.isActive;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GlassCard(
        theme: t, radius: 16, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: state.busy ? null : () async {
          Navigator.of(context).pop();
          if (state.status.isActive) await state.disconnect();
          await state.connect(only: p);
        },
        child: Row(children: [
          Icon(active ? Icons.radio_button_checked : Icons.circle_outlined, size: 18,
            color: active ? t.accent : t.muted),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${ins.protocol.toUpperCase()} · ${ins.transport} · ${ins.security}${ins.cdn ? ' · CDN' : ''}',
              style: TextStyle(color: t.muted, fontSize: 11)),
          ])),
          if (state.pinging.contains(p.id))
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Text(h?.alive == true ? '${h!.delayMs} ms' : (h != null && h.failures > 0 ? '✕' : '—'),
              style: TextStyle(fontWeight: FontWeight.w700, color: h?.alive == true ? t.accent : t.muted)),
          const SizedBox(width: 8),
          Tooltip(message: state.tr('امنیت ${ins.securityScore} · نشت: $risk', 'Security ${ins.securityScore} · leak: $risk'),
            child: Icon(Icons.shield_rounded, size: 18, color: riskColor)),
        ]),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.t, required this.icon, required this.label, required this.value});
  final dynamic t;
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => GlassCard(
    theme: t, radius: 16, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: SizedBox(width: 92, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 18, color: t.primary as Color),
      const SizedBox(height: 4),
      Text(label, style: TextStyle(color: t.muted as Color, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
    ])),
  );
}

class _Ring extends StatelessWidget {
  const _Ring({required this.value, required this.color, required this.label});
  final int value;
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => SizedBox(width: 64, height: 64, child: Stack(alignment: Alignment.center, children: [
    SizedBox.expand(child: CircularProgressIndicator(value: value / 100, strokeWidth: 5,
      color: color, backgroundColor: color.withValues(alpha: 0.15))),
    Column(mainAxisSize: MainAxisSize.min, children: [
      Text('$value', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      Text(label, style: const TextStyle(fontSize: 9)),
    ]),
  ]));
}
