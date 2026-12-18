# Sohrabi · سهرابی

> **نسخهٔ ۲:** اتصال هوشمند فوق‌سریع، بهینه‌ساز بی‌وقفه، کرهٔ زمین تعاملی، Serverless/WARP/MASQUE-h2 و اشتراک‌های چندفرمتی. جزئیات در [CHANGES-v2.md](CHANGES-v2.md).

کلاینت Flutter + Go برای **Android و Windows**، با رابط پیش‌فرض کهکشانی،
هستهٔ Xray درون‌پردازه و حالت مستقل تونل DNS مبتنی بر MasterDnsVPN.

> این بسته **فقط سورس** است. طبق درخواست، برنامه، build یا test در زمان تهیهٔ
> آن اجرا نشده است. آمادهٔ ارسال به GitHub است، نه یک باینری تأییدشده.
> احتمال نیاز به اصلاح اولین اجرای Actions وجود دارد.

## شروع از GitHub Actions

1. محتوای پوشهٔ `sohrabi/` داخل ZIP را در ریشهٔ یک مخزن GitHub قرار دهید؛
   `.github/workflows/build.yml` نیز باید پوش شود.
2. شاخهٔ `main` یا `master` را push کنید، یا از **Actions → Sohrabi Build → Run workflow** استفاده کنید.
3. آرتیفکت Android شامل APKهای arm64-v8a / armeabi-v7a / x86_64 و universal
   است. Windows شامل پوشهٔ قابل‌حمل ZIP و در صورت موفقیت Inno Setup نصب‌کننده است.
4. برای Release، تگ با پیشوند `v` را push کنید؛ job انتشار خروجی‌های موفق را منتشر می‌کند.
5. در خطای اولین اجرا، متن کامل مرحلهٔ ناموفق Actions را بررسی کنید؛ ادعای
   موفقیت کامپایل یا اتصال واقعی برای این نسخه نشده است.

حداقل Android در این بسته API 29، یعنی Android 10 است.

CI وابستگی‌های Go و Flutter را دریافت می‌کند. Xray در همان AAR gomobile
اندروید و همان `sohrabi-core.exe` ویندوز قرار می‌گیرد. Aether و Psiphon از سورس
بیرونی در مراحل **اختیاری با continue-on-error** ساخته می‌شوند؛ سورس submodule
خالی از PattNG داخل بسته کپی نشده است. اگر helper موجود نباشد قابلیت مربوطه
در رابط قابل اتصال نخواهد بود. ساخت helper تضمین نشده و تغییر upstream ممکن است آن را بشکند.

## پروفایل‌ها و قابلیت‌ها

- ورود از کلیپ‌بورد، QR، لینک/متن و اشتراک HTTPS؛ دسته‌بندی پروفایل‌ها، تأخیر واقعی
  HTTPS از داخل پراکسی، اتصال/قطع، مسیر ایران مستقیم/سراسری/قوانین سفارشی و گزارش‌ها.
- parser برای vmess، vless، trojan، ss، socks، hysteria2/hy2، wireguard و aether؛
  Reality، TLS، WS، gRPC، xhttp، h2 و TCP، fingerprint و cipherSuites در حد
  امکانات هستهٔ انتخاب‌شده پردازش می‌شوند. **وارد شدن یک لینک به معنی پشتیبانی اجرایی آن نیست.**
- Hysteria2 با Xray stock انتخاب‌شده backend اجرایی ندارد: import می‌شود اما
  اتصال صریحاً unsupported است؛ به پروتکل دیگری تبدیل پنهانی نمی‌شود.
- ترنسپورت قدیمی `h2/http` در Xray جدید حذف شده است: parser آن را نگه می‌دارد
  اما اتصالش با خطای روشن متوقف می‌شود؛ به xhttp ناسازگار تبدیل نمی‌شود.
- `fp=unsafe` امکان انتخاب cipher/curveهای TLS خود Go را می‌دهد؛ نام آن
  به معنی غیرفعال شدن بررسی گواهی نیست. مجموعه‌های ضعیف را انتخاب نکنید.
- fingerprint با نام `unsafe` از گزینهٔ `allowInsecure` متمایز است؛ bypass
  گواهی با `allowInsecure` بعد از تاریخ حذف آن در هستهٔ منتخب پشتیبانی نمی‌شود.
- حالت DNS قدیمی، اسکن واقعی resolver/MTU، FakeDNS و تنظیمات آن حفظ شده است.
- Windows از system proxy برای برنامه‌های سازگار استفاده می‌کند؛ **Windows TUN/Wintun
  و VPN تمام‌دستگاهی در این نسخه پیاده نشده است**. Android از VpnService و tun2socks استفاده می‌کند.
- پروفایل پیش‌فرض، اولین رکورد ذخیره‌شده، دقیقاً لینک زیر است؛ نبود Aether/Psiphon
  نباید به اتصال جعلی منجر شود. chain به helper و اطلاعات معتبر Psiphon نیاز دارد.

```text
aether://?protocol=masque&scan=balanced&ip=v4&transport=h2&fingerprint=semi-python&psiphon=chain&psiphon_mode=auto&psiphon_bundled=0#Aether
```

## ۱۰ ایدهٔ سرعت و پایداری، با کد واقعی

1. **مسابقهٔ حداکثر سه مسیر کامل**: انتخاب با HTTPS واقعی داخل پراکسی، نه TCP ping؛ `core/sohrabi/engine/proxy.go`.
2. **امتیاز EWMA و جریمهٔ jitter/failure**: نمونه‌های پایدار در انتخاب بعدی ترجیح دارند؛ `core/sohrabi/engine/proxy.go`.
3. **آماده‌به‌کار گرم**: دومین مسیر سالمِ رسیده در پنجرهٔ مسابقه باز می‌ماند؛ `core/sohrabi/engine/proxy.go`.
4. **تشخیص stall و failover**: سه شکست متوالی health probe موجب تعویض standby یا بازسازی می‌شود؛ `core/sohrabi/engine/proxy.go`.
5. **پیش‌تنظیم fragment و padding**: فقط روی خروجی/ترنسپورت سازگار Xray اعمال می‌شود؛ `core/sohrabi/sharelink/config.go`.
6. **تنظیم mux/XUDP با نوع شبکه**: تنظیم محافظه‌کارانه برای Wi-Fi/داده و حذف موارد ناسازگار؛ `core/sohrabi/sharelink/config.go`.
7. **بازسازی سریع پس از تغییر شبکه**: callback اندروید به supervisor می‌رسد و مسیرهای کهنه پاک می‌شوند؛ `core/sohrabi/engine/manager.go`.
8. **کشف MTU واقعی تونل DNS**: resolver با سرور همان پروفایل آزمایش می‌شود، نه صرفاً پینگ؛ `core/sohrabi/engine/scan.go`.
9. **اشتراک هوشمند**: HTTPS محدودشده با ETag/Last-Modified و قرنطینهٔ شکست‌های تکراری؛ `app/lib/app_state.dart`.
10. **پیش‌حل و کش محدود endpoint**: IP سرور پیش از راه‌اندازی حل و دو دقیقه cache می‌شود؛ `core/sohrabi/sharelink/runtime.go`.

مسابقه/standby به چند پروفایل قابل‌اجرا نیاز دارد و مصرف حافظه/باتری بیشتری دارد.
تعویض مسیر به معنی انتقال بدون وقفهٔ TCPهای قبلی نیست؛ streamهای قدیمی ممکن است دوباره وصل شوند.
health probe به `www.gstatic.com/generate_204` متکی است؛ مسدود بودن همین مقصد می‌تواند
مسیر سالم را ناموفق نشان دهد. آمار ترافیک Xray به جای اعداد ساختگی صفر گزارش می‌شود.

## ۵ محافظ اتصال و نشت

1. **Fail-closed محلی و مسیر TUN**: switchboard هیچ fallback مستقیم ندارد؛ Android TUN هنگام خطای launch نگه داشته می‌شود؛ `core/sohrabi/switchboard/switchboard.go` و `app/android_overlay/.../SohrabiVpnService.kt`.
2. **DNS داخل مسیر**: نام مقصد به SOCKS فرستاده می‌شود و Xray از DNS محافظت‌شدهٔ config استفاده می‌کند؛ `core/sohrabi/httpproxy/httpproxy.go` و `core/sohrabi/sharelink/config.go`.
3. **گرفتن IPv6 و guard**: Android مسیر `::/0` را می‌گیرد و قانون IPv6 در Xray قابل مسدودسازی است؛ `SohrabiVpnService.kt` و `config.go`.
4. **بستن STUN/UDPهای پرنشت**: قانون guard قبل از قوانین عادی قرار می‌گیرد؛ `core/sohrabi/sharelink/config.go`.
5. **Kill switch محدود و اختیاری Windows**: فقط exeهای صریحاً انتخاب‌شده را خارج loopback مسدود می‌کند و rollback دارد؛ `scripts/windows/scoped-kill-switch.ps1`.

هیچ VPN یا system proxy وعدهٔ «نشت صفر» ندارد. در Android برای سیاست سیستم،
از VPN Settings گزینه‌های **Always-on VPN** و **Block connections without VPN**
را خودتان فعال کنید. UID خود برنامه برای socketهای upstream از VPN خارج است؛
سازگاری این الگو با lockdown و OEM باید روی دستگاه بررسی شود. Split tunnel
عمداً بعضی برنامه‌ها را خارج می‌گذارد. Windows system proxy برنامه‌های نادیده‌گیرنده
را نمی‌گیرد. اسکریپت Windows نیاز به Administrator دارد، policy سراسری فایروال را
تغییر نمی‌دهد و **DNS Client سیستم یا برنامه‌های دیگر را پوشش نمی‌دهد**.

نمونهٔ اختیاری در PowerShell مدیریتی:

```powershell
.\scripts\windows\scoped-kill-switch.ps1 -ProgramPaths 'C:\Path\To\browser.exe'
# حذف فقط قوانین همین guard:
.\scripts\windows\scoped-kill-switch.ps1 -Remove
```

آزمایش نشت در برنامه فقط IP خروجی همان مسیر SOCKS را با `api.ipify.org` می‌بیند؛
اثبات سلامت همهٔ برنامه‌ها یا شناسایی واقعی resolverهای سیستم نیست.
DNS bootstrap برای پیدا کردن نام خود سرور ممکن است از resolver سیستم استفاده کند.
قواعد Iran-direct یا custom عمداً مسیر مستقیم ایجاد می‌کنند و نباید با global
اشتباه گرفته شوند. لوگ‌ها در هسته share-link و فیلدهای حساس متداول را حذف می‌کنند؛
با این حال پیش از اشتراک‌گذاری گزارش، آن را بازبینی کنید.

## ۱۲ ایدهٔ خلاقانهٔ پیاده‌شده

1. **گاوصندوق قابلیت‌ها**: پروفایل ذخیره می‌شود ولی helper غایب به اتصال جعلی منجر نمی‌شود؛ `app/lib/app_state.dart`.
2. **مدار سریع‌ترین**: ورود اختیاری به مسابقهٔ واقعی چند پروفایل؛ `app/lib/app_state.dart`.
3. **گذرنامهٔ کیفیت**: تأخیر واقعی، EWMA، jitter و تاریخچهٔ شکست هر پروفایل؛ `app/lib/models/profile_health.dart`.
4. **یابندهٔ سیاره‌ها**: فیلتر نوع پروتکل و جست‌وجوی نام/دامنه؛ `app/lib/ui/profiles_page.dart`.
5. **ستاره‌های دلخواه**: favorite ماندگار برای مسیرهای منتخب؛ `app/lib/app_state.dart`.
6. **بازگردانی حذف**: Undo همراه هویت منبع اشتراک و ستاره؛ `app/lib/app_state.dart`.
7. **رصدخانهٔ اشتراک**: منبع HTTPS با refresh شرطی و محدودشده؛ `app/lib/models/subscription.dart`.
8. **درگاه آگاهانهٔ QR/کلیپ‌بورد**: import فقط با اقدام کاربر، اسکن دوربین Android؛ `app/lib/ui/qr_import_page.dart`.
9. **قطب‌نمای مسیر**: ویرایش routing و لینک اصلی بدون بازسازی مخفی؛ `app/lib/ui/profile_editor.dart`.
10. **آزمایشگاه حریم خصوصی**: نمایش IP همان مسیر با بیان محدودیت و راهنمای تنظیم OS؛ `app/lib/ui/privacy_page.dart`.
11. **مدار کم‌مصرف**: کهکشان و سیاه‌چاله با توقف در پس‌زمینه، reduce-motion و سقف ۱۵/۳۰ FPS؛ `app/lib/widgets/galaxy.dart`.
12. **کپسول پشتیبانی با رضایت**: گزارش محدودشده و حذف اطلاعات حساس قبل از کپی؛ `app/lib/core/support_bundle.dart`.

ایران مستقیم بدون دو فایل geodata فقط دامنه‌های `.ir` را مستقیم می‌فرستد؛
در صورت موفقیت دانلود اختیاری CI و حضور هر دو فایل، قواعد geoip/category ایران
هم فعال می‌شوند. نبود داده باعث اتصال ظاهراً موفق با قواعد مفقود نمی‌شود.

## ساختار سورس

```text
core/sohrabi/sharelink/   parser، JSON Xray و lifecycle helper
core/sohrabi/engine/      DNS supervisor + proxy race/health/failover
core/sohrabi/switchboard/ پورت ثابت و fail-closed
core/mobile/             gomobile + Android TUN
core/cmd/sohrabi-core/   API فقط loopback با توکن
app/lib/                 Flutter فارسی/RTL و نمای کهکشان
app/android_overlay/    سرویس VPN و bridge Kotlin
scripts/native/          دریافت/ساخت helper اختیاری در CI
scripts/windows/         guard اختیاری و قابل حذف
.github/workflows/       APK / Windows / release
```

## مجوز و بررسی

برنامهٔ ترکیبی **GPL-3.0-only** است؛ `LICENSE` و `NOTICE.md` را همراه توزیع
حفظ کنید. کد MasterDnsVPN و نسخهٔ اولیهٔ برنامه grant اصلی MIT خود را نگه
می‌دارند. Xray تحت MPL-2.0 و **Aether فعلی تحت AGPL-3.0-only** است؛ helper جدا
به معنای حذف تعهد ارائهٔ سورس متناظر نیست. فونت Vazirmatn تحت OFL است.
هیچ donation address از PattNG کپی نشده و کد/دارایی WhiteDNS استفاده نشده است.

فایل‌های unit test اضافه شده‌اند اما **اجرا نشده‌اند**. نه تست، نه build، نه
شبیه‌ساز و نه screenshot از برنامهٔ در حال اجرا تهیه نشده است. اولین Actions
و سپس آزمایش واقعی Android/Windows برای اعتبارسنجی ضروری‌اند؛ رفتار runtime
از خواندن کد قابل تأیید قطعی نیست.


## Phase 3 (2.1.0)

See [CHANGES-v3.md](CHANGES-v3.md) for the Fast-Lane Duo startup, first-run subscription hydration, verified-only country atlas, adaptive route memory/scouting, upgraded globe rendering and unified Android/Windows/portable icon assets. This delivery is source-only; platform builds and full tests must run in GitHub Actions.


## Phase 4 (2.1.1)

See [CHANGES-v4.md](CHANGES-v4.md) for profile double-tap connection, verified-country flag badges on the globe, native Windows EXE icon enforcement, desktop Core sidecar recovery, structured HttpException diagnostics and Windows-safe atomic config writes.


## Phase 5 (2.1.2) — Android networking recovery

See [CHANGES-v5-ANDROID.md](CHANGES-v5-ANDROID.md). This phase addresses Android-only first-run and network paths:

- Reconciles missing default subscriptions when upgrading from older catalog seed markers, without duplicating existing sources.
- Makes direct HTTPS subscription fetching IPv4-first, tries up to three validated public DNS answers, filters unsafe answers individually, and supports the RFC 6052 well-known NAT64 prefix. TLS SNI and certificate validation still use the original hostname.
- Gives the first-run mobile subscription request a larger bounded attempt budget.
- Waits for the local SOCKS TCP listener before attaching tun2socks for Xray/share-link profiles; DNS-mode startup retains its longer asynchronous initialization path.
- Passes local SOCKS credentials to tun2socks only for the legacy DNS engine; Xray/share-link inbounds remain no-auth.
- Records redacted Android service, ABI, permission, underlay and startup-failure diagnostics in the in-app log ring.

This remains source-only. Run the new Flutter/Go tests and build the Android APK in GitHub Actions, then validate on a real Android device/network; emulator or source checks cannot prove carrier/VPN runtime behavior.
