import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/status.dart';
import '../data/flags.dart';
import '../data/geo.dart';
import '../models/profile.dart';
import '../widgets/ambient.dart';
import '../widgets/charts.dart';
import '../widgets/globe.dart';
import 'country_sheet.dart';
import 'privacy_page.dart';
import 'profile_editor.dart';
import 'techniques_page.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, required this.state, required this.onOpenProfiles});
  final AppState state;
  final VoidCallback onOpenProfiles;

  Future<void> _press(BuildContext context) async {
    final st = state.status;
    if (state.busy) return;
    if (state.availableProfiles.isEmpty) {
      if (state.bootstrappingSubscriptions) { await state.connect(); return; }
      onOpenProfiles(); return;
    }
    if (!st.isActive) { await state.connect(); return; }
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.power_settings_new_rounded),
      title: Text(state.tr('قطع اتصال؟', 'Disconnect?')),
      content: Text(state.tr('تونل بسته می‌شود و ترافیک دیگر محافظت نمی‌شود.',
          'The tunnel will close and traffic will no longer be protected.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(state.tr('بمان', 'Stay connected'))),
        FilledButton.tonal(onPressed: () => Navigator.pop(ctx, true), child: Text(state.tr('قطع کن', 'Disconnect'))),
      ],
    ));
    if (ok == true) await state.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    final st = state.status;
    final s = state.s;
    final t = state.theme;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final width = MediaQuery.sizeOf(context).width;
    final active = st.isActive ? state.byId(st.profileId) : null;
    final stats = state.countryStats;
    final activeIso = st.exitCountry.length == 2 ? st.exitCountry
        : active == null ? null : state.countryCodeOf(active);
    final markers = [
      for (final c in stats.values)
        if (c.iso != 'XX' && c.alive > 0 && countries.containsKey(c.iso))
          GlobeMarker(iso: c.iso, count: c.alive, confidence: c.confidence, alive: c.alive,
            active: st.isConnected && c.iso == activeIso),
    ];

    final globe = Stack(alignment: Alignment.center, children: [
      EarthGlobe(
        markers: markers,
        animate: state.animate && !state.batterySaver && !MediaQuery.disableAnimationsOf(context),
        primary: t.secondary, accent: t.accent, warm: const Color(0xFFFFB84D),
        focusIso: state.focusCountry ?? (st.isConnected ? activeIso : null),
        connecting: st.isBusy || state.busy,
        rttMs: st.isConnected ? st.avgRttMs : 0,
        // Fewer frames when the tunnel is up and the user is not touching the globe.
        frameMs: state.batterySaver ? 66 : (st.isConnected ? 50 : 33),
        size: wide ? 470.0 : (width - 32).clamp(260.0, 420.0).toDouble(),
        onCountryTap: (iso) => showCountrySheet(context, state, iso),
      ),
      _PowerButton(state: state, onPressed: () => _press(context)),
    ]);

    String headline;
    if (st.isConnected) {
      final c = countryOf(activeIso);
      headline = '${c.name(s.isFa)} · ${st.avgRttMs.round()} ms';
    } else if (st.state == 'error') {
      final message = st.displayError(s.isFa);
      headline = message.length > 90 ? '${message.substring(0, 90)}…' : message;
    } else if (st.isBusy || state.busy) {
      headline = st.progress.isNotEmpty ? st.progress
          : state.tr('در حال مسابقهٔ سریع‌ترین مسیرها…', 'Racing the fastest paths…');
    } else {
      headline = state.autoBest
          ? state.tr('لمس کنید: اتصال خودکار به سریع‌ترین', 'Tap: auto-connect to the fastest')
          : state.tr('لمس کنید تا وصل شوید', 'Tap to connect');
    }

    final status = Column(children: [
      Text(s.state(st.state), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800,
        color: t.orbColor(st.state, st.health))),
      const SizedBox(height: 4),
      Row(mainAxisSize: MainAxisSize.min, children: [
        if (st.isConnected && activeIso != null) ...[
          FlagIcon(activeIso, width: 26, radius: 4),
          const SizedBox(width: 8),
        ],
        Flexible(child: Text(headline, textAlign: TextAlign.center, maxLines: 2,
          overflow: TextOverflow.ellipsis, style: TextStyle(color: t.muted, fontSize: 13))),
      ]),
      if (!st.isActive && !state.busy && state.idleSealed) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _Pill(t: t, icon: Icons.verified_rounded,
          text: state.tr('صفر مصرف: هیچ پورت، موتور یا اتصالی باز نیست',
              'Zero footprint: no port, engine or link is open'))),
      if (st.isConnected) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(
        alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
          if (active != null) _Pill(t: t, icon: Icons.layers_rounded, text: active.name),
          if (st.exitIp.isNotEmpty) _Pill(t: t, icon: Icons.public_rounded, text: st.exitIp),
          if (st.path.isNotEmpty) _Pill(t: t, icon: Icons.cloud_done_rounded, text: st.path),
          if (st.warpExit) _Pill(t: t, icon: Icons.bolt_rounded, text: 'WARP'),
          if (st.switches > 0) _Pill(t: t, icon: Icons.auto_mode_rounded,
            text: state.tr('${st.switches} بهینه‌سازی بی‌وقفه', '${st.switches} seamless upgrades')),
          _Pill(t: t, icon: Icons.timer_outlined, text: s.n(formatDuration(st.uptimeSec))),
        ])),
    ]);

    final actions = Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
      FilterChip(
        selected: state.autoBest,
        onSelected: state.setAutoBest,
        avatar: const Icon(Icons.auto_awesome_rounded, size: 18),
        label: Text(state.tr('هوشمند', 'Smart'))),
      ActionChip(
        avatar: const Icon(Icons.travel_explore_rounded, size: 18),
        label: Text(state.tr('ترفندهای عبور', 'Techniques')),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TechniquesPage(state: state)))),
      ActionChip(
        avatar: const Icon(Icons.policy_outlined, size: 18),
        label: Text(state.tr('آزمون نشت', 'Leak test')),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrivacyPage(state: state)))),
      if (!st.isActive && !state.busy)
        ActionChip(
          avatar: state.discovering
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.radar_rounded, size: 18),
          label: Text(state.tr('کشف کشورها', 'Discover countries')),
          onPressed: state.discovering ? null : () => state.discoverSample()),
      if (state.selected != null && !st.isActive)
        ActionChip(
          avatar: const Icon(Icons.alt_route_rounded, size: 18),
          label: Text(state.tr('مسیر و حفاظت', 'Route & guards')),
          onPressed: () async {
            final p = state.selected!;
            final edited = await Navigator.of(context).push<Profile>(MaterialPageRoute(
              builder: (_) => ProfileEditor(state: state, initial: p.copy())));
            if (edited != null) state.upsertProfile(edited);
          }),
    ]);

    // Measured better path: shown, never applied without the user's tap.
    final pathCard = state.hasPathSuggestion ? GlassCard(theme: t, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.bolt_rounded, color: t.accent),
          const SizedBox(width: 8),
          Expanded(child: Text(
            st.suggestReason == 'dead'
                ? state.tr('این کانفیگ جواب نمی‌دهد؛ مسیر سالمی پیدا شد', 'This config is not responding; a working path was found')
                : state.tr('مسیر خیلی بهتری پیدا شد', 'A much better path was found'),
            style: const TextStyle(fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 6),
        Text(
          st.suggestReason == 'dead'
              ? '${st.suggestName} · ${st.suggestDelayMs} ms'
              : '${st.suggestName} · ${st.suggestDelayMs} ms ${state.tr('به‌جای', 'instead of')} ${st.suggestCurrentMs} ms',
          style: TextStyle(color: t.muted, fontSize: 13)),
        const SizedBox(height: 4),
        Text(state.tr('تا تأیید نکنید جابه‌جا نمی‌شوید.', 'Nothing changes until you confirm.'),
          style: TextStyle(color: t.muted, fontSize: 11)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: state.busy ? null : state.acceptSuggestion,
            icon: const Icon(Icons.swap_horiz_rounded),
            label: Text(state.tr('تأیید و جابه‌جایی', 'Confirm & switch')))),
          const SizedBox(width: 8),
          TextButton(onPressed: state.dismissSuggestion,
            child: Text(state.tr('همین‌جا بمان', 'Stay here'))),
        ]),
      ])) : const SizedBox.shrink();

    final proxyOnly = st.isConnected && (state.mode == 'proxy' || !state.bridge.supportsVpn) &&
        !(state.systemProxy && state.bridge.supportsSystemProxy);
    final proxyCard = proxyOnly && st.socksAddr.isNotEmpty ? GlassCard(theme: t, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.lan_rounded, color: t.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(state.tr('حالت فقط پروکسی', 'Proxy-only mode'),
            style: const TextStyle(fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 4),
        Text(state.tr('فقط برنامه‌هایی که این آدرس را بگیرند عبور می‌کنند؛ چیز دیگری تغییر نمی‌کند.',
            'Only apps pointed at these addresses use the tunnel; nothing else changes.'),
          style: TextStyle(color: t.muted, fontSize: 12)),
        const SizedBox(height: 6),
        _CopyRow(label: 'SOCKS5', value: st.socksAddr),
        if (st.httpAddr.isNotEmpty) _CopyRow(label: 'HTTP', value: st.httpAddr),
      ])) : const SizedBox.shrink();

    final suggestions = state.suggestions;
    final suggestionCard = suggestions.isEmpty ? const SizedBox.shrink() : GlassCard(theme: t, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.tips_and_updates_rounded, color: t.accent),
          const SizedBox(width: 8),
          Text(state.tr('پیشنهاد هوشمند', 'Smart suggestions'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 6),
        for (final sg in suggestions.take(3)) ListTile(
          contentPadding: EdgeInsets.zero, dense: true,
          title: Text(s.isFa ? sg.titleFa : sg.titleEn, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(s.isFa ? sg.bodyFa : sg.bodyEn),
          trailing: const Icon(Icons.arrow_forward_rounded),
          onTap: state.busy ? null : () => sg.action()),
      ]));

    final countriesCard = GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.public_rounded, color: t.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(state.tr('کشورها', 'Countries'), style: const TextStyle(fontWeight: FontWeight.w700))),
        Text(state.tr('${state.healthyProfileCount} کانفیگ سالم', '${state.healthyProfileCount} healthy configs'),
          style: TextStyle(color: t.muted, fontSize: 12)),
      ]),
      const SizedBox(height: 10),
      SizedBox(height: 92, child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final c in state.rankedCountries.take(40)) Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: _CountryTile(state: state, stat: c, onTap: () => showCountrySheet(context, state, c.iso))),
      ])),
    ]));

    final stats2 = Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
      _Mini(t: t, icon: Icons.south_rounded, label: s.t('download'), value: s.n(formatRate(st.downRate))),
      _Mini(t: t, icon: Icons.north_rounded, label: s.t('upload'), value: s.n(formatRate(st.upRate))),
      _Mini(t: t, icon: Icons.favorite_rounded, label: s.t('health'), value: s.n('${st.health}%')),
      _Mini(t: t, icon: Icons.hub_rounded, label: state.tr('مسیرهای آماده', 'Paths ready'), value: s.n('${st.pool}')),
    ]);

    final traffic = GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.show_chart_rounded, color: t.accent),
        const SizedBox(width: 8),
        Text(s.t('traffic'), style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 12),
      RepaintBoundary(child: TrafficSparkline(theme: t, down: state.downHistory, up: state.upHistory)),
    ]));

    final showBootstrapBanner = state.bootstrappingSubscriptions ||
        (state.availableProfiles.isEmpty && state.subscriptions.isNotEmpty);
    final sourceSuffix = state.bootstrapSource.isEmpty ? '' : ' · ${state.bootstrapSource}';
    final bootstrapBanner = showBootstrapBanner
        ? GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.satellite_alt_rounded, color: t.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(
                state.tr('در حال زنده‌سازی اطلس و دریافت کانفیگ‌ها',
                    'Waking the atlas and loading configs'),
                style: const TextStyle(fontWeight: FontWeight.w700))),
              if (state.bootstrappingSubscriptions)
                const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: 8),
            if (state.bootstrappingSubscriptions) ...[
              LinearProgressIndicator(
                value: state.bootstrapTotal == 0 ? null :
                    state.bootstrapCompleted / state.bootstrapTotal,
                minHeight: 4),
              const SizedBox(height: 6),
              Text(
                state.tr(
                  '${state.bootstrapCompleted} از ${state.bootstrapTotal} منبع بررسی شد$sourceSuffix',
                  '${state.bootstrapCompleted}/${state.bootstrapTotal} sources checked$sourceSuffix'),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.muted, fontSize: 11)),
            ] else ...[
              Text(state.tr('هنوز کانفیگ قابل استفاده‌ای دریافت نشده است.',
                  'No usable configs have arrived yet.'),
                style: TextStyle(color: t.muted, fontSize: 12)),
              Align(alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: state.refreshDefaultCatalog,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(state.tr('تلاش دوباره', 'Retry now')))),
            ],
          ]))
        : const SizedBox.shrink();

    final main = Column(children: [
      _Header(state: state),
      const SizedBox(height: 6),
      globe,
      const SizedBox(height: 8),
      status,
      if (state.hasPathSuggestion) ...[const SizedBox(height: 12), pathCard],
      if (proxyOnly && st.socksAddr.isNotEmpty) ...[const SizedBox(height: 12), proxyCard],
      const SizedBox(height: 12),
      actions,
      if (showBootstrapBanner) ...[
        const SizedBox(height: 12),
        bootstrapBanner,
      ],
    ]);

    if (wide) {
      return Padding(padding: const EdgeInsets.fromLTRB(12, 16, 20, 16), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: ListView(children: [main, const SizedBox(height: 18), stats2])),
          const SizedBox(width: 20),
          Expanded(flex: 4, child: ListView(children: [
            countriesCard, const SizedBox(height: 14), suggestionCard, const SizedBox(height: 14), traffic])),
        ]));
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 110), children: [
      main,
      const SizedBox(height: 16),
      stats2,
      const SizedBox(height: 14),
      suggestionCard,
      const SizedBox(height: 14),
      countriesCard,
      const SizedBox(height: 14),
      if (st.isConnected) traffic,
    ]);
  }
}

class _PowerButton extends StatelessWidget {
  const _PowerButton({required this.state, required this.onPressed});
  final AppState state;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final t = state.theme;
    final st = state.status;
    final color = t.orbColor(st.state, st.health);
    final working = state.busy || st.isBusy;
    return Semantics(
      button: true,
      label: state.s.t(st.isActive ? 'disconnect' : 'connect'),
      child: GestureDetector(
        onTap: onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 350),
          width: 86, height: 86,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: 0.35),
            border: Border.all(color: color, width: st.isConnected ? 3 : 2),
            boxShadow: [BoxShadow(color: color.withValues(alpha: st.isConnected ? 0.55 : 0.25), blurRadius: 28, spreadRadius: 2)],
          ),
          child: Stack(alignment: Alignment.center, children: [
            if (working) SizedBox.expand(child: CircularProgressIndicator(strokeWidth: 2.5, color: color)),
            Icon(Icons.power_settings_new_rounded, size: 40, color: color),
          ]),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    final t = state.theme;
    return Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('SOHRABI', textDirection: TextDirection.ltr,
          style: TextStyle(color: t.primary, fontSize: 10, letterSpacing: 5)),
        Text(state.s.t('app'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: t.onSurface)),
      ])),
      if (state.refreshing.isNotEmpty)
        Tooltip(message: state.tr('به‌روزرسانی اشتراک‌ها', 'Refreshing subscriptions'),
          child: const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      if (state.pinging.isNotEmpty) Padding(padding: const EdgeInsetsDirectional.only(start: 10),
        child: Tooltip(message: state.tr('در حال سنجش کانفیگ‌ها', 'Measuring configs'),
          child: Icon(Icons.radar_rounded, color: t.accent))),
    ]);
  }
}

class _CountryTile extends StatelessWidget {
  const _CountryTile({required this.state, required this.stat, required this.onTap});
  final AppState state;
  final CountryStat stat;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = state.theme;
    final c = countryOf(stat.iso);
    return GlassCard(theme: t, radius: 18, padding: const EdgeInsets.all(10), onTap: onTap,
      child: SizedBox(width: 86, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          FlagIcon(c.iso, width: 30, radius: 4),
          const Spacer(),
          if (stat.confidence > 0) Text('${stat.confidence}', style: TextStyle(color: t.accent, fontWeight: FontWeight.w800, fontSize: 12)),
        ]),
        const SizedBox(height: 4),
        Text(c.name(state.s.isFa), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
        Text('${stat.alive} · ${stat.avgDelay}ms',
          style: TextStyle(color: t.muted, fontSize: 11)),
      ])));
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.t, required this.icon, required this.text});
  final dynamic t;
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
      color: (t.primary as Color).withValues(alpha: 0.12), border: Border.all(color: t.glassBorder as Color)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 14, color: t.primary as Color),
      const SizedBox(width: 5),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160),
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
    ]));
}

class _Mini extends StatelessWidget {
  const _Mini({required this.t, required this.icon, required this.label, required this.value});
  final dynamic t;
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => GlassCard(theme: t, radius: 18,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: SizedBox(width: 120, child: Row(children: [
      Icon(icon, size: 18, color: t.accent as Color),
      const SizedBox(width: 8),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.muted as Color, fontSize: 11)),
        Text(value, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w800)),
      ])),
    ])));
}


class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Row(children: [
    SizedBox(width: 64, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
    Expanded(child: SelectableText(value, textDirection: TextDirection.ltr,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 13))),
    IconButton(
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.copy_rounded, size: 18),
      onPressed: () => Clipboard.setData(ClipboardData(text: value))),
  ]);
}
