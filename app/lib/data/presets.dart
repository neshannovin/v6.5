import 'dart:convert';

/// One-tap anti-censorship techniques. Every preset is an ordinary profile:
/// the fast race and the background optimizer keep whichever really works on
/// the current network, so trying several costs nothing when one succeeds.
class TechniquePreset {
  const TechniquePreset({required this.id, required this.group, required this.titleFa,
    required this.titleEn, required this.descFa, required this.descEn, required this.link,
    this.operators = const {}, this.needs = ''});
  final String id;
  final String group; // masque | serverless | warp
  final String titleFa;
  final String titleEn;
  final String descFa;
  final String descEn;
  final String link;
  /// Empty = all operators. Values: irancell, mci, rightel, other.
  final Set<String> operators;
  /// Capability key the core must report (aether, serverless, warp).
  final String needs;
}

const operatorsList = <(String, String, String)>[
  ('auto', 'خودکار', 'Auto'),
  ('irancell', 'ایرانسل', 'Irancell'),
  ('mci', 'همراه اول', 'MCI'),
  ('rightel', 'رایتل', 'Rightel'),
  ('other', 'ثابت / سایر', 'Fixed / other'),
];

String _masque(String sni, String peer, String name, {bool psiphon = false}) =>
    'aether://$peer?protocol=masque&transport=h2&sni=$sni&scan=balanced&ip=v4&fingerprint=chrome'
    '&psiphon=${psiphon ? 'chain' : 'off'}&psiphon_mode=auto&psiphon_bundled=0#${Uri.encodeComponent(name)}';

final techniquePresets = <TechniquePreset>[
  TechniquePreset(id: 'masque-irancell', group: 'masque', needs: 'aether', operators: {'irancell'},
    titleFa: 'MASQUE-h2 · ایرانسل · chatgpt.com', titleEn: 'MASQUE-h2 · Irancell · chatgpt.com',
    descFa: 'WARP روی HTTP/2 با SNI فریبنده chatgpt.com و آدرس 188.114.99.0',
    descEn: 'WARP over HTTP/2, decoy SNI chatgpt.com, address 188.114.99.0',
    link: _masque('chatgpt.com', '188.114.99.0:443', 'MASQUE-h2 Irancell chatgpt.com')),
  TechniquePreset(id: 'masque-mci', group: 'masque', needs: 'aether', operators: {'mci'},
    titleFa: 'MASQUE-h2 · همراه اول · grok.com', titleEn: 'MASQUE-h2 · MCI · grok.com',
    descFa: 'WARP روی HTTP/2 با SNI فریبنده grok.com', descEn: 'WARP over HTTP/2, decoy SNI grok.com',
    link: _masque('grok.com', '188.114.99.0:443', 'MASQUE-h2 MCI grok.com')),
  TechniquePreset(id: 'masque-irancell-b', group: 'masque', needs: 'aether', operators: {'irancell'},
    titleFa: 'MASQUE-h2 · ایرانسل · 188.114.98.0', titleEn: 'MASQUE-h2 · Irancell · 188.114.98.0',
    descFa: 'همان روش با لبهٔ دیگر Cloudflare', descEn: 'Same technique, another Cloudflare edge',
    link: _masque('chatgpt.com', '188.114.98.0:443', 'MASQUE-h2 Irancell edge-B')),
  TechniquePreset(id: 'masque-mci-b', group: 'masque', needs: 'aether', operators: {'mci'},
    titleFa: 'MASQUE-h2 · همراه اول · 188.114.98.0', titleEn: 'MASQUE-h2 · MCI · 188.114.98.0',
    descFa: 'همان روش با لبهٔ دیگر Cloudflare', descEn: 'Same technique, another Cloudflare edge',
    link: _masque('grok.com', '188.114.98.0:443', 'MASQUE-h2 MCI edge-B')),
  TechniquePreset(id: 'masque-chess', group: 'masque', needs: 'aether',
    titleFa: 'MASQUE-h2 · www.chess.com', titleEn: 'MASQUE-h2 · www.chess.com',
    descFa: 'SNI پیش‌فرض Aether؛ مناسب اینترنت ثابت', descEn: 'Aether default SNI; good on fixed lines',
    link: _masque('www.chess.com', '188.114.99.0:443', 'MASQUE-h2 chess.com')),
  TechniquePreset(id: 'masque-canva', group: 'masque', needs: 'aether',
    titleFa: 'MASQUE-h2 · www.canva.com (آزمایشی)', titleEn: 'MASQUE-h2 · www.canva.com (experimental)',
    descFa: 'دکوی آزمایشی؛ مسابقهٔ خودکار درستی آن را می‌سنجد', descEn: 'Experimental decoy; the race decides',
    link: _masque('www.canva.com', '188.114.97.7:443', 'MASQUE-h2 canva.com')),
  TechniquePreset(id: 'masque-psiphon', group: 'masque', needs: 'psiphon',
    titleFa: 'MASQUE-h2 + Psiphon (سخت‌ترین شبکه‌ها)', titleEn: 'MASQUE-h2 + Psiphon (hardest networks)',
    descFa: 'کندتر اما مقاوم؛ وقتی همه چیز بسته است', descEn: 'Slower but resilient; when everything is blocked',
    link: _masque('chatgpt.com', '188.114.99.0:443', 'MASQUE-h2 + Psiphon', psiphon: true)),
  const TechniquePreset(id: 'serverless-a', group: 'serverless', needs: 'serverless',
    titleFa: 'Serverless-for-Iran · Frag A', titleEn: 'Serverless-for-Iran · Frag A',
    descFa: 'بدون سرور: تکه‌تکه کردن کامل TLS + نویز UDP. آی‌پی شما را پنهان نمی‌کند.',
    descEn: 'No server: full TLS fragmentation + UDP noise. Does not hide your IP.',
    link: 'serverless://?mode=fragA&dns=doh&noise=on#Serverless%20Frag-A'),
  const TechniquePreset(id: 'serverless-b', group: 'serverless', needs: 'serverless',
    titleFa: 'Serverless-for-Iran · Frag B', titleEn: 'Serverless-for-Iran · Frag B',
    descFa: 'زنجیرهٔ skip-fragment؛ برای شبکه‌هایی که Frag A را می‌بندند',
    descEn: 'skip-fragment chain for networks that block Frag A',
    link: 'serverless://?mode=fragB&dns=doh-google&noise=on#Serverless%20Frag-B'),
  const TechniquePreset(id: 'serverless-tls', group: 'serverless', needs: 'serverless',
    titleFa: 'Serverless · TLS-Hello', titleEn: 'Serverless · TLS-Hello',
    descFa: 'سبک‌ترین حالت؛ فقط ClientHello تکه می‌شود', descEn: 'Lightest mode; only ClientHello is split',
    link: 'serverless://?mode=tls&dns=doh&noise=on#Serverless%20TLS-Hello'),
  const TechniquePreset(id: 'warp-2408', group: 'warp', needs: 'warp',
    titleFa: 'WARP عمومی · 2408', titleEn: 'Public WARP · 2408',
    descFa: 'ثبت خودکار حساب رایگان Cloudflare WARP', descEn: 'Auto-registers a free Cloudflare WARP device',
    link: 'warp://162.159.192.1:2408?mtu=1280#WARP%202408'),
  const TechniquePreset(id: 'warp-500', group: 'warp', needs: 'warp',
    titleFa: 'WARP عمومی · 500', titleEn: 'Public WARP · 500',
    descFa: 'درگاه جایگزین WARP', descEn: 'Alternative WARP port',
    link: 'warp://162.159.192.1:500?mtu=1280#WARP%20500'),
  const TechniquePreset(id: 'warp-1701', group: 'warp', needs: 'warp',
    titleFa: 'WARP عمومی · 1701', titleEn: 'Public WARP · 1701',
    descFa: 'درگاه جایگزین WARP', descEn: 'Alternative WARP port',
    link: 'warp://162.159.195.1:1701?mtu=1280#WARP%201701'),
  const TechniquePreset(id: 'warp-4500', group: 'warp', needs: 'warp',
    titleFa: 'WARP عمومی · 4500', titleEn: 'Public WARP · 4500',
    descFa: 'درگاه جایگزین WARP', descEn: 'Alternative WARP port',
    link: 'warp://162.159.192.1:4500?mtu=1280#WARP%204500'),
];

/// WARP dialed *through* an existing profile: Cloudflare exit IP on top of
/// any working config (clean exit for sites that block datacenter IPs).
String warpChainLink(String firstHop, String name) {
  final chain = base64Url.encode(utf8.encode(firstHop)).replaceAll('=', '');
  return 'warp://162.159.192.1:2408?mtu=1280&chain=$chain#${Uri.encodeComponent('WARP ⛓ $name')}';
}

const warpHopLink = 'warp://162.159.192.1:2408?mtu=1280#WARP';
