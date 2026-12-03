"""Normalize Swift UI test attachments without renaming the existing store screenshots."""
import json
import pathlib
import re
import shutil
import subprocess
import sys

LANGUAGES = ("zh-Hans", "zh-Hant", "en", "ja")
SCREENS = ("voice-camera", "prompter", "appearance", "home", "milestone", "paywall", "rhythm", "diy", "clip-tools")
EXPECTED = {f"store-{language}-{screen}.png" for language in LANGUAGES for screen in SCREENS}
SHOT_NAME = re.compile(r"^(store-(?:zh-Hans|zh-Hant|en|ja)-[a-z-]+)(?=[_.]|$)")


def normalize(folder):
    manifest_path = folder / "manifest.json"
    found = set()
    if manifest_path.is_file():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        for test in manifest:
            for attachment in test["attachments"]:
                match = SHOT_NAME.match(attachment.get("suggestedHumanReadableName", ""))
                source = folder / attachment["exportedFileName"]
                if match and source.suffix.lower() == ".png" and source.is_file():
                    target = folder / (match[1] + ".png")
                    if source.resolve() != target.resolve():
                        shutil.copy2(source, target)
                    found.add(target.name)
    if found and (missing := EXPECTED - found):
        raise ValueError("缺少商店截图：" + ", ".join(sorted(missing)))
    return found


def main():
    result, output = sys.argv[1:3]
    folder = pathlib.Path(output)
    folder.mkdir(parents=True, exist_ok=True)
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                    "--output-path", str(folder)], check=True)
    try:
        normalize(folder)
    except ValueError as error:
        sys.exit(str(error))
    pngs = list(folder.glob("**/*.png"))
    if not pngs:
        sys.exit("界面测试没有导出 PNG 截图")
    for index, path in enumerate(sorted(pngs), 1):
        if path.parent != folder:
            shutil.copy2(path, folder / f"{index:03d}-{path.name}")
    print(f"已导出 {len(pngs)} 张界面测试截图到 {folder}")


if __name__ == "__main__":
    main()
