import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_state.dart';
import '../models/profile.dart';
import '../widgets/ambient.dart';
import 'profile_editor.dart';
import 'qr_import_page.dart';

class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key, required this.state});
  final AppState state;
  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}
class _ProfilesPageState extends State<ProfilesPage> {
  String _query = '';
  String _kind = 'all';
  bool _favorites = false;
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final t = state.theme;
    final kinds = state.profiles.map((p) => p.protocol).toSet().toList()..sort();
    final list = state.profiles.where((p) =>
      (_kind == 'all' || p.protocol == _kind) &&
      (!_favorites || state.favorites.contains(p.id)) &&
      ('${p.name} ${p.protocol} ${p.domains.join(' ')}'.toLowerCase().contains(_query.toLowerCase()))).toList()
      ..sort((a, b) => (state.favorites.contains(b.id) ? 1 : 0)
        .compareTo(state.favorites.contains(a.id) ? 1 : 0));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 130),
      children: [
        Row(children: [
          Expanded(child: Text(s.t('profiles'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900))),
          IconButton(tooltip: state.tr('سنجش همه', 'Probe all'),
            onPressed: state.pinging.isEmpty ? state.pingAll : null,
            icon: const Icon(Icons.speed_rounded)),
          IconButton(tooltip: state.tr('تازه‌سازی قابلیت‌ها', 'Refresh capabilities'),
            onPressed: state.refreshCapabilities, icon: const Icon(Icons.refresh_rounded)),
        ]),
        Text(state.tr('مدار خود را پیدا کنید', 'Find your orbit'),
          style: TextStyle(color: t.muted)),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: state.importing ? null : () => _import(context),
            icon: const Icon(Icons.add_link_rounded), label: Text(s.t('import'))),
          OutlinedButton.icon(onPressed: () => _subscription(context),
            icon: const Icon(Icons.rss_feed_rounded),
            label: Text(state.tr('اشتراک HTTPS', 'HTTPS subscription'))),
          OutlinedButton.icon(onPressed: () => _edit(context, Profile.blank()),
            icon: const Icon(Icons.add_rounded), label: Text('DNS ${s.t('addProfile')}')),
        ]),
        if (state.importing) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        const SizedBox(height: 16),
        TextField(onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded),
            hintText: s.t('search'))),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          FilterChip(selected: _favorites, label: Text(state.tr('ستاره‌دار', 'Starred')),
            avatar: const Icon(Icons.star_rounded, size: 16),
            onSelected: (v) => setState(() => _favorites = v)),
          for (final kind in ['all', ...kinds])
            ChoiceChip(label: Text(kind == 'all' ? state.tr('همه', 'All') : kind.toUpperCase()),
              selected: _kind == kind, onSelected: (_) => setState(() => _kind = kind)),
        ]),
        const SizedBox(height: 12),
        if (!state.capabilitiesLoaded)
          Padding(padding: const EdgeInsets.only(bottom: 12),
            child: Text(state.tr('قابلیت هسته هنوز تأیید نشده؛ موتورهای اختیاری قابل اتصال نیستند.',
              'Core capabilities are not confirmed; optional engines cannot connect.'),
              style: TextStyle(color: t.accent))),
        if (list.isEmpty)
          GlassCard(theme: t, child: Column(children: [
            Icon(Icons.travel_explore_rounded, size: 40, color: t.secondary),
            const SizedBox(height: 8), Text(s.t('empty')),
            const SizedBox(height: 6),
            Text(state.tr('یک لینک وارد کنید یا فیلترها را تغییر دهید.',
              'Import a link or adjust your filters.'), style: TextStyle(color: t.muted)),
          ])),
        for (final p in list) ...[
          _ProfileTile(state: state, profile: p), const SizedBox(height: 12),
        ],
        if (state.subscriptions.isNotEmpty) ...[
          const Divider(height: 28),
          Text(state.tr('رصدخانه اشتراک‌ها', 'Subscription observatory'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 8),
          Text(state.tr('تازه‌سازی خودکار هر ۶ ساعت در پیش‌زمینه؛ لینک محرمانه در فهرست نشان داده نمی‌شود.',
            'Auto-refresh every 6 hours while foregrounded. Private URL paths stay hidden.'),
            style: TextStyle(color: t.muted, fontSize: 12)),
          for (final sub in state.subscriptions)
            Padding(padding: const EdgeInsets.only(top: 10), child: GlassCard(
              theme: t,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.satellite_alt_rounded, size: 22),
                  const SizedBox(width: 10),
                  Expanded(child: Text(Uri.tryParse(sub.url)?.host ?? 'HTTPS',
                    overflow: TextOverflow.ellipsis)),
                  IconButton(tooltip: state.tr('تازه‌سازی', 'Refresh'),
                    onPressed: state.refreshing.contains(sub.id) ? null : () => state.refreshSubscription(sub),
                    icon: const Icon(Icons.sync_rounded)),
                  IconButton(tooltip: state.tr('حذف اشتراک؛ حفظ پروفایل‌ها', 'Remove source; keep profiles'),
                    onPressed: () => state.removeSubscription(sub.id),
                    icon: const Icon(Icons.link_off_rounded)),
                ]),
                if (state.refreshing.contains(sub.id)) const LinearProgressIndicator(),
                Text(sub.refreshedAt == null ? state.tr('هنوز تازه نشده', 'Not refreshed') :
                  '${state.tr('آخرین بررسی', 'Last checked')}: ${sub.refreshedAt!.toLocal().toString().split('.').first}',
                  style: TextStyle(color: t.muted, fontSize: 11)),
                if (sub.lastError.isNotEmpty)
                  Text(state.tr('ناموفق؛ پروفایل‌های قبلی حفظ شدند.', 'Failed; previous profiles preserved.'),
                    style: TextStyle(color: t.accent, fontSize: 12)),
              ]),
            )),
        ],
      ],
    );
  }

  Future<void> _edit(BuildContext context, Profile p) async {
    final result = await Navigator.of(context).push<Profile>(
      MaterialPageRoute(builder: (_) => ProfileEditor(state: state, initial: p.copy())));
    if (result != null) state.upsertProfile(result);
  }
  Future<void> _subscription(BuildContext context) async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(state.tr('افزودن اشتراک', 'Add subscription')),
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(state.tr('فقط HTTPS عمومی؛ حداکثر ۲ مگابایت. محتوای لینک در هسته پردازش می‌شود.',
          'Public HTTPS only; 2 MiB maximum. Links are parsed by the core.')),
        const SizedBox(height: 12),
        TextField(controller: controller, textDirection: TextDirection.ltr,
          keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'https://…')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(state.s.t('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(state.s.t('import'))),
      ],
    ));
    final text = controller.text;
    controller.dispose();
    if (ok == true) await state.addSubscription(text);
  }
  Future<void> _import(BuildContext context) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text(state.s.t('import')),
      content: SizedBox(width: 480, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: controller, minLines: 3, maxLines: 7,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(hintText: state.tr('لینک، JSON، TOML یا اشتراک base64',
            'Links, JSON, TOML or base64 subscription'))),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          TextButton.icon(icon: const Icon(Icons.content_paste_rounded),
            label: Text(state.tr('از کلیپ‌بورد', 'Paste clipboard')),
            onPressed: () async {
              final clip = await Clipboard.getData(Clipboard.kTextPlain);
              if (ctx.mounted) controller.text = clip?.text ?? '';
            }),
          if (Platform.isAndroid)
            TextButton.icon(icon: const Icon(Icons.qr_code_scanner_rounded),
              label: Text(state.tr('اسکن QR', 'Scan QR')),
              onPressed: () async {
                final code = await Navigator.of(ctx).push<String>(MaterialPageRoute(
                  builder: (_) => QrImportPage(title: state.tr('اسکن لینک', 'Scan link'))));
                if (code != null && ctx.mounted) controller.text = code;
              }),
        ]),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(state.s.t('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(state.s.t('import'))),
      ],
    ));
    controller.dispose();
    if (text != null) await state.importText(text);
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({required this.state, required this.profile});
  final AppState state;
  final Profile profile;
  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final t = state.theme;
    final selected = state.selected?.id == profile.id;
    final available = state.available(profile);
    final connected = state.status.isActive && state.status.profileId == profile.id;
    final health = state.health[profile.id];
    final metadata = profile.isDns ? profile.domains.join(', ') :
      (Uri.tryParse(profile.shareLink)?.host ?? '');
    return Semantics(
      selected: selected,
      onTapHint: state.tr('برای انتخاب یک‌بار و برای اتصال دوبار ضربه بزنید.',
          'Single tap to select; double-tap to connect.'),
      child: GlassCard(
      theme: t, glow: selected ? t.primary : null,
      onTap: available && !state.status.isActive && !state.busy
          ? () => state.select(profile.id) : null,
      onDoubleTap: available && !state.busy
          ? () => state.connect(only: profile) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 42, height: 42, decoration: BoxDecoration(shape: BoxShape.circle,
            gradient: RadialGradient(center: const Alignment(-0.4, -0.4),
              colors: [Color.lerp(t.primary, Colors.white, 0.6)!, t.primary.withValues(alpha: 0.6), t.background.last]),
            border: Border.all(color: selected ? t.accent : t.glassBorder)),
            child: Icon(connected ? Icons.shield_rounded : available ? Icons.public_rounded : Icons.lock_outline_rounded,
              size: 20, color: Colors.white)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(profile.name, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (metadata.isNotEmpty) Text(metadata, maxLines: 1, overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr, style: TextStyle(color: t.muted, fontSize: 11)),
          ])),
          IconButton(tooltip: state.tr('ستاره‌دار', 'Star profile'),
            icon: Icon(state.favorites.contains(profile.id) ? Icons.star_rounded : Icons.star_border_rounded,
              color: t.accent), onPressed: () => state.toggleFavorite(profile.id)),
          PopupMenuButton<String>(tooltip: state.tr('عملیات پروفایل', 'Profile actions'),
            onSelected: (v) => _action(context, v),
            itemBuilder: (_) => [
              for (final item in <(String, IconData, String)>[
                ('edit', Icons.edit_rounded, s.t('edit')),
                ('share', Icons.qr_code_rounded, s.t('share')),
                ('copy', Icons.link_rounded, s.t('copyLink')),
                ('dup', Icons.copy_all_rounded, s.t('duplicate')),
                if (!state.status.isActive && !state.busy)
                  ('del', Icons.delete_outline_rounded, s.t('delete')),
              ]) PopupMenuItem(value: item.$1, child: Row(children: [
                Icon(item.$2, size: 18), const SizedBox(width: 10), Text(item.$3)])),
            ]),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _Pill(t.primary, profile.protocol.toUpperCase()),
          _Pill(t.secondary, profile.routing.toUpperCase()),
          if (profile.isDns) _Pill(t.muted, '${s.n(profile.resolverCount)} ${s.t('resolvers')}'),
          if (connected) _Pill(t.accent, s.t('active')),
          ActionChip(
            avatar: state.pinging.contains(profile.id)
              ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.5))
              : const Icon(Icons.speed_rounded, size: 16),
            label: Text(health?.delayMs == null ? state.tr('سنجش تأخیر', 'Probe delay') : '${s.n(health!.delayMs!)} ms'),
            onPressed: available && !state.pinging.contains(profile.id) ? () => state.ping(profile) : null,
          ),
        ]),
        if (health?.ewmaMs != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(
            'EWMA ${health!.ewmaMs!.round()} ms · ${state.tr('نوسان', 'jitter')} ${health.jitterMs.round()} ms · '
            '${health.measuredAt?.toLocal().toString().split('.').first ?? ''}',
            style: TextStyle(color: t.muted, fontSize: 11))),
        if (!available)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(
            state.tr('ذخیره شده؛ موتور ${profile.protocol} در این نسخه در دسترس نیست.',
              'Stored; ${profile.protocol} engine is unavailable in this build.'),
            style: TextStyle(color: t.accent, fontSize: 12))),
        if (available && !connected)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.touch_app_rounded, size: 14, color: t.accent.withValues(alpha: 0.9)),
              const SizedBox(width: 5),
              Text(state.tr('دوبار ضربه برای اتصال مستقیم', 'Double-tap to connect'),
                style: TextStyle(color: t.muted, fontSize: 10, fontWeight: FontWeight.w600)),
            ]),
          ),
      ]),
    ));
  }
  Future<void> _action(BuildContext context, String action) async {
    switch (action) {
      case 'edit':
        final p = await Navigator.of(context).push<Profile>(MaterialPageRoute(
          builder: (_) => ProfileEditor(state: state, initial: profile.copy())));
        if (p != null) state.upsertProfile(p);
      case 'share':
        await showDialog<void>(context: context, builder: (_) => _QrDialog(state: state, profile: profile));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: profile.toLink()));
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(state.s.t('copied'))));
      case 'dup':
        state.duplicateProfile(profile);
      case 'del':
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(state.s.t('confirmDelete')), content: Text(profile.name),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(state.s.t('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(state.s.t('delete'))),
          ],
        ));
        if (ok == true) {
          state.deleteProfile(profile.id);
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(profile.name), action: SnackBarAction(
              label: state.tr('بازگردانی', 'Undo'), onPressed: state.undoDelete)));
        }
    }
  }
}
class _Pill extends StatelessWidget {
  const _Pill(this.color, this.text);
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withValues(alpha: 0.25))),
    child: Text(text, style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700)));
}

class _QrDialog extends StatelessWidget {
  const _QrDialog({required this.state, required this.profile});
  final AppState state;
  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final t = state.theme;
    final link = profile.toLink();
    return Dialog(
      backgroundColor: Colors.transparent,
      child: GlassCard(
        theme: t,
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(profile.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [BoxShadow(color: t.primary.withValues(alpha: 0.45), blurRadius: 30)],
              ),
              child: QrImageView(
                data: link,
                version: QrVersions.auto,
                size: 200,
                backgroundColor: Colors.white,
                eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.circle, color: t.background.last),
                dataModuleStyle: QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: t.background.last),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(s.t('copyLink')),
            ),
          ],
        ),
      ),
    );
  }
}
