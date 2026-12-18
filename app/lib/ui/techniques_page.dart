import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/presets.dart';
import '../data/source_catalog.dart';
import '../widgets/ambient.dart';

/// Techniques: operator-aware presets (MASQUE-h2 decoy SNI, Serverless,
/// WARP, WARP chain, Proton-over-WARP), smart toggles and the source catalog.
class TechniquesPage extends StatelessWidget {
  const TechniquesPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: state, builder: (context, _) {
      final t = state.theme;
      final isFa = state.s.isFa;
      final groups = <String, List<CatalogSource>>{};
      for (final c in catalogSources) {
        groups.putIfAbsent(c.group, () => []).add(c);
      }
      final active = state.status.isConnected ? state.byId(state.status.profileId) : null;
      final wireguards = state.profiles.where((p) => p.protocol == 'wireguard').toList();
      Widget section(String title, IconData icon, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, color: t.primary), const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)))]),
          const SizedBox(height: 8),
          ...children,
        ])));
      Widget preset(TechniquePreset p) {
        final ok = state.presetAvailable(p);
        final added = state.profiles.any((v) => v.shareLink.split('#').first == p.link.split('#').first);
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(isFa ? p.titleFa : p.titleEn),
          subtitle: Text(ok ? (isFa ? p.descFa : p.descEn)
              : state.tr('این هسته در این نسخه نصب نیست', 'This engine is not bundled in this build')),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: state.tr('افزودن', 'Add'), onPressed: !ok || added ? null : () => state.addLink(p.link),
              icon: Icon(added ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded)),
            IconButton(tooltip: state.tr('اتصال', 'Connect'), onPressed: !ok || state.busy ? null : () async {
              await state.addLink(p.link, connectNow: true);
              if (context.mounted) Navigator.of(context).pop();
            }, icon: const Icon(Icons.flash_on_rounded)),
          ]),
        );
      }
      final presets = state.presetsForOperator;
      return Directionality(
        textDirection: isFa ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          backgroundColor: t.background.first,
          appBar: AppBar(title: Text(state.tr('ترفندهای عبور و منابع', 'Techniques & sources'))),
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            section(state.tr('اپراتور شما', 'Your operator'), Icons.cell_tower_rounded, [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (id, fa, en) in operatorsList)
                  ChoiceChip(label: Text(isFa ? fa : en), selected: state.operator == id,
                    onSelected: (_) => state.setOperator(id)),
              ]),
              const SizedBox(height: 6),
              Text(state.tr('پیشنهادها بر اساس اپراتور فیلتر می‌شوند؛ مسابقهٔ اتصال در نهایت بهترین را نگه می‌دارد.',
                'Presets are filtered by operator; the connection race keeps whatever really works.'),
                style: TextStyle(color: t.muted, fontSize: 12)),
            ]),
            section(state.tr('هوش اتصال', 'Connection intelligence'), Icons.auto_awesome_rounded, [
              SwitchListTile(contentPadding: EdgeInsets.zero, value: state.autoBest, onChanged: state.setAutoBest,
                title: Text(state.tr('اتصال خودکار به سریع‌ترین', 'Auto-connect to the fastest')),
                subtitle: Text(state.tr('تا ۴ مسیر هم‌زمان؛ اولین پاسخ واقعی برنده است و بعد از اتصال، بی‌وقفه مسیر بهتر جایگزین می‌شود.',
                  'Races up to 4 paths; after connecting, better paths replace the current one without dropping.'))),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: state.cleanIp, onChanged: state.setCleanIp,
                title: Text(state.tr('تقویت آی‌پی تمیز Cloudflare', 'Cloudflare clean-IP booster')),
                subtitle: Text(state.tr('برای کانفیگ‌های CDN (ورکر/پیجز) لبه‌هایی مثل 188.114.99.0 را با همان SNI مسابقه می‌دهد.',
                  'For CDN configs (workers/pages) also races edges like 188.114.99.0 with the same SNI.'))),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: state.scout, onChanged: state.setScout,
                title: Text(state.tr('دیده‌بان هوشمند', 'Smart scout')),
                subtitle: Text(state.tr('هنگام باز بودن برنامه، چند کانفیگ ناشناخته را با تونل واقعی می‌سنجد و کشور خروجی را ثبت می‌کند.',
                  'While open, quietly measures unknown configs through a real tunnel and records the exit country.'))),
            ]),
            section('MASQUE-h2 · SNI Spoofing', Icons.masks_rounded, [
              Text(state.tr('WARP روی HTTP/2 با SNI یک سایت مجاز (مثلاً chatgpt.com برای ایرانسل و grok.com برای همراه اول).',
                'WARP over HTTP/2 with a whitelisted SNI (e.g. chatgpt.com on Irancell, grok.com on MCI).'),
                style: TextStyle(color: t.muted, fontSize: 12)),
              for (final p in presets.where((p) => p.group == 'masque')) preset(p),
              Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
                onPressed: () => state.addPresetGroup('masque'), icon: const Icon(Icons.playlist_add_rounded),
                label: Text(state.tr('افزودن همه برای مسابقه', 'Add all to the race')))),
            ]),
            section('Serverless-for-Iran', Icons.cloud_off_rounded, [
              for (final p in presets.where((p) => p.group == 'serverless')) preset(p),
            ]),
            section(state.tr('WARP و زنجیره‌ها', 'WARP & chains'), Icons.link_rounded, [
              for (final p in presets.where((p) => p.group == 'warp')) preset(p),
              const Divider(),
              ListTile(contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bolt_rounded),
                title: Text(state.tr('زنجیرهٔ WARP روی اتصال فعلی', 'WARP chain on the current connection')),
                subtitle: Text(active == null ? state.tr('ابتدا به یک کانفیگ وصل شوید', 'Connect to a config first')
                    : state.tr('WARP از داخل «${active.name}» شماره‌گیری می‌شود', 'WARP is dialed through “${active.name}”')),
                trailing: FilledButton.tonal(onPressed: active == null || state.busy ? null : () => state.addWarpChain(active),
                  child: Text(state.tr('بساز و وصل شو', 'Build & connect')))),
              if (wireguards.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(state.tr('WireGuard (مثل Proton VPN رایگان) از روی WARP:', 'WireGuard (e.g. free Proton VPN) over WARP:'),
                  style: TextStyle(color: t.muted, fontSize: 12)),
                for (final w in wireguards.take(12)) SwitchListTile(contentPadding: EdgeInsets.zero,
                  title: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  value: w.advanced['chainVia'] == warpHopLink,
                  onChanged: state.status.isActive ? null : (v) => state.setChainViaWarp(w, v)),
              ] else Text(state.tr('فایل .conf پروتون (یا هر WireGuard) را از «پروفایل‌ها ← وارد کردن» اضافه کنید.',
                  'Import a Proton (or any WireGuard) .conf from Profiles → Import.'),
                style: TextStyle(color: t.muted, fontSize: 12)),
            ]),
            section(state.tr('منابع کانفیگ', 'Config sources'), Icons.rss_feed_rounded, [
              Text(state.tr('فقط چند منبع پرکیفیت به‌طور پیش‌فرض روشن است تا مصرف حافظه و باتری کم بماند.',
                'Only a few high-signal sources are on by default to keep memory and battery low.'),
                style: TextStyle(color: t.muted, fontSize: 12)),
              for (final e in groups.entries) ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(state.tr('${e.value.where((c) => state.isSubscribed(c.url)).length} از ${e.value.length} روشن',
                  '${e.value.where((c) => state.isSubscribed(c.url)).length} of ${e.value.length} on')),
                children: [for (final c in e.value) SwitchListTile(dense: true, contentPadding: EdgeInsets.zero,
                  title: Text(c.name), value: state.isSubscribed(c.url),
                  secondary: state.subscriptions.any((s) => s.url == c.url && state.refreshing.contains(s.id))
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  onChanged: (v) => state.toggleCatalog(c, v))],
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(onPressed: () => state.refreshDueSubscriptions(force: true),
                icon: const Icon(Icons.sync_rounded), label: Text(state.tr('به‌روزرسانی همه', 'Refresh all'))),
            ]),
            Text(state.tr('MITM-DomainFronting عمداً اضافه نشده: نیاز به نصب گواهی ریشهٔ ساختگی دارد که امنیت کل دستگاه را ضعیف می‌کند.',
              'MITM-DomainFronting is intentionally not included: it requires installing a forged root CA, weakening the whole device.'),
              style: TextStyle(color: t.muted, fontSize: 11)),
          ]),
        ),
      );
    });
  }
}
