import 'package:flutter/material.dart';

import '../app_state.dart';
import '../widgets/ambient.dart';

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final t = state.theme;
      final result = state.privacyResult;
      final tunneled = result?['tunneled'] == true;
      return Scaffold(
        backgroundColor: t.background.first,
        appBar: AppBar(title: Text(state.tr('آزمایشگاه حریم خصوصی', 'Privacy lab'))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.policy_outlined, color: t.secondary, size: 34),
            const SizedBox(height: 12),
            Text(state.tr('محدوده آزمون، شفاف و واقعی', 'An honest, scoped check'),
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(state.tr(
              'این آزمون یک درخواست HTTPS را از SOCKS هسته می‌فرستد و IP خروجی آن را نشان می‌دهد. آزمون جامع نشت DNS سیستم، مرورگر، WebRTC یا همه برنامه‌ها نیست. سرویس تشخیص IP، آدرس خروجی شما را می‌بیند.',
              'This sends one HTTPS request through the core SOCKS proxy and reports its exit IP. It is not a full OS DNS, browser, WebRTC or all-app leak test. The IP-check endpoint sees your exit address.'),
              style: TextStyle(color: t.muted, height: 1.7)),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: !state.status.isConnected || state.checkingPrivacy ? null : state.checkPrivacy,
              icon: const Icon(Icons.science_outlined),
              label: Text(state.tr('آزمون خروجی پراکسی', 'Check proxy exit'))),
            if (!state.status.isConnected)
              Text(state.tr('ابتدا متصل شوید.', 'Connect first.'), style: TextStyle(color: t.accent)),
            if (state.checkingPrivacy) const Padding(
              padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          ])),
          const SizedBox(height: 14),
          if (result != null) GlassCard(theme: t, child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(tunneled ? Icons.check_circle_outline_rounded : Icons.warning_amber_rounded,
                  color: tunneled ? t.secondary : t.accent),
                const SizedBox(width: 8),
                Expanded(child: Text(tunneled
                  ? state.tr('درخواست آزمون از تونل عبور کرد', 'Test request traversed the tunnel')
                  : state.tr('خروجی تونل تأیید نشد', 'Tunnel exit not verified'),
                  style: const TextStyle(fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 12),
              SelectableText('${state.tr('IP خروجی', 'Exit IP')}: ${result['exitIp'] ?? '—'}',
                textDirection: TextDirection.ltr),
              const Divider(height: 24),
              for (final key in ['dns', 'osWide', 'ipv6Guard', 'stunGuard', 'error'])
                if (result[key] != null)
                  Padding(padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText('$key: ${result[key]}',
                      textDirection: TextDirection.ltr, style: TextStyle(color: t.muted, fontSize: 12))),
              Text(state.tr('گزارش سیاست‌ها، به‌تنهایی اثبات اجرای سراسری نیست.',
                'Reported policy flags alone do not prove OS-wide enforcement.'),
                style: TextStyle(color: t.accent, fontSize: 12)),
            ],
          )),
          const SizedBox(height: 14),
          GlassCard(theme: t, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(state.tr('چک‌لیست دستگاه', 'Device checklist'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 10),
            Text(state.bridge.supportsVpn ? state.tr(
              'اندروید: در تنظیمات VPN سهرابی، «VPN همیشه روشن» و «مسدودسازی اتصال بدون VPN» را بررسی کنید. UID خود برنامه برای اتصال بالادستی مستثناست؛ سازگاری lockdown به دستگاه وابسته است. برنامه‌های مستثنا و IPv6 را جداگانه بررسی کنید.',
              'Android: review Always-on VPN and Block connections without VPN in Sohrabi VPN settings. The app UID is excluded for upstream sockets; lockdown compatibility depends on the device. Check excluded apps and IPv6 separately.') : state.tr(
              'ویندوز: پراکسی سیستم فقط برنامه‌های سازگار را پوشش می‌دهد. برای حفاظت گسترده‌تر، اسکریپت فایروال اختیاری با دسترسی مدیر را بررسی کنید؛ فعال‌کردن گزینه داخل پروفایل به‌تنهایی کافی نیست. این نسخه ادعای Windows TUN ندارد.',
              'Windows: system proxy covers only apps that honor it. Review the optional administrator firewall scripts for wider protection; a profile toggle alone is not sufficient. This build does not claim Windows TUN support.'),
              style: TextStyle(color: t.muted, height: 1.7)),
            if (state.bridge.supportsVpn) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: () async {
                try { await state.bridge.openVpnSettings(); }
                catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                }
              }, icon: const Icon(Icons.settings_ethernet_rounded),
                label: Text(state.tr('تنظیمات VPN دستگاه', 'Device VPN settings'))),
            ],
          ])),
        ]),
      );
    },
  );
}
