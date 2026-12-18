#!/usr/bin/env python3
"""Patch generated Flutter Android/Windows hosts. Idempotent; standard library only."""
import pathlib
import re
import shutil
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
ANDROID = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", ANDROID)
ET.register_namespace("tools", "http://schemas.android.com/tools")
SCHEMES = ("sohrabi", "vmess", "vless", "trojan", "ss", "socks", "socks5",
           "hysteria2", "hy2", "wireguard", "wg", "aether")


def attr(name: str) -> str:
    return f"{{{ANDROID}}}{name}"


def named(parent: ET.Element, tag: str, name: str, **attributes: str) -> ET.Element:
    node = next((e for e in parent.findall(tag) if e.get(attr("name")) == name), None)
    if node is None:
        node = ET.SubElement(parent, tag)
    node.set(attr("name"), name)
    for key, value in attributes.items():
        node.set(attr(key), value)
    return node


def patch_android() -> None:
    android = ROOT / "android"
    # CI helper scripts may create android/app/src/main/assets before (or without)
    # `flutter create --platforms android`; only patch a real generated host.
    if not (android / "app/src/main/AndroidManifest.xml").exists():
        print("android host not generated - skipped")
        return
    overlay = ROOT / "android_overlay"
    for src in overlay.rglob("*"):
        if src.is_file():
            dst = android / src.relative_to(overlay)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
    kotlin = android / "app/src/main/kotlin"
    for kt in kotlin.rglob("MainActivity.kt"):
        if kt.parent != kotlin / "app/sohrabi":
            kt.unlink()
    for java in (android / "app/src/main/java").rglob("MainActivity.java"):
        java.unlink()

    manifest = android / "app/src/main/AndroidManifest.xml"
    tree = ET.parse(manifest)
    root = tree.getroot()
    for permission in (
        "INTERNET", "ACCESS_NETWORK_STATE", "FOREGROUND_SERVICE",
        "FOREGROUND_SERVICE_SPECIAL_USE", "POST_NOTIFICATIONS", "CAMERA",
    ):
        named(root, "uses-permission", f"android.permission.{permission}")
    named(root, "uses-feature", "android.hardware.camera", required="false")
    # Launchable-app visibility is enough for split routing; avoid QUERY_ALL_PACKAGES.
    for permission in list(root.findall("uses-permission")):
        if permission.get(attr("name")) == "android.permission.QUERY_ALL_PACKAGES":
            root.remove(permission)
    queries = root.find("queries")
    if queries is None:
        queries = ET.SubElement(root, "queries")
    if not any(
        any(a.get(attr("name")) == "android.intent.action.MAIN" for a in intent.findall("action"))
        for intent in queries.findall("intent")
    ):
        query = ET.SubElement(queries, "intent")
        named(query, "action", "android.intent.action.MAIN")
        named(query, "category", "android.intent.category.LAUNCHER")
    app = root.find("application")
    if app is None:
        sys.exit("Android manifest has no application")
    app.set(attr("label"), "@string/sohrabi_app_name")
    app.set(attr("supportsRtl"), "true")
    # Executables must be installed in the executable nativeLibraryDir, not filesDir.
    app.set(attr("extractNativeLibs"), "true")
    activity = next((a for a in app.findall("activity")
                     if a.get(attr("name"), "").endswith("MainActivity")), None)
    if activity is None:
        sys.exit("Android manifest has no MainActivity")
    activity.set(attr("name"), "app.sohrabi.MainActivity")
    activity.set(attr("exported"), "true")
    activity.set(attr("launchMode"), "singleTop")
    named(activity, "meta-data", "flutter_deeplinking_enabled", value="false")
    # Replace only Sohrabi import filters; preserve Flutter's launcher and other host filters.
    for intent in list(activity.findall("intent-filter")):
        if any(d.get(attr("scheme")) in SCHEMES for d in intent.findall("data")):
            activity.remove(intent)
    imports = ET.SubElement(activity, "intent-filter")
    named(imports, "action", "android.intent.action.VIEW")
    named(imports, "category", "android.intent.category.DEFAULT")
    named(imports, "category", "android.intent.category.BROWSABLE")
    for scheme in SCHEMES:
        ET.SubElement(imports, "data", {attr("scheme"): scheme})

    vpn = named(app, "service", "app.sohrabi.SohrabiVpnService",
                exported="true", permission="android.permission.BIND_VPN_SERVICE",
                foregroundServiceType="specialUse")
    # Remove duplicate relative entries from older versions of this patch.
    for service in list(app.findall("service")):
        if service is not vpn and service.get(attr("name")) == ".SohrabiVpnService":
            app.remove(service)
    if not vpn.findall("intent-filter"):
        named(ET.SubElement(vpn, "intent-filter"), "action", "android.net.VpnService")
    named(vpn, "meta-data", "android.net.VpnService.SUPPORTS_ALWAYS_ON", value="true")
    named(vpn, "property", "android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE", value="vpn")
    tile = named(app, "service", "app.sohrabi.SohrabiTileService", exported="true",
                 icon="@drawable/ic_sohrabi_tile", label="@string/sohrabi_app_name",
                 permission="android.permission.BIND_QUICK_SETTINGS_TILE")
    for service in list(app.findall("service")):
        if service is not tile and service.get(attr("name")) == ".SohrabiTileService":
            app.remove(service)
    if not tile.findall("intent-filter"):
        named(ET.SubElement(tile, "intent-filter"), "action",
              "android.service.quicksettings.action.QS_TILE")
    ET.indent(tree, space="    ")
    tree.write(manifest, encoding="utf-8", xml_declaration=True)

    gradle_kts = android / "app/build.gradle.kts"
    gradle_groovy = android / "app/build.gradle"
    if gradle_kts.exists():
        g = gradle_kts.read_text(encoding="utf-8")
        # Aether's CLI is built against Android API 29, matching PattNG's compile-aether.sh.
        g = re.sub(r"minSdk\s*=\s*[^\n]+", "minSdk = 29", g, count=1)
        g = re.sub(r'namespace\s*=\s*"[^"]+"', 'namespace = "app.sohrabi"', g, count=1)
        g = re.sub(r'applicationId\s*=\s*"[^"]+"', 'applicationId = "app.sohrabi"', g, count=1)
        g = re.sub(r'ndkVersion\s*=\s*[^\n]+', 'ndkVersion = "28.2.13676358"', g, count=1)
        if "sohrabi.aar" not in g:
            g += '\ndependencies {\n    implementation(files("libs/sohrabi.aar"))\n}\n'
        if "useLegacyPackaging" not in g:
            g = g.replace("android {", """android {
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // These lib*.so files are CLI executables, not JNI shared objects.
            keepDebugSymbols += setOf("**/libaether.so", "**/libpsiphon-tunnel-core.so")
        }
    }""", 1)
        if "sohrabiUniversalApk" not in g:
            # Flutter resets universalApk during its own configuration. finalizeDsl
            # runs afterwards, before AGP creates outputs (AGP 8+ generated hosts).
            g += '''
// sohrabiUniversalApk: keep the universal APK without a second Flutter/Gradle build.
androidComponents {
    finalizeDsl { extension ->
        if (providers.gradleProperty("split-per-abi").orNull == "true") {
            extension.splits.abi.isUniversalApk = true
        }
    }
}
'''
        gradle_kts.write_text(g, encoding="utf-8")
    elif gradle_groovy.exists():
        g = gradle_groovy.read_text(encoding="utf-8")
        g = re.sub(r"minSdk(Version)?\s*=?\s*[^\n]+", "minSdkVersion 29", g, count=1)
        g = re.sub(r'namespace\s*(?:=\s*)?["\'][^"\']+["\']', 'namespace "app.sohrabi"', g, count=1)
        g = re.sub(r'applicationId\s*(?:=\s*)?["\'][^"\']+["\']', 'applicationId "app.sohrabi"', g, count=1)
        g = re.sub(r'ndkVersion\s*(?:=\s*)?[^\n]+', 'ndkVersion "28.2.13676358"', g, count=1)
        if "sohrabi.aar" not in g:
            g += "\ndependencies {\n    implementation files('libs/sohrabi.aar')\n}\n"
        if "useLegacyPackaging" not in g:
            g = g.replace("android {", """android {
    packagingOptions {
        jniLibs {
            useLegacyPackaging true
            keepDebugSymbols += ['**/libaether.so', '**/libpsiphon-tunnel-core.so']
        }
    }""", 1)
        if "sohrabiUniversalApk" not in g:
            g += '''
// sohrabiUniversalApk: split APKs and a universal APK from the same build.
androidComponents {
    finalizeDsl { extension ->
        if (project.findProperty("split-per-abi") == "true") {
            extension.splits.abi.universalApk = true
        }
    }
}
'''
        gradle_groovy.write_text(g, encoding="utf-8")
    else:
        sys.exit("no app/build.gradle(.kts) found")
    (android / "app/libs").mkdir(parents=True, exist_ok=True)
    (android / "app/src/main/jniLibs").mkdir(parents=True, exist_ok=True)
    print("android patched (app.sohrabi, API 29+, native CLI extraction)")


def patch_windows() -> None:
    main_cpp = ROOT / "windows/runner/main.cpp"
    if not main_cpp.exists():
        print("windows/ missing - skipped")
        return
    c = main_cpp.read_text(encoding="utf-8")
    c = re.sub(r'window\.Create\(L"[^"]*"', 'window.Create(L"Sohrabi"', c)
    c = re.sub(r"Win32Window::Size size\(\d+, \d+\);", "Win32Window::Size size(1220, 800);", c)
    main_cpp.write_text(c, encoding="utf-8")

    # The Windows taskbar/Explorer icon comes from the native PE resource,
    # not from Flutter's in-app assets. Re-apply it after flutter_launcher_icons
    # so that generator cannot silently replace the branded ICO.
    icon_source = ROOT / "assets/sohrabi.ico"
    if not icon_source.is_file():
        sys.exit("Windows icon source is missing: app/assets/sohrabi.ico")
    icon_target = ROOT / "windows/runner/resources/app_icon.ico"
    icon_target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(icon_source, icon_target)

    rc = ROOT / "windows/runner/Runner.rc"
    if not rc.exists():
        sys.exit("Flutter Windows host has no windows/runner/Runner.rc")
    r = rc.read_text(encoding="utf-8", errors="ignore")
    icon_resource = r'IDI_APP_ICON ICON "resources\\app_icon.ico"'
    if re.search(r'^\s*IDI_APP_ICON\s+ICON\s+.*$', r, re.MULTILINE):
        r = re.sub(r'^\s*IDI_APP_ICON\s+ICON\s+.*$', lambda _: icon_resource, r, flags=re.MULTILINE)
    else:
        includes = list(re.finditer(r'^#include.*$', r, re.MULTILINE))
        insert_at = includes[-1].end() if includes else 0
        r = r[:insert_at] + "\n" + icon_resource + "\n" + r[insert_at:]
    r = r.replace('"FileDescription", "runner"', '"FileDescription", "Sohrabi"')
    r = r.replace('"FileDescription", "sohrabi"', '"FileDescription", "Sohrabi"')
    r = r.replace('"ProductName", "runner"', '"ProductName", "Sohrabi"')
    r = r.replace('"ProductName", "sohrabi"', '"ProductName", "Sohrabi"')
    rc.write_text(r, encoding="utf-8")

    resource_h = ROOT / "windows/runner/resource.h"
    if not resource_h.exists():
        resource_h.write_text("#pragma once\n#define IDI_APP_ICON 101\n", encoding="utf-8")
    else:
        h = resource_h.read_text(encoding="utf-8", errors="ignore")
        if "IDI_APP_ICON" not in h:
            h += "\n#define IDI_APP_ICON 101\n"
            resource_h.write_text(h, encoding="utf-8")
    print("windows patched (native EXE icon re-applied)")


if __name__ == "__main__":
    # Usage: patch_platforms.py [android] [windows]; no argument patches every generated host.
    wanted = {a.lower() for a in sys.argv[1:]} or {"android", "windows"}
    unknown = wanted - {"android", "windows"}
    if unknown:
        sys.exit(f"unknown platform(s): {', '.join(sorted(unknown))}")
    if "android" in wanted:
        patch_android()
    if "windows" in wanted:
        patch_windows()
