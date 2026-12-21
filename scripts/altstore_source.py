#!/usr/bin/env python3
"""Emits an AltStore / SideStore source (apps.json) for the current release.

Users add https://github.com/Anymoice/Memtree/releases/latest/download/altstore-source.json
once; AltStore then offers every new release as an in-app update.
"""
import argparse
import datetime
import json
import pathlib

parser = argparse.ArgumentParser()
parser.add_argument("--version", required=True)
parser.add_argument("--build", required=True)
parser.add_argument("--size", required=True, type=int)
parser.add_argument("--ipa-url", required=True)
parser.add_argument("--icon-url", required=True)
parser.add_argument("--notes-file")
args = parser.parse_args()

notes = ""
if args.notes_file and pathlib.Path(args.notes_file).exists():
    notes = pathlib.Path(args.notes_file).read_text(encoding="utf-8").strip()

today = datetime.date.today().isoformat()
version = {
    "version": args.version,
    "buildVersion": args.build,
    "date": today,
    "localizedDescription": notes,
    "downloadURL": args.ipa_url,
    "size": args.size,
    "minOSVersion": "17.0",
}

source = {
    "name": "Memtree",
    "identifier": "com.anymoice.memtree.source",
    "subtitle": "大纲 · 思维导图 · FSRS 闪卡",
    "website": "https://github.com/Anymoice/Memtree",
    "iconURL": args.icon_url,
    "tintColor": "#0F766E",
    "apps": [
        {
            "name": "Memtree",
            "bundleIdentifier": "com.anymoice.memtree",
            "developerName": "Anymoice",
            "subtitle": "在结构中理解，在脉络中记忆",
            "localizedDescription": (
                "思维导图为核心的树状笔记 + 依附导图节点制卡 + FSRS 间隔重复，原生 Anki .apkg 导入导出，"
                "100% 本地离线。"
            ),
            "iconURL": args.icon_url,
            "tintColor": "#0F766E",
            "category": "education",
            "versions": [version],
            # Legacy (AltStore < 2.0) fields.
            "version": args.version,
            "versionDate": today,
            "versionDescription": notes,
            "downloadURL": args.ipa_url,
            "size": args.size,
        }
    ],
    "news": [],
}

print(json.dumps(source, ensure_ascii=False, indent=2))
