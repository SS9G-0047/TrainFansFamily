#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""统一替换项目里所有硬编码的版本号。

用法：
    python tool/set_version.py 1.0.1+6    # 版本名 + 构建号一起改
    python tool/set_version.py 1.0.1 6    # 同上，分开写
    python tool/set_version.py 1.0.1      # 只改版本名，构建号自动 +1

会同步更新：
    pubspec.yaml                      version: <name>+<build>
    pubspec.yaml                      msix_config.msix_version: <主>.<次>.<build>.0
    lib/assets/version.json           versionName / buildNumber / generatedAt
    lib/services/update_service.dart  _fallbackVersionName / _fallbackBuildNumber
"""

from __future__ import annotations

import json
import re
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "pubspec.yaml"
VERSION_JSON = ROOT / "lib" / "assets" / "version.json"
UPDATE_SERVICE = ROOT / "lib" / "services" / "update_service.dart"

VERSION_LINE_RE = re.compile(r"^(version:\s*)(\S+)\s*$", re.MULTILINE)
MSIX_VERSION_RE = re.compile(r"^(\s*msix_version:\s*)\S+\s*$", re.MULTILINE)
DART_NAME_RE = re.compile(r"(_fallbackVersionName\s*=\s*)'[^']*'")
DART_BUILD_RE = re.compile(r"(_fallbackBuildNumber\s*=\s*)\d+")
NAME_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z.\-]*$")


def build_msix_version(name: str, build: int) -> str | None:
    """把版本名 + 构建号映射成 MSIX 四段版本，如 1.0.0 + 5 -> 1.0.5.0。

    Microsoft Store 要求第四段固定为 0，因此构建号放进第三段。
    """
    parts: list[int] = []
    for part in name.split("."):
        match = re.match(r"^(\d+)", part)
        if not match:
            return None
        parts.append(int(match.group(1)))
    while len(parts) < 3:
        parts.append(0)
    if parts[0] <= 0 or build <= 0 or build > 65535:
        return None
    return f"{parts[0]}.{parts[1]}.{build}.0"


def read_current() -> tuple[str, int]:
    """读取当前版本：优先 pubspec.yaml，缺失构建号时再看 version.json。"""
    name, build = "", 0
    if PUBSPEC.exists():
        match = VERSION_LINE_RE.search(PUBSPEC.read_text(encoding="utf-8"))
        if match:
            raw = match.group(2).strip("'\"")
            if "+" in raw:
                name, _, build_text = raw.partition("+")
                build = int(build_text) if build_text.isdigit() else 0
            else:
                name = raw
    if VERSION_JSON.exists():
        data = json.loads(VERSION_JSON.read_text(encoding="utf-8"))
        if build <= 0:
            build = int(data.get("buildNumber") or 0)
        if not name:
            name = str(data.get("versionName") or "")
    return name, build


def main(argv: list[str]) -> int:
    if len(argv) not in (2, 3):
        print(__doc__.strip())
        return 1

    raw = argv[1].strip()
    name, build = "", 0
    if "+" in raw:
        name, _, build_text = raw.partition("+")
        if build_text and not build_text.isdigit():
            print(f"✗ 构建号必须是整数：{build_text}")
            return 1
        build = int(build_text) if build_text else 0
    else:
        name = raw

    if len(argv) == 3:
        if not argv[2].isdigit():
            print(f"✗ 构建号必须是整数：{argv[2]}")
            return 1
        build = int(argv[2])

    old_name, old_build = read_current()
    if not name:
        name = old_name
    if build <= 0:
        build = old_build + 1

    if not NAME_RE.match(name):
        print(f"✗ 版本名不合法：{name}")
        return 1
    if build <= 0:
        print("✗ 构建号必须大于 0")
        return 1

    print(f"旧版本: {old_name}+{old_build}")
    print(f"新版本: {name}+{build}")
    msix_version = build_msix_version(name, build)
    if msix_version:
        print(f"MSIX  : {msix_version}")
    print()

    # 1. pubspec.yaml
    if PUBSPEC.exists():
        text = PUBSPEC.read_text(encoding="utf-8")
        new_text, count = VERSION_LINE_RE.subn(
            lambda m: f"{m.group(1)}{name}+{build}", text, count=1
        )
        if count:
            msix_count = 0
            if msix_version:
                new_text, msix_count = MSIX_VERSION_RE.subn(
                    lambda m: f"{m.group(1)}{msix_version}", new_text, count=1
                )
            PUBSPEC.write_text(new_text, encoding="utf-8")
            print(f"✓ pubspec.yaml                      version: {name}+{build}")
            if msix_count:
                print(f"✓ pubspec.yaml                      msix_version: {msix_version}")
            else:
                print("- pubspec.yaml 里没有 msix_config.msix_version，跳过")
        else:
            print("✗ pubspec.yaml 里没找到 version 字段")
            return 1
    else:
        print("✗ 找不到 pubspec.yaml")
        return 1

    # 2. lib/assets/version.json
    if VERSION_JSON.exists():
        data = json.loads(VERSION_JSON.read_text(encoding="utf-8"))
        data["versionName"] = name
        data["buildNumber"] = build
        data["generatedAt"] = datetime.now().isoformat()
        VERSION_JSON.write_text(
            json.dumps(data, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        print(f"✓ lib/assets/version.json           {name} / {build}")
    else:
        print("- lib/assets/version.json 不存在，跳过")

    # 3. lib/services/update_service.dart 的兜底版本
    if UPDATE_SERVICE.exists():
        dart = UPDATE_SERVICE.read_text(encoding="utf-8")
        dart = DART_NAME_RE.sub(lambda m: f"{m.group(1)}'{name}'", dart)
        dart = DART_BUILD_RE.sub(lambda m: f"{m.group(1)}{build}", dart)
        UPDATE_SERVICE.write_text(dart, encoding="utf-8")
        print(
            f"✓ lib/services/update_service.dart  "
            f"_fallbackVersionName='{name}' / {build}"
        )
    else:
        print("- lib/services/update_service.dart 不存在，跳过")

    print()
    print("完成。打包前记得同步服务端 update.json 的 buildNumber。")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
