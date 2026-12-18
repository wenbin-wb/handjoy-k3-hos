#!/usr/bin/env python3
"""#84 静态游戏目录校验器（只用 Python 标准库；CI 与本机同一入口）。

校验：
  1. catalog/index.json：schemaVersion、版本字段、数量、gamesHash / presetsHash 复算一致
  2. catalog/games.json：字段类型 / 必填 / id 唯一 / 包名合法且唯一 / defaultPresetId ∈ presetIds
  3. catalog/presets/index.json：摘要字段、id 唯一、gameId 存在、数量与 index.json 一致
  4. catalog/presets/<id>.json：schemaVersion ≤ SUPPORTED、id 与文件名一致、gameId 存在、
     keys 非空、type 已收录、坐标在 5760×3240（允许 5% 溢出容差）、endX/endY 合法；
     摘要与载荷的 title / ratio / device / keyCount / gameId 一致
  5. catalog 与 rawfile 内置库镜像一致：games.json 字节一致、预置文件集合与字节一致
  6. 跨文件：每个 game.presetIds 都有对应摘要与文件；没有「孤儿」预置

退出码 0 = 全部通过；1 = 有错误（打印 ALL ERRORS）。
用法：python3 tools/validate-catalog.py   （可在任意 cwd 下执行）
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(REPO, "catalog")
RAW = os.path.join(REPO, "entry/src/main/resources/rawfile")
RAW_PRESETS = os.path.join(RAW, "presets")

SUPPORTED_SCHEMA_VERSION = 1
RATIOS = ("16:9", "18:9", "19.5:9")
DEVICE_MIN, DEVICE_MAX = 1, 8
VIRTUAL_WIDTH, VIRTUAL_HEIGHT = 5760, 3240
COORD_TOLERANCE = 0.05
# MappingKeyType 1..23 + 编辑器哨兵 1004/1005（与 mapping/PresetCodec.isKnownType 一致）
KEY_TYPES = set(range(1, 24)) | {1004, 1005}
END_X_SENTINELS = (-101, -100, -2)
GAME_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$")
PRESET_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
PACKAGE_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

errors: list[str] = []
warnings: list[str] = []


def err(msg: str) -> None:
    errors.append(msg)


def warn(msg: str) -> None:
    warnings.append(msg)


def is_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def is_num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def rel(p: str) -> str:
    return os.path.relpath(p, REPO)


def load_json(path: str):
    if not os.path.isfile(path):
        err(f"缺少文件：{rel(path)}")
        return None
    try:
        with open(path, "rb") as f:
            raw = f.read()
        text = raw.decode("utf-8-sig")
        return json.loads(text)
    except Exception as e:  # noqa: BLE001 - 校验器要把任何坏 JSON 报成错误
        err(f"{rel(path)} 不是合法 UTF-8 JSON：{e}")
        return None


def check_schema_version(obj, where: str) -> None:
    v = obj.get("schemaVersion")
    if not is_int(v):
        err(f"{where}.schemaVersion 缺失或不是整数")
    elif v < 1 or v > SUPPORTED_SCHEMA_VERSION:
        err(f"{where}.schemaVersion={v} 超出本端支持范围 1..{SUPPORTED_SCHEMA_VERSION}")


def check_str(v, where: str) -> None:
    if not isinstance(v, str):
        err(f"{where} 缺失或不是字符串")


def check_str_list(v, where: str, allow_empty: bool = True) -> None:
    if not isinstance(v, list):
        err(f"{where} 缺失或不是数组")
        return
    if not allow_empty and len(v) == 0:
        err(f"{where} 不能为空数组")
    for i, s in enumerate(v):
        if not isinstance(s, str):
            err(f"{where}[{i}] 不是字符串")


def canonical_json(obj) -> bytes:
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def sha256(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def sha256_text_normalized(path: str) -> str:
    """#139A：按 LF 归一化口径的文件内容哈希。

    build-catalog.py 生成 presetsHash 时读取的是内存中的文本（恒为 LF）；本校验器之前用
    `open(fp, 'rb').read()` 读原始字节算哈希——Windows 上 `core.autocrlf=true` 的干净检出会把
    换行签出成 CRLF，导致复算结果和仓库里记录的 presetsHash（LF 口径）不一致，本机却无数据问题，
    是误报。这里改为按文本模式（通用换行）读取再编码为 UTF-8，与 build 端口径保持一致，
    不区分 LF/CRLF/CR 签出。
    """
    with open(path, "r", encoding="utf-8-sig", newline=None) as f:
        text = f.read()
    return sha256(text.encode("utf-8"))


# ---------------------------------------------------------------- 1. games.json

def check_games():
    path = os.path.join(CATALOG, "games.json")
    g = load_json(path)
    if g is None:
        return None, None
    if not isinstance(g, dict):
        err("games.json 根节点不是对象")
        return None, None
    check_schema_version(g, "games.json")
    ua = g.get("updatedAt")
    if not isinstance(ua, str) or not DATE_RE.match(ua):
        err("games.json.updatedAt 缺失或不是 YYYY-MM-DD")
    games = g.get("games")
    if not isinstance(games, list) or len(games) == 0:
        err("games.json.games 缺失或为空数组")
        return g, None
    seen_ids = set()
    seen_pkgs = set()
    total_pkgs = 0
    for i, game in enumerate(games):
        w = f"games[{i}]"
        if not isinstance(game, dict):
            err(f"{w} 不是对象")
            continue
        gid = game.get("id")
        if not isinstance(gid, str) or not GAME_ID_RE.match(gid):
            err(f"{w}.id 非法：{gid!r}")
        elif gid in seen_ids:
            err(f"{w}.id 重复：{gid}")
        else:
            seen_ids.add(gid)
            w = f"games[{gid}]"
        if not isinstance(game.get("name"), str) or not game.get("name").strip():
            err(f"{w}.name 为空")
        check_str_list(game.get("aliases"), f"{w}.aliases")
        if not isinstance(game.get("category"), str) or not game.get("category"):
            err(f"{w}.category 为空")
        pkgs = game.get("androidPackages")
        check_str_list(pkgs, f"{w}.androidPackages", allow_empty=False)
        if isinstance(pkgs, list):
            for j, pkg in enumerate(pkgs):
                if not isinstance(pkg, str) or not PACKAGE_RE.match(pkg):
                    err(f"{w}.androidPackages[{j}] 非法包名：{pkg!r}")
                elif pkg in seen_pkgs:
                    err(f"{w}.androidPackages[{j}] 包名重复（跨游戏）：{pkg}")
                else:
                    seen_pkgs.add(pkg)
                    total_pkgs += 1
        check_str_list(game.get("hosBundles"), f"{w}.hosBundles")
        check_str_list(game.get("launchLinks"), f"{w}.launchLinks")
        if game.get("defaultRatio") not in RATIOS:
            err(f"{w}.defaultRatio 非法：{game.get('defaultRatio')!r}")
        pids = game.get("presetIds")
        check_str_list(pids, f"{w}.presetIds", allow_empty=False)
        if isinstance(pids, list):
            if len(set(pids)) != len(pids):
                err(f"{w}.presetIds 有重复项")
            for j, pid in enumerate(pids):
                if not isinstance(pid, str) or not PRESET_ID_RE.match(pid):
                    err(f"{w}.presetIds[{j}] 非法：{pid!r}")
        dp = game.get("defaultPresetId")
        if not isinstance(dp, str) or not isinstance(pids, list) or dp not in pids:
            err(f"{w}.defaultPresetId 不在 presetIds 里：{dp!r}")
        if "nameInferred" in game and not isinstance(game["nameInferred"], bool):
            err(f"{w}.nameInferred 不是布尔")
    print(f"  games.json OK: {len(games)} 款游戏 / {total_pkgs} 个安卓包名")
    return g, games


# ---------------------------------------------------------------- 2. presets/index.json

def check_presets_index(games):
    path = os.path.join(CATALOG, "presets", "index.json")
    obj = load_json(path)
    if obj is None:
        return None, None
    if not isinstance(obj, dict):
        err("presets/index.json 根节点不是对象")
        return None, None
    check_schema_version(obj, "presets/index.json")
    ua = obj.get("updatedAt")
    if not isinstance(ua, str) or not DATE_RE.match(ua):
        err("presets/index.json.updatedAt 缺失或不是 YYYY-MM-DD")
    presets = obj.get("presets")
    if not isinstance(presets, list) or len(presets) == 0:
        err("presets/index.json.presets 缺失或为空数组")
        return obj, None
    game_ids = {g["id"] for g in games} if games else set()
    seen = set()
    for i, p in enumerate(presets):
        w = f"presets[{i}]"
        if not isinstance(p, dict):
            err(f"{w} 不是对象")
            continue
        pid = p.get("id")
        if not isinstance(pid, str) or not PRESET_ID_RE.match(pid):
            err(f"{w}.id 非法：{pid!r}")
        elif pid in seen:
            err(f"{w}.id 重复：{pid}")
        else:
            seen.add(pid)
            w = f"presets[{pid}]"
        gid = p.get("gameId")
        if not isinstance(gid, str) or gid not in game_ids:
            err(f"{w}.gameId 不存在：{gid!r}")
        if not isinstance(p.get("title"), str) or not p.get("title").strip():
            err(f"{w}.title 为空")
        if p.get("ratio") not in RATIOS:
            err(f"{w}.ratio 非法：{p.get('ratio')!r}")
        dev = p.get("device")
        if not is_int(dev) or not (DEVICE_MIN <= dev <= DEVICE_MAX):
            err(f"{w}.device 非法：{dev!r}")
        kc = p.get("keyCount")
        if not is_int(kc) or kc <= 0:
            err(f"{w}.keyCount 非法：{kc!r}")
        for k in ("author", "description"):
            if k in p:
                check_str(p[k], f"{w}.{k}")
        if "tags" in p:
            check_str_list(p["tags"], f"{w}.tags")
    print(f"  presets/index.json OK: {len(presets)} 条摘要")
    return obj, presets


# ---------------------------------------------------------------- 3. presets/<id>.json

def check_presets(games, presets):
    game_ids = {g["id"] for g in games} if games else set()
    summary_by_id = {p["id"]: p for p in presets} if presets else {}
    files = sorted(f for f in os.listdir(CATALOG + "/presets") if f.endswith(".json") and f != "index.json")
    file_ids = {f[:-5] for f in files}
    total_keys = 0
    for f in files:
        pid = f[:-5]
        path = os.path.join(CATALOG, "presets", f)
        p = load_json(path)
        if p is None:
            continue
        if not isinstance(p, dict):
            err(f"presets/{f} 根节点不是对象")
            continue
        w = f"presets/{pid}.json"
        check_schema_version(p, w)
        if p.get("id") != pid:
            err(f"{w}.id 与文件名不一致：{p.get('id')!r}")
        gid = p.get("gameId")
        if not isinstance(gid, str) or gid not in game_ids:
            err(f"{w}.gameId 不存在：{gid!r}")
        if not isinstance(p.get("game"), str) or not p.get("game"):
            err(f"{w}.game 缺失")
        if p.get("ratio") not in RATIOS:
            err(f"{w}.ratio 非法：{p.get('ratio')!r}")
        if not is_int(p.get("device")) or not (DEVICE_MIN <= p["device"] <= DEVICE_MAX):
            err(f"{w}.device 非法：{p.get('device')!r}")
        if not isinstance(p.get("title"), str) or not p.get("title").strip():
            err(f"{w}.title 为空")
        for k in ("author", "description"):
            if k in p:
                check_str(p[k], f"{w}.{k}")
        if "tags" in p:
            check_str_list(p["tags"], f"{w}.tags")
        keys = p.get("keys")
        if not isinstance(keys, list) or len(keys) == 0:
            err(f"{w}.keys 缺失或为空数组")
            continue
        total_keys += len(keys)
        max_x = VIRTUAL_WIDTH * (1 + COORD_TOLERANCE)
        max_y = VIRTUAL_HEIGHT * (1 + COORD_TOLERANCE)
        seen_key_ids = set()
        for i, k in enumerate(keys):
            kw = f"{w}.keys[{i}]"
            if not isinstance(k, dict):
                err(f"{kw} 不是对象")
                continue
            kid = k.get("id")
            if not is_int(kid) or kid < 1:
                err(f"{kw}.id 非法：{kid!r}")
            elif kid in seen_key_ids:
                err(f"{kw}.id 重复：{kid}")
            else:
                seen_key_ids.add(kid)
            kc = k.get("keyCode")
            if not is_int(kc) or kc < 0:
                err(f"{kw}.keyCode 非法：{kc!r}")
            t = k.get("type")
            if not is_int(t) or t not in KEY_TYPES:
                err(f"{kw}.type 未收录：{t!r}")
            x, y = k.get("x"), k.get("y")
            if not is_num(x) or not is_num(y):
                err(f"{kw}.x/y 缺失或不是数字")
            else:
                if not (0 <= x <= max_x) or not (0 <= y <= max_y):
                    err(f"{kw} 坐标越界：({x},{y})，合法 x∈[0,{max_x}] y∈[0,{max_y}]")
                if x > VIRTUAL_WIDTH or y > VIRTUAL_HEIGHT:
                    warn(f"{kw} 坐标溢出虚拟屏：({x},{y})，在 5% 容差内按原值保留")
            ex, ey = k.get("endX"), k.get("endY")
            if not is_num(ex) or not is_num(ey):
                err(f"{kw}.endX/endY 缺失或不是数字")
            else:
                if ex not in END_X_SENTINELS and not (0 <= ex <= max_x):
                    err(f"{kw}.endX 越界：{ex}")
                if not (0 <= ey <= max_y):
                    err(f"{kw}.endY 越界：{ey}")
        s = summary_by_id.get(pid)
        if s is not None:
            for field in ("gameId", "title", "ratio", "device"):
                if p.get(field) != s.get(field):
                    err(f"presets/{pid}.json 的 {field} 与 presets/index.json 不一致")
            if len(keys) != s.get("keyCount"):
                err(f"presets/{pid}.json keys={len(keys)} 与摘要 keyCount={s.get('keyCount')} 不一致")
    # 摘要与文件一一对应
    for pid in summary_by_id:
        if pid not in file_ids:
            err(f"presets/index.json 里有 {pid}，但缺少 presets/{pid}.json")
    for pid in file_ids:
        if pid not in summary_by_id:
            err(f"存在 presets/{pid}.json，但 presets/index.json 里没有摘要")
    print(f"  presets/*.json OK: {len(files)} 份 / {total_keys} 个键位")
    return file_ids


# ---------------------------------------------------------------- 4. index.json + 哈希

def check_index(games_obj, games, presets):
    path = os.path.join(CATALOG, "index.json")
    idx = load_json(path)
    if idx is None or not isinstance(idx, dict):
        return
    check_schema_version(idx, "index.json")
    ua = idx.get("updatedAt")
    if not isinstance(ua, str) or not DATE_RE.match(ua):
        err("index.json.updatedAt 缺失或不是 YYYY-MM-DD")
    for k in ("gamesVersion", "presetsVersion"):
        if not isinstance(idx.get(k), str) or not idx.get(k):
            err(f"index.json.{k} 缺失")
    if games is not None:
        expect = sha256(canonical_json(games_obj))
        if idx.get("gamesHash") != expect:
            err(f"index.json.gamesHash 不一致：文件 {idx.get('gamesHash')!r} vs 复算 {expect}")
        if idx.get("gamesCount") != len(games):
            err(f"index.json.gamesCount={idx.get('gamesCount')} 与 games.json 实际 {len(games)} 不一致")
    if presets is not None:
        if idx.get("presetsCount") != len(presets):
            err(f"index.json.presetsCount={idx.get('presetsCount')} 与 presets/index.json {len(presets)} 不一致")
        parts = []
        for p in sorted(presets, key=lambda x: x["id"]):
            fp = os.path.join(CATALOG, "presets", p["id"] + ".json")
            if not os.path.isfile(fp):
                continue
            parts.append(f"{p['id']}:{sha256_text_normalized(fp)}\n")
        expect = sha256("".join(parts).encode("utf-8"))
        if idx.get("presetsHash") != expect:
            err(f"index.json.presetsHash 不一致：文件 {idx.get('presetsHash')!r} vs 复算 {expect}")
    print("  index.json OK: schemaVersion/数量/哈希一致")


# ---------------------------------------------------------------- 5. 跨文件 + rawfile 镜像

def check_cross(games, presets):
    if games is None or presets is None:
        return
    by_id = {p["id"]: p for p in presets}
    listed = set()
    for g in games:
        for pid in g.get("presetIds", []):
            if pid not in by_id:
                err(f"游戏 {g['id']} 的 presetIds 引用不存在的预置：{pid}")
            elif by_id[pid]["gameId"] != g["id"]:
                err(f"游戏 {g['id']} 的 presetIds 含 {pid}，但它的 gameId={by_id[pid]['gameId']}")
            listed.add(pid)
    for p in presets:
        if p["id"] not in listed:
            err(f"预置 {p['id']} 没有被任何游戏的 presetIds 引用（孤儿预置）")
    if not errors:
        print("  cross-check OK: presetIds ↔ 预置摘要 ↔ 文件一致，无孤儿")


def check_rawfile_mirror():
    raw_games = os.path.join(RAW, "games.json")
    cat_games = os.path.join(CATALOG, "games.json")
    if not os.path.isfile(raw_games):
        err("缺少 rawfile/games.json（离线兜底）")
    elif os.path.isfile(cat_games):
        if open(raw_games, "rb").read() != open(cat_games, "rb").read():
            err("rawfile/games.json 与 catalog/games.json 字节不一致")
    raw_files = {f for f in os.listdir(RAW_PRESETS) if f.endswith(".json")} if os.path.isdir(RAW_PRESETS) else set()
    cat_files = {f for f in os.listdir(CATALOG + "/presets") if f.endswith(".json") and f != "index.json"}
    if raw_files != cat_files:
        err(f"rawfile/presets 与 catalog/presets 文件集合不一致：仅 rawfile {sorted(raw_files - cat_files)}，"
            f"仅 catalog {sorted(cat_files - raw_files)}")
    for f in sorted(raw_files & cat_files):
        if open(os.path.join(RAW_PRESETS, f), "rb").read() != open(os.path.join(CATALOG, "presets", f), "rb").read():
            err(f"rawfile/presets/{f} 与 catalog/presets/{f} 字节不一致")
    if not errors:
        print(f"  rawfile 镜像 OK: games.json 字节一致 + {len(raw_files)} 份预置字节一致")


def main() -> int:
    if not os.path.isdir(CATALOG):
        print(f"找不到 catalog 目录：{CATALOG}")
        return 1
    print(f"catalog validate: {rel(CATALOG)}")
    games_obj, games = check_games()
    _, presets = check_presets_index(games)
    check_presets(games, presets)
    check_index(games_obj, games, presets)
    check_cross(games, presets)
    check_rawfile_mirror()
    for w in warnings:
        print("  WARN", w)
    if errors:
        print(f"FAILED: {len(errors)} 个错误")
        for e in errors:
            print("  ERROR", e)
        return 1
    print("ALL OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
