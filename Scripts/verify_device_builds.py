"""Check existing local iPhone builds without connecting to a device."""

import argparse
import json
import plistlib
from pathlib import Path
import subprocess

from verify_localizations import LANGUAGES, read_table


ROOT = Path(__file__).resolve().parents[1]
RESOURCES = (
    "Voice/Signal.js", "Vision/Visual.js", "Voice/RemoteReady.wav",
    "Vision/HandsFreeReady.wav", "Vision/ConfirmPhoto.wav", "Vision/Capture.wav",
    "Vision/Sent.wav", "Vision/Stopped.wav",
)


def check(condition, detail):
    if not condition:
        raise SystemExit(f"검사 실패 · {detail}")


def inspect(products, configuration):
    app = products / f"{configuration}-iphoneos" / "Dotcha.app"
    check(app.is_dir(), f"{app} 빌드를 찾을 수 없습니다.")
    verification = subprocess.run(["codesign", "--verify", "--deep", "--strict", app])
    check(verification.returncode == 0, f"{configuration} 앱 서명과 Mac의 인증서 신뢰 상태를 확인하세요.")
    signed = subprocess.run(
        ["codesign", "-d", "--entitlements", ":-", app],
        check=True, capture_output=True,
    )
    entitlements = plistlib.loads(signed.stdout)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    check(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "iPhoneOS 대상")
    check(info["CFBundleDevelopmentRegion"] == "en", "영어 기본 언어")
    for language in LANGUAGES:
        for table in ("Localizable", "InfoPlist", "AppShortcuts"):
            packaged = app / f"{language}.lproj" / f"{table}.strings"
            check(packaged.is_file(), f"{language} · {table}")
            check(plistlib.loads(packaged.read_bytes()) == read_table(language, table),
                  f"{configuration} · {language} · {table} 번역 불일치")
    for name in ("CFBundleDisplayName", "CFBundleName"):
        check(info.get(name) == "Dotcha", f"{configuration} 앱 이름 · {name}")
    schemes = [scheme for entry in info.get("CFBundleURLTypes", [])
               for scheme in entry.get("CFBundleURLSchemes", [])]
    check("dotglasses" in schemes and info["MWDAT"]["AppLinkURLScheme"] == "dotglasses://",
          "Meta AI 연결 주소")
    for name in ("HotspotConfiguration", "wifi-info"):
        check(entitlements.get("com.apple.developer.networking." + name) is True, name)
    key = "com.apple.developer.wifi-aware"
    if configuration == "Debug":
        check(entitlements.get(key) == ["Subscribe"], "Wi-Fi Aware 구독 권한")
        expected = plistlib.loads((ROOT / "Config/Aware.plist").read_bytes())
        check(info.get("WiFiAwareServices") == expected["WiFiAwareServices"], "Aware 서비스")
    else:
        check(key not in entitlements and "WiFiAwareServices" not in info, "SoftAP에 Aware 설정이 있습니다.")
    check(not any(app.rglob("*MWDATMock*")), "모의 SDK 포함 여부")
    metadata = app / "Metadata.appintents/extract.actionsdata"
    check(metadata.is_file() and metadata.stat().st_size > 0, "단축어")
    intents = json.loads(metadata.read_bytes())
    actions = intents["actions"]
    shortcuts = intents["autoShortcuts"]
    expected = {"CallPersonalDot": "Dot에 전화", "RestoreDotRemote": "안경 자동 연결"}
    check(set(actions) == set(expected), "단축어 동작 목록")
    check(len(shortcuts) == len(expected) and
          {s["actionIdentifier"]: s["shortTitle"]["key"] for s in shortcuts} == expected,
          "앱 단축어 이름")
    for identifier, title in expected.items():
        action = actions[identifier]
        # Preserve the Swift type names used by existing Shortcuts automations.
        check(action["fullyQualifiedTypeName"] == f"DotGlasses.{identifier}",
              f"{title} 단축어 타입 호환성")
        check(action["title"]["key"] == title and action["isDiscoverable"], title)
        check(action["openAppWhenRun"] is (identifier == "CallPersonalDot"), f"{title} 실행 방식")
    phrase_keys = {phrase["key"] for item in shortcuts for phrase in item["phraseTemplates"]}
    check(phrase_keys == set(read_table("en", "AppShortcuts")), "단축어 실행 문구")
    for resource in RESOURCES:
        source = ROOT / "Dotcha" / resource
        packaged = app / source.name
        check(packaged.is_file() and packaged.read_bytes() == source.read_bytes(), resource)
    version = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    print(f"{info['CFBundleDisplayName']} · {configuration} · {version[0]} ({version[1]}) · 검사 통과")
    return info["CFBundleIdentifier"], version


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", nargs="?", type=Path, default=ROOT / ".build/DD/Build/Products")
    args = parser.parse_args()
    aware = inspect(args.products, "Debug")
    soft_ap = inspect(args.products, "SoftAP")
    check(aware == soft_ap, "두 빌드의 번들 ID 또는 버전이 다릅니다.")
