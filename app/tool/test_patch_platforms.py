"""Source-only regression cases. Not executed during the code-only delivery."""
import pathlib
import tempfile
import unittest
import xml.etree.ElementTree as ET

import patch_platforms as platforms


class PlatformPatchTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.temporary.name)
        self.old_root = platforms.ROOT
        platforms.ROOT = self.root
        self.main = self.root / "android/app/src/main"
        self.main.mkdir(parents=True)
        (self.main / "AndroidManifest.xml").write_text("""<manifest
            xmlns:android="http://schemas.android.com/apk/res/android">
          <application android:label="old" android:name="${applicationName}">
            <activity android:name=".MainActivity" android:exported="true">
              <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
              </intent-filter>
            </activity>
          </application>
        </manifest>""", encoding="utf-8")
        self.gradle = self.root / "android/app/build.gradle.kts"
        self.gradle.write_text("""android {
    namespace = "app.template"
    ndkVersion = flutter.ndkVersion
    defaultConfig {
        applicationId = "app.template"
        minSdk = flutter.minSdkVersion
    }
}
""", encoding="utf-8")
        overlay = self.root / "android_overlay/app/src/main/kotlin/app/sohrabi"
        overlay.mkdir(parents=True)
        (overlay / "MainActivity.kt").write_text("package app.sohrabi\n", encoding="utf-8")
        old = self.main / "kotlin/app/template"
        old.mkdir(parents=True)
        (old / "MainActivity.kt").write_text("package app.template\n", encoding="utf-8")

    def tearDown(self):
        platforms.ROOT = self.old_root
        self.temporary.cleanup()

    def manifest(self):
        return ET.parse(self.main / "AndroidManifest.xml").getroot()

    def test_native_extraction_and_all_import_schemes(self):
        platforms.patch_android()
        root = self.manifest()
        app = root.find("application")
        self.assertEqual(app.get(platforms.attr("extractNativeLibs")), "true")
        self.assertEqual(app.get(platforms.attr("name")), "${applicationName}")
        self.assertEqual(app.get(platforms.attr("label")), "@string/sohrabi_app_name")
        activity = app.find("activity")
        self.assertEqual(activity.get(platforms.attr("name")), "app.sohrabi.MainActivity")
        schemes = {e.get(platforms.attr("scheme")) for e in activity.findall("intent-filter/data")}
        self.assertEqual(schemes, set(platforms.SCHEMES))
        self.assertNotIn("https", schemes)
        self.assertTrue(any(
            e.get(platforms.attr("name")) == "android.intent.category.LAUNCHER"
            for e in activity.findall("intent-filter/category")
        ))
        permissions = {e.get(platforms.attr("name")) for e in root.findall("uses-permission")}
        self.assertIn("android.permission.CAMERA", permissions)
        self.assertNotIn("android.permission.QUERY_ALL_PACKAGES", permissions)
        vpn = next(e for e in app.findall("service")
                   if e.get(platforms.attr("name")).endswith("SohrabiVpnService"))
        self.assertEqual(vpn.get(platforms.attr("permission")), "android.permission.BIND_VPN_SERVICE")
        self.assertEqual(vpn.get(platforms.attr("foregroundServiceType")), "specialUse")

    def test_gradle_package_and_executable_packaging(self):
        platforms.patch_android()
        gradle = self.gradle.read_text(encoding="utf-8")
        for fragment in (
            'namespace = "app.sohrabi"', 'applicationId = "app.sohrabi"',
            'minSdk = 29', 'ndkVersion = "28.2.13676358"',
            'implementation(files("libs/sohrabi.aar"))', 'useLegacyPackaging = true',
            '**/libaether.so', '**/libpsiphon-tunnel-core.so',
            'finalizeDsl', 'extension.splits.abi.isUniversalApk = true',
        ):
            self.assertIn(fragment, gradle)
        self.assertFalse((self.main / "kotlin/app/template/MainActivity.kt").exists())
        self.assertTrue((self.main / "kotlin/app/sohrabi/MainActivity.kt").exists())

    def test_idempotent_manifest_and_gradle(self):
        platforms.patch_android()
        manifest = (self.main / "AndroidManifest.xml").read_bytes()
        gradle = self.gradle.read_bytes()
        platforms.patch_android()
        self.assertEqual((self.main / "AndroidManifest.xml").read_bytes(), manifest)
        self.assertEqual(self.gradle.read_bytes(), gradle)

    def test_groovy_host_is_supported(self):
        self.gradle.unlink()
        groovy = self.gradle.with_suffix("")
        groovy.write_text("""android {
    namespace "app.template"
    ndkVersion flutter.ndkVersion
    defaultConfig {
        applicationId "app.template"
        minSdkVersion flutter.minSdkVersion
    }
}
""", encoding="utf-8")
        platforms.patch_android()
        content = groovy.read_text(encoding="utf-8")
        self.assertIn('applicationId "app.sohrabi"', content)
        self.assertIn('minSdkVersion 29', content)
        self.assertIn('useLegacyPackaging true', content)
        self.assertIn("implementation files('libs/sohrabi.aar')", content)
        self.assertIn("extension.splits.abi.universalApk = true", content)


    def test_windows_exe_icon_is_embedded_and_idempotent(self):
        runner = self.root / "windows/runner"
        (runner / "resources").mkdir(parents=True)
        (self.root / "assets").mkdir()
        (self.root / "assets/sohrabi.ico").write_bytes(b"sohrabi-ico")
        (runner / "main.cpp").write_text(
            'window.Create(L"runner");\nWin32Window::Size size(800, 600);\n',
            encoding="utf-8",
        )
        rc = runner / "Runner.rc"
        rc.write_text(
            '#include "resource.h"\n#include <windows.h>\n'
            'IDI_APP_ICON ICON "resources/app_icon.ico"\n'
            '"FileDescription", "runner"\n"ProductName", "runner"\n',
            encoding="utf-8",
        )
        resource_h = runner / "resource.h"
        resource_h.write_text("#pragma once\n", encoding="utf-8")

        platforms.patch_windows()
        self.assertEqual(
            (runner / "resources/app_icon.ico").read_bytes(),
            b"sohrabi-ico",
        )
        resource = rc.read_text(encoding="utf-8")
        self.assertIn(r'IDI_APP_ICON ICON "resources\\app_icon.ico"', resource)
        self.assertIn('"ProductName", "Sohrabi"', resource)
        self.assertIn('"FileDescription", "Sohrabi"', resource)
        self.assertIn("#define IDI_APP_ICON 101", resource_h.read_text(encoding="utf-8"))

        first = resource
        platforms.patch_windows()
        self.assertEqual(rc.read_text(encoding="utf-8"), first)


if __name__ == "__main__":
    unittest.main()
