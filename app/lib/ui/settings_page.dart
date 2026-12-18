import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/bridge.dart';
import '../theme/themes.dart';
import '../widgets/ambient.dart';
import 'privacy_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final t = state.theme;
    final bridge = state.bridge;

    Widget card(String title, IconData icon, List<Widget> children) => Padding(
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      children: [
        Text(s.t('settings'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        card(s.t('theme'), Icons.palette_rounded, [
          SizedBox(
            height: 132,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: sohrabiThemes.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => _ThemeSwatch(
                theme: sohrabiThemes[i],
                selected: sohrabiThemes[i].id == state.themeId,
                label: s.isFa ? sohrabiThemes[i].nameFa : sohrabiThemes[i].nameEn,
                onTap: () => state.setTheme(sohrabiThemes[i].id),
              ),
            ),
          ),
        ]),
        card(s.t('language'), Icons.translate_rounded, [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'fa', label: Text('فارسی')),
              ButtonSegment(value: 'en', label: Text('English')),
            ],
            selected: {state.lang},
            onSelectionChanged: (v) => state.setLang(v.first),
          ),
        ]),
        card(s.t('mode'), Icons.alt_route_rounded, [
          if (bridge.supportsVpn)
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'vpn', label: Text(s.t('modeVpn')), icon: const Icon(Icons.vpn_lock_rounded)),
                ButtonSegment(value: 'proxy', label: Text(s.t('modeProxy')), icon: const Icon(Icons.lan_rounded)),
              ],
              selected: {state.mode},
              onSelectionChanged: state.status.isActive ? null : (v) => state.setMode(v.first),
            )
          else if (bridge.supportsSystemProxy) ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, icon: const Icon(Icons.computer_rounded),
                  label: Text(state.tr('پروکسی سیستم', 'System proxy'))),
                ButtonSegment(value: false, icon: const Icon(Icons.lan_rounded),
                  label: Text(state.tr('فقط پروکسی محلی', 'Local proxy only'))),
              ],
              selected: {state.systemProxy},
              onSelectionChanged: state.status.isActive ? null : (v) => state.setSystemProxy(v.first),
            ),
            const SizedBox(height: 8),
            Text(state.systemProxy
                ? state.tr('ویندوز خودکار روی تونل تنظیم می‌شود (مرورگرها و بیشتر برنامه‌ها). با قطع اتصال، تنظیم قبلی برمی‌گردد.',
                    'Windows is pointed at the tunnel automatically (browsers and most apps). Your previous setting returns on disconnect.')
                : state.tr('هیچ تنظیمی در ویندوز عوض نمی‌شود؛ آدرس SOCKS/HTTP روی صفحهٔ اصلی نمایش داده می‌شود تا دستی استفاده کنید.',
                    'Nothing in Windows changes; the SOCKS/HTTP addresses appear on the home screen for manual use.'),
              style: TextStyle(color: t.muted, fontSize: 12)),
          ] else
            Text(s.t('modeProxy'), style: TextStyle(color: t.muted)),
          if (bridge.supportsVpn) ...[
            const SizedBox(height: 8),
            Text(state.mode == 'vpn'
                ? state.tr('تونل کامل: همهٔ ترافیک گوشی از تونل عبور می‌کند (به‌جز برنامه‌های مستثنا).',
                    'Full tunnel: all device traffic goes through the tunnel (except excluded apps).')
                : state.tr('فقط پروکسی: چیزی در گوشی تغییر نمی‌کند؛ برنامه‌ها را دستی روی آدرس نمایش‌داده‌شده بگذارید.',
                    'Proxy only: nothing on the phone changes; point apps at the address shown on the home screen.'),
              style: TextStyle(color: t.muted, fontSize: 12)),
          ],
        ]),
        card(state.tr('پورت SOCKS محلی', 'Local SOCKS port'), Icons.settings_ethernet_rounded, [
          _PortField(state: state),
        ]),
        if (bridge.supportsSplitTunnel)
          card(s.t('splitTunnel'), Icons.call_split_rounded, [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'off', label: Text(s.t('splitOff'))),
                ButtonSegment(value: 'include', label: Text(s.t('splitInclude'))),
                ButtonSegment(value: 'exclude', label: Text(s.t('splitExclude'))),
              ],
              selected: {state.splitMode},
              onSelectionChanged: (v) => state.setSplit(v.first, state.splitApps),
            ),
            if (state.splitMode != 'off') ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _chooseApps(context),
                icon: const Icon(Icons.apps_rounded),
                label: Text('${s.t('chooseApps')} (${s.n(state.splitApps.length)})'),
              ),
            ],
          ]),
        card(s.t('settings'), Icons.tune_rounded, [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: state.haptics,
            title: Text(s.t('haptics')),
            onChanged: state.setHaptics,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: state.motion,
            title: Text(s.t('motion')),
            onChanged: state.setMotion,
          ),
        ]),
        card(state.tr('الگوی مصرف', 'Energy & refresh'), Icons.energy_savings_leaf_outlined, [
          SwitchListTile(contentPadding: EdgeInsets.zero, value: state.batterySaver,
            title: Text(state.tr('مدار کم‌مصرف · حداکثر ۱۵ فریم', 'Low-power orbit · at most 15 FPS')),
            subtitle: Text(state.tr('وضوح کمتر سیاه‌چاله و حداکثر ۱۵ فریم؛ کاهش حرکت سیستم همیشه مقدم است.',
              'Lower black-hole resolution and at most 15 FPS; OS reduced motion always wins.')),
            onChanged: state.setBatterySaver),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: state.scout,
            title: Text(state.tr('سنجش پس‌زمینهٔ کانفیگ‌ها (فقط وقتی قطع هستید)', 'Background config scouting (only while disconnected)')),
            subtitle: Text(state.tr('پیش‌فرض خاموش؛ دکمهٔ «کشف کشورها» در صفحهٔ اصلی همین کار را یک‌بار انجام می‌دهد.',
              'Off by default; the "Discover countries" button on Home does it once on demand.')),
            onChanged: state.setScout),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: state.autoRefresh,
            title: Text(state.tr('اشتراک‌ها؛ هر ۶ ساعت در پیش‌زمینه', 'Subscriptions · every 6 hours in foreground')),
            onChanged: state.setAutoRefresh),
          OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PrivacyPage(state: state))),
            icon: const Icon(Icons.policy_outlined),
            label: Text(state.tr('آزمایشگاه حریم خصوصی', 'Privacy lab'))),
        ]),
        card(s.t('about'), Icons.info_outline_rounded, [
          Text(s.t('aboutText'), style: TextStyle(color: t.muted)),
          const SizedBox(height: 6),
          Text('Sohrabi 2.1.2 • core ${state.status.coreVersion}',
              textDirection: TextDirection.ltr, style: TextStyle(color: t.muted, fontSize: 12)),
        ]),
      ],
    );
  }

  Future<void> _chooseApps(BuildContext context) async {
    final s = state.s;
    final apps = await state.bridge.installedApps();
    if (!context.mounted) return;
    final chosen = Set<String>.of(state.splitApps);
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => _AppPicker(apps: apps, initial: chosen, s: s.t),
    );
    if (result != null) state.setSplit(state.splitMode, result);
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.theme, required this.selected, required this.label, required this.onTap});
  final SohrabiTheme theme;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        width: 112,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: theme.background),
          border: Border.all(color: selected ? theme.primary : Colors.white24, width: selected ? 2.4 : 1),
          boxShadow: [if (selected) BoxShadow(color: theme.primary.withValues(alpha: 0.5), blurRadius: 18)],
        ),
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              for (final c in [theme.primary, theme.secondary, theme.accent])
                Container(
                  width: 16,
                  height: 16,
                  margin: const EdgeInsetsDirectional.only(end: 4),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: c),
                ),
            ]),
            const Spacer(),
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [Colors.white, theme.primary, theme.primary.withValues(alpha: 0.1)]),
              ),
            ),
            const SizedBox(height: 8),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.onSurface, fontWeight: FontWeight.w700, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _AppPicker extends StatefulWidget {
  const _AppPicker({required this.apps, required this.initial, required this.s});
  final List<InstalledApp> apps;
  final Set<String> initial;
  final String Function(String) s;

  @override
  State<_AppPicker> createState() => _AppPickerState();
}

class _AppPickerState extends State<_AppPicker> {
  late final Set<String> _sel = Set<String>.of(widget.initial);
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = widget.apps
        .where((a) => q.isEmpty || a.label.toLowerCase().contains(q) || a.package.contains(q))
        .toList();
    return AlertDialog(
      title: Text(widget.s('chooseApps')),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(children: [
          TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: widget.s('search'), isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final a = list[i];
                return CheckboxListTile(
                  dense: true,
                  value: _sel.contains(a.package),
                  title: Text(a.label),
                  subtitle: Text(a.package, style: const TextStyle(fontSize: 11)),
                  onChanged: (v) => setState(() => v == true ? _sel.add(a.package) : _sel.remove(a.package)),
                );
              },
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.s('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context, _sel), child: Text(widget.s('save'))),
      ],
    );
  }
}


class _PortField extends StatefulWidget {
  const _PortField({required this.state});
  final AppState state;
  @override
  State<_PortField> createState() => _PortFieldState();
}

class _PortFieldState extends State<_PortField> {
  late final TextEditingController _c = TextEditingController(text: '${widget.state.socksPort}');
  String? _error;

  void _apply() {
    final err = widget.state.setSocksPort(_c.text);
    setState(() => _error = err);
    if (err == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(widget.state.tr('ذخیره شد؛ اتصال بعدی روی این پورت است', 'Saved; the next connection uses this port')),
        behavior: SnackBarBehavior.floating));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final locked = st.status.isActive || st.busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: TextField(
          controller: _c, enabled: !locked, keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(isDense: true, errorText: _error, prefixText: '127.0.0.1:',
            helperText: st.tr('HTTP روی پورت بعدی (+۱) باز میشود', 'HTTP bridge uses the next port (+1)')),
          onSubmitted: (_) => _apply())),
        const SizedBox(width: 10),
        FilledButton(onPressed: locked ? null : _apply, child: Text(st.tr('ذخیره', 'Save'))),
      ]),
      if (locked) Padding(padding: const EdgeInsets.only(top: 6),
        child: Text(st.tr('برای تغییر، اتصال را قطع کنید.', 'Disconnect to change it.'),
          style: TextStyle(color: st.theme.muted, fontSize: 12))),
    ]);
  }
}
