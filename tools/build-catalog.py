#!/usr/bin/env python3
"""#84 构建静态游戏目录（离线库扩容 + online catalog）。

输入（不入库，按 tools/README 反编译得到）：
  re/android/apk/assets/touchdata/<package>/default.d
  每行 `device/ratio/title/{json}`，一份出厂预置（.d 第 4 段是 ParamsBean JSON）。

输出（全部入库）：
  entry/src/main/resources/rawfile/presets/<id>.json      16 份去重后的内置预置（含元字段）
  entry/src/main/resources/rawfile/games.json             游戏目录（与 catalog/games.json 相同字节）
  catalog/index.json                                      清单（版本 / 数量 / 哈希）
  catalog/games.json
  catalog/presets/index.json
  catalog/presets/<id>.json                               与 rawfile/presets 相同字节

去重口径：`.d` 里 device=3 与 device=6 的 `{json}` 逐字节相同（同一份键位），
只保留 device=3 线；同一游戏不同渠道包（hyxd.* / zjz.* 等）的相同行只落一份预置，
所有包名合并进 games.json 的 androidPackages。因此 28 个包名目录 → 8 个内容组 → 16 份预置
（每组 16:9 与 18:9 各一份；lx12 原始 .d 也正好只有这两份）。

用法：
  python3 tools/build-catalog.py --touchdata /path/to/re/android/apk/assets/touchdata
  python3 tools/build-catalog.py --touchdata ... --date 2026-12-16
  python3 tools/build-catalog.py --check      # 只校验现有 rawfile/catalog 与 .d 是否一致（不写）
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_PRESETS = os.path.join(REPO, "entry/src/main/resources/rawfile/presets")
RAW_GAMES = os.path.join(REPO, "entry/src/main/resources/rawfile/games.json")
CATALOG = os.path.join(REPO, "catalog")
CAT_PRESETS = os.path.join(CATALOG, "presets")

SCHEMA_VERSION = 1
SUPPORTED_SCHEMA_VERSION = 1
ALLOWED_RATIOS = ["16:9", "18:9", "19.5:9"]
ALLOWED_DEVICES = range(1, 9)

# 游戏 → 渠道包 / 中文名 / 别名。
# 中文名与分类来自「包名 + 公开常识」的推断（本仓 Android 源码/资源里没有游戏中文名映射；
# iOS 中文 strings 只出现过「和平精英」四个字、未绑定包名）。nameInferred=true 表示推断。
# com.netease.rs / com.netease.chiji 的 .d 与主包逐字节一致，按内容归入对应游戏（归属待核实）。
GAMES = [
    {
        "id": "pubgmhd",
        "name": "和平精英 / PUBG Mobile",
        "aliases": ["和平精英", "和平", "PUBG", "PUBG Mobile", "绝地求生", "吃鸡", "国际服", "韩服", "PUBGM"],
        "category": "fps",
        "packages": ["com.tencent.tmgp.pubgmhd", "com.tencent.ig", "com.pubg.krmobile"],
        "primary": "com.tencent.tmgp.pubgmhd",
        "presetPrefix": "pubgmhd",
    },
    {
        "id": "pubgm",
        "name": "绝地求生：全军出击",
        "aliases": ["全军出击", "绝地求生", "PUBG", "吃鸡"],
        "category": "fps",
        "packages": ["com.tencent.tmgp.pubgm"],
        "primary": "com.tencent.tmgp.pubgm",
        "presetPrefix": "pubgm",
    },
    {
        "id": "hyxd",
        "name": "荒野行动",
        "aliases": ["荒野", "吃鸡", "大逃杀"],
        "category": "fps",
        "packages": [
            "com.netease.hyxd", "com.netease.hyxd.aligames", "com.netease.hyxd.huawei",
            "com.netease.hyxd.m4399", "com.netease.hyxd.mi", "com.netease.hyxd.mz",
            "com.netease.hyxd.qihoo", "com.netease.hyxd.vivo", "com.netease.rs",
        ],
        "primary": "com.netease.hyxd",
        "presetPrefix": "hyxd",
    },
    {
        "id": "zjz",
        "name": "终结者2：审判日",
        "aliases": ["终结者2", "终结者", "审判日", "吃鸡"],
        "category": "fps",
        "packages": [
            "com.netease.zjz", "com.netease.zjz.huawei", "com.netease.zjz.m4399",
            "com.netease.zjz.meizu", "com.netease.zjz.mi", "com.netease.zjz.qihoo",
            "com.netease.zjz.uc", "com.netease.zjz.vivo", "com.netease.zjz.xiaomi",
            "com.tencent.tmgp.yongyong.zjz", "com.netease.chiji",
        ],
        "primary": "com.netease.zjz",
        "presetPrefix": "zjz",
    },
    {
        "id": "cf",
        "name": "穿越火线：枪战王者",
        "aliases": ["穿越火线", "CF", "CFM", "枪战王者"],
        "category": "fps",
        "packages": ["com.tencent.tmgp.cf"],
        "primary": "com.tencent.tmgp.cf",
        "presetPrefix": "cf",
    },
    {
        "id": "mrzh",
        "name": "明日之后",
        "aliases": ["明日", "生存"],
        "category": "survival",
        "packages": ["com.netease.mrzh"],
        "primary": "com.netease.mrzh",
        "presetPrefix": "mrzh",
    },
    {
        "id": "chicken",
        "name": "香肠派对",
        "aliases": ["香肠", "Sausage Man", "香肠人"],
        "category": "casual",
        "packages": ["com.sofunny.Chicken"],
        "primary": "com.sofunny.Chicken",
        "presetPrefix": "chicken",
    },
    {
        "id": "lx12",
        "name": "量子特攻",
        "aliases": ["量子", "量子特攻"],
        "category": "fps",
        "packages": ["com.netease.lx12"],
        "primary": "com.netease.lx12",
        "presetPrefix": "lx12",
    },
]

ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def canonical_json(obj) -> bytes:
    """哈希口径：UTF-8、键排序、无空格、不转义非 ASCII。见 catalog/README.md。"""
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def games_hash(games_obj) -> str:
    return sha256_bytes(canonical_json(games_obj))


def presets_hash_from_files(preset_paths: dict) -> str:
    """按 id 升序：`<id>:<文件字节 sha256>\\n` 拼接后再 sha256。"""
    parts = []
    for pid in sorted(preset_paths):
        parts.append(f"{pid}:{sha256_bytes(preset_paths[pid])}\n")
    return sha256_bytes("".join(parts).encode("utf-8"))


def load_d_lines(touchdata: str):
    """返回 {pkg: [(device, ratio, title, json_text, json_obj), ...]}"""
    out = {}
    for pkg in sorted(os.listdir(touchdata)):
        p = os.path.join(touchdata, pkg, "default.d")
        if not os.path.isfile(p):
            out.setdefault(pkg, [])
            continue
        raw = open(p, "rb").read().decode("utf-8-sig")
        rows = []
        for lineno, line in enumerate(raw.splitlines(), 1):
            if not line.strip():
                continue
            parts = line.split("/", 3)
            if len(parts) != 4:
                raise SystemExit(f"{pkg}/default.d:{lineno} 不是 4 段 device/ratio/title/json")
            dev_s, ratio, title, js = parts
            try:
                dev = int(dev_s)
            except ValueError as e:
                raise SystemExit(f"{pkg}/default.d:{lineno} device 非整数: {dev_s}") from e
            if dev not in ALLOWED_DEVICES:
                raise SystemExit(f"{pkg}/default.d:{lineno} device 越界: {dev}")
            if ratio not in ALLOWED_RATIOS:
                raise SystemExit(f"{pkg}/default.d:{lineno} ratio 非法: {ratio}")
            try:
                obj = json.loads(js)
            except json.JSONDecodeError as e:
                raise SystemExit(f"{pkg}/default.d:{lineno} JSON 解析失败: {e}") from e
            rows.append((dev, ratio, title, js, obj))
        out[pkg] = rows
    return out


def compact_keys(obj):
    """ParamsBean JSON → 内置预置的紧凑 keys（与既有 5 个 rawfile 完全同口径）。"""
    keys = []
    for i, k in enumerate(obj.get("keys", [])):
        att = k.get("attribute", {})
        down = att.get("onDown", {})
        keys.append({
            "id": i + 1,
            "keyCode": k.get("keyCode", 0),
            "type": down.get("type"),
            "x": down.get("x"),
            "y": down.get("y"),
            "endX": down.get("endX"),
            "endY": down.get("endY"),
        })
    return keys


def compact_non_key_controls(obj):
    """
    保留原始 ParamsBean JSON 里除 keys 之外的控件段（direction / mouse / motions）。

    旧版生成只带了紧凑 keys → App 内「推荐配置 → 写入」必过不了 EditCodec.validate：
    吃鸡视角控件（type13）依赖 mouse 控件，会报「存在吃鸡视角控件但没有 mouse 控件」。
    原厂 .d 的 JSON 本来就带这些段，照原样保留即可让 fromJsonText 正确还原。
    """
    out = {}
    for name in ("direction", "mouse", "motions"):
        value = obj.get(name)
        if value is not None:
            out[name] = value
    return out


def build(touchdata: str, date: str):
    dmap = load_d_lines(touchdata)
    all_dirs = set(dmap)
    configured = []
    for g in GAMES:
        configured.extend(g["packages"])
    missing = sorted(set(configured) - all_dirs)
    extra = sorted(all_dirs - set(configured))
    if missing:
        raise SystemExit("配置的包名在 touchdata 里不存在: " + ", ".join(missing))
    if extra:
        raise SystemExit("touchdata 里有未归类的包名目录: " + ", ".join(extra))

    games_out = []
    preset_index = []
    preset_files = {}  # id -> text
    source_report = []

    for g in GAMES:
        prefix = g["presetPrefix"]
        # 按主包优先的顺序收集该游戏所有行的「不同 JSON」
        ordered_pkgs = [g["primary"]] + [p for p in g["packages"] if p != g["primary"]]
        # ratio -> dict(json_text -> row)
        by_ratio = {}
        for pkg in ordered_pkgs:
            for (dev, ratio, title, js, obj) in dmap[pkg]:
                by_ratio.setdefault(ratio, {}).setdefault(js, (dev, ratio, title, js, obj, pkg))
        if "16:9" not in by_ratio:
            raise SystemExit(f"{g['id']} 缺少 16:9 预置行")
        for ratio in sorted(by_ratio):
            if len(by_ratio[ratio]) != 1:
                raise SystemExit(
                    f"{g['id']} 的 {ratio} 有 {len(by_ratio[ratio])} 种不同键位，无法自动命名（需人工拆分 id）")
            dev, ratio, title, js, obj, pkg = next(iter(by_ratio[ratio].values()))
            pid = prefix if ratio == "16:9" else f"{prefix}_18x9"
            if not ID_RE.match(pid):
                raise SystemExit(f"非法 preset id: {pid}")
            keys = compact_keys(obj)
            if not keys:
                raise SystemExit(f"{pid} 没有 keys")
            for i, k in enumerate(keys):
                if k["type"] is None or k["x"] is None or k["y"] is None:
                    raise SystemExit(f"{pid} keys[{i}] 缺少 type/x/y")
                if not (0 <= k["x"] <= 5760 * 1.05 and 0 <= k["y"] <= 3240 * 1.05):
                    raise SystemExit(f"{pid} keys[{i}] 坐标越界: ({k['x']},{k['y']})")
                if k["endX"] is None or k["endY"] is None:
                    raise SystemExit(f"{pid} keys[{i}] 缺少 endX/endY")
            pretty = json.dumps({
                "schemaVersion": SCHEMA_VERSION,
                "id": pid,
                "gameId": g["id"],
                "game": g["primary"],
                "device": dev,
                "ratio": ratio,
                "title": title,
                "author": "官方",
                "description": f"安卓版出厂预置（{ratio} {'通用' if ratio == '16:9' else '全面屏'}）",
                "tags": ["官方", ratio],
                "keys": keys,
                **compact_non_key_controls(obj),
            }, ensure_ascii=False, indent=2) + "\n"
            if pid in preset_files:
                raise SystemExit(f"preset id 冲突: {pid}")
            preset_files[pid] = pretty
            preset_index.append({
                "id": pid,
                "gameId": g["id"],
                "title": title,
                "ratio": ratio,
                "device": dev,
                "keyCount": len(keys),
                "author": "官方",
                "description": f"安卓版出厂预置（{ratio} {'通用' if ratio == '16:9' else '全面屏'}）",
                "tags": ["官方", ratio],
            })
            source_report.append((pid, g["id"], pkg, len(keys)))

        preset_ids = [p["id"] for p in preset_index if p["gameId"] == g["id"]]
        default_id = prefix
        if default_id not in preset_ids:
            raise SystemExit(f"{g['id']} 的 defaultPresetId={default_id} 不在 presetIds")
        games_out.append({
            "id": g["id"],
            "name": g["name"],
            "aliases": g["aliases"],
            "category": g["category"],
            "androidPackages": g["packages"],
            "hosBundles": [],
            "launchLinks": [],
            "defaultRatio": "16:9",
            "defaultPresetId": default_id,
            "presetIds": preset_ids,
            "nameInferred": True,
        })

    games_obj = {
        "schemaVersion": SCHEMA_VERSION,
        "updatedAt": date,
        "games": games_out,
    }
    games_text = json.dumps(games_obj, ensure_ascii=False, indent=2) + "\n"

    presets_index_obj = {
        "schemaVersion": SCHEMA_VERSION,
        "updatedAt": date,
        "presets": preset_index,
    }
    presets_index_text = json.dumps(presets_index_obj, ensure_ascii=False, indent=2) + "\n"

    preset_bytes = {pid: text.encode("utf-8") for pid, text in preset_files.items()}
    index_obj = {
        "schemaVersion": SCHEMA_VERSION,
        "updatedAt": date,
        "gamesVersion": f"{date}.1",
        "presetsVersion": f"{date}.1",
        "gamesHash": games_hash(games_obj),
        "presetsHash": presets_hash_from_files(preset_bytes),
        "gamesCount": len(games_out),
        "presetsCount": len(preset_files),
    }
    index_text = json.dumps(index_obj, ensure_ascii=False, indent=2) + "\n"

    return {
        "games_text": games_text,
        "presets_index_text": presets_index_text,
        "index_text": index_text,
        "preset_files": preset_files,
        "source_report": source_report,
        "index_obj": index_obj,
    }


def write(path: str, text: str):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--touchdata", default=os.path.join(REPO, "re/android/apk/assets/touchdata"),
                    help="安卓 touchdata 目录（含 <package>/default.d）；默认 re/android/apk/assets/touchdata")
    ap.add_argument("--date", default=None,
                    help="更新日期（写入 updatedAt/版本号）；默认：--check 时沿用现有 catalog/index.json 的 updatedAt，否则取今天")
    ap.add_argument("--check", action="store_true", help="只比对现有产物与 .d 生成结果，不写文件")
    args = ap.parse_args()

    date = args.date
    if date is None:
        # --check 跨天时会因 updatedAt=今天 而误报不一致：沿用现有 index.json 的日期（无需 --date）。
        if args.check:
            try:
                with open(os.path.join(CATALOG, "index.json"), encoding="utf-8") as f:
                    date = json.load(f).get("updatedAt")
            except Exception:
                date = None
        if not date:
            date = datetime.date.today().isoformat()

    built = build(args.touchdata, date)

    outputs = {
        RAW_GAMES: built["games_text"],
        os.path.join(CATALOG, "games.json"): built["games_text"],
        os.path.join(CATALOG, "index.json"): built["index_text"],
        os.path.join(CAT_PRESETS, "index.json"): built["presets_index_text"],
    }
    for pid, text in built["preset_files"].items():
        outputs[os.path.join(RAW_PRESETS, pid + ".json")] = text
        outputs[os.path.join(CAT_PRESETS, pid + ".json")] = text

    if args.check:
        diffs = []
        for path, text in outputs.items():
            if not os.path.isfile(path):
                diffs.append(f"缺少 {os.path.relpath(path, REPO)}")
            elif open(path, encoding="utf-8").read() != text:
                diffs.append(f"不一致 {os.path.relpath(path, REPO)}")
        for msg in diffs:
            print("DIFF", msg)
        if diffs:
            raise SystemExit(1)
        print(f"OK: {len(built['preset_files'])} 预置 / {len(built['index_obj'])} 索引与 .d 生成结果一致")
        return

    # 清理 rawfile/presets 里不再是当前生成结果的旧 .json（避免遗留失效预置）
    old = {f for f in os.listdir(RAW_PRESETS) if f.endswith(".json")}
    generated = {pid + ".json" for pid in built["preset_files"]}
    for stale in sorted(old - generated):
        os.remove(os.path.join(RAW_PRESETS, stale))
        print("removed stale rawfile preset:", stale)
    for path, text in outputs.items():
        write(path, text)
        print("wrote", os.path.relpath(path, REPO))

    print("\npreset source report:")
    for pid, gid, pkg, n in built["source_report"]:
        print(f"  {pid:14} game={gid:8} keys={n:2}  source={pkg}/default.d")
    print(f"\ngames={built['index_obj']['gamesCount']} presets={built['index_obj']['presetsCount']}")
    print("presetsHash", built["index_obj"]["presetsHash"])
    print("gamesHash  ", built["index_obj"]["gamesHash"])


if __name__ == "__main__":
    main()
