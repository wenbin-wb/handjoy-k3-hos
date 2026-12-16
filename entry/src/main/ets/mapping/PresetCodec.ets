/**
 * 键位映射预设编解码：`.d` 文本行 <-> MappingPreset <-> JSON。
 * 逆向依据：docs/03-mapping-model.md §2.1（行格式 device/ratio/title/{JSON}）、§2.3（KeyBean 字段与坐标语义）、§2.9（出厂样本）。
 *
 * 设计取舍：
 * 1. 「宽进严出」：结构性问题（缺 type/x/y、宽高比非法、型号非法、明显越界）判 ok=false；
 *    出厂样本里已知的历史瑕疵（x=5952 之类）只记 warnings，不拒收。
 * 2. 无损：MappingKey.extra 保存除 id/keyCode/onDown.type/onDown.x/onDown.y 之外的全部键对象内容；
 *    MappingPreset.rawJson 保存原始 JSON 文本，serialize 以它为底板保留 direction / mouse 等非键位控件。
 * 3. 输出为「紧凑 + 键名升序」的 JSON —— 与出厂 `.d` 完全同构（111 行出厂样本逐字节校验通过），
 *    因此「解析→序列化」对真实样本可做到逐字节还原。
 */
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { MappingConst, MappingKey, MappingKeyType, MappingPreset, PresetParseResult } from './MappingTypes';

/** 源 JSON 里的字段名（集中定义，避免散落魔法字符串） */
class F {
  static readonly ROOT_KEYS: string = 'keys';
  static readonly ROOT_GAME: string = 'game';
  static readonly ROOT_DEVICE: string = 'device';
  static readonly ROOT_RATIO: string = 'ratio';
  static readonly ROOT_TITLE: string = 'title';
  static readonly ATTRIBUTE: string = 'attribute';
  static readonly ON_DOWN: string = 'onDown';
  static readonly ON_UP: string = 'onUp';
  static readonly TYPE: string = 'type';
  static readonly X: string = 'x';
  static readonly Y: string = 'y';
  static readonly END_X: string = 'endX';
  static readonly END_Y: string = 'endY';
  static readonly ID: string = 'id';
  static readonly KEY_CODE: string = 'keyCode';
  static readonly KEY_RAW: string = 'keyRaw';
  /** 预设级元字段：只存在于内置纯 JSON 外壳，回写 `.d` 时不写进 JSON 体 */
  static readonly META: Array<string> = ['game', 'device', 'ratio', 'title'];
}

/** `.d` 行前缀的切分结果（内部用） */
class RowSplit {
  ok: boolean = false;
  error: string = '';
  device: number = 3;
  ratio: string = '';
  title: string = '';
  json: string = '';
  hasRatio: boolean = true;
}

export class PresetCodec {
  // ---------------------------------------------------------------- 解析

  /**
   * 解析 `.d` 的整行文本（取首个非空行；行尾 \r\n 或 \n 均可）。按段数自动判别两种格式：
   * - 4 段 `device/ratio/title/{json}`：default.d 的一行（`ParamsFileBean.fromFileString z=false`，`split("/", 4)`）；
   * - 3 段 `device/title/{json}`：custom.d 的一行（`z=true`，`split("/", 3)`；没有比例段 → `ratio=''`、
   *   `hasRatio=false`，回写时仍输出 3 段）。
   * 判别规则见 `splitRow`：4 段要求第 2 段是合法比例且第 4 段以 `{` 开头；否则试 3 段要求第 3 段以 `{` 开头。
   * （避免「custom 标题恰好形如 16:9 且 JSON 含 `/`」被误判成 4 段。）
   */
  static parseFileText(text: string): PresetParseResult {
    const r: PresetParseResult = new PresetParseResult();
    const line: string = PresetCodec.firstNonEmptyLine(text);
    if (line.length === 0) {
      r.error = '预设文本为空';
      return r;
    }
    const row: RowSplit = PresetCodec.splitRow(line);
    if (!row.ok) {
      r.error = row.error;
      return r;
    }
    const inner: PresetParseResult = PresetCodec.parseJsonString('', row.json);
    if (!inner.ok) {
      r.error = inner.error;
      return r;
    }
    // 行首前缀是权威值，覆盖 JSON 内的同名字段
    inner.preset.device = row.device;
    inner.preset.hasRatio = row.hasRatio;
    inner.preset.ratio = row.hasRatio ? row.ratio : '';
    inner.preset.title = row.title;
    inner.preset.rawJson = row.json;
    r.ok = true;
    r.error = '';
    r.preset = inner.preset;
    r.warnings = inner.warnings;
    return r;
  }

  /**
   * 按段数判别并切分 `.d` 行前缀（3 段 custom.d / 4 段 default.d）。
   * 手写 `String.split(sep, limit)` 语义（Java 保留最后一段余下全部内容；JS 的 split 会截断丢弃）。
   * 失败文案与 `XyPresetBridge.parseRow` 保持一致。
   */
  private static splitRow(line: string): RowSplit {
    const out: RowSplit = new RowSplit();
    const p4: Array<string> = PresetCodec.splitMax(line, 4);
    if (p4.length === 4) {
      const ratio4: string = p4[1].trim();
      const json4: string = p4[3].trim();
      if (MappingConst.RATIOS.indexOf(ratio4) >= 0 && json4.charAt(0) === '{') {
        const devText: string = p4[0].trim();
        if (!/^\d+$/.test(devText)) {
          out.error = `设备型号非法：${devText}`;
          return out;
        }
        const dev: number = Number.parseInt(devText, 10);
        if (dev < MappingConst.DEVICE_MIN || dev > MappingConst.DEVICE_MAX) {
          out.error = `设备型号越界：${dev}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}）`;
          return out;
        }
        out.ok = true;
        out.device = dev;
        out.ratio = ratio4;
        out.title = p4[2];
        out.json = p4[3];
        out.hasRatio = true;
        return out;
      }
    }
    const p3: Array<string> = PresetCodec.splitMax(line, 3);
    if (p3.length === 3 && p3[2].trim().charAt(0) === '{') {
      const devText: string = p3[0].trim();
      if (!/^\d+$/.test(devText)) {
        out.error = `设备型号非法：${devText}`;
        return out;
      }
      const dev: number = Number.parseInt(devText, 10);
      if (dev < MappingConst.DEVICE_MIN || dev > MappingConst.DEVICE_MAX) {
        out.error = `设备型号越界：${dev}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}）`;
        return out;
      }
      out.ok = true;
      out.device = dev;
      out.ratio = '';
      out.title = p3[1];
      out.json = p3[2];
      out.hasRatio = false;
      return out;
    }
    if (p4.length === 4) {
      const ratio4: string = p4[1].trim();
      if (MappingConst.RATIOS.indexOf(ratio4) < 0) {
        out.error = `宽高比非法：${ratio4}（合法 ${MappingConst.RATIOS.join(' / ')}）`;
        return out;
      }
    }
    const segCount: number = p4.length >= 4 ? p4.length : p3.length;
    out.error = `预设行格式非法：应为 device/ratio/title/{JSON} 或 device/title/{JSON}，实际 ${segCount} 段`;
    return out;
  }

  /** Java `String.split("/", maxParts)` 等价：最多切 maxParts-1 次，最后一段保留余下内容 */
  private static splitMax(line: string, maxParts: number): Array<string> {
    const out: Array<string> = [];
    let rest: string = line;
    for (let i = 0; i < maxParts - 1; i++) {
      const pos: number = rest.indexOf('/');
      if (pos < 0) {
        return out;
      }
      out.push(rest.substring(0, pos));
      rest = rest.substring(pos + 1);
    }
    out.push(rest);
    return out;
  }

  /**
   * 解析纯 JSON 预设（内置 rawfile 或 ParamsBean JSON）。
   * @param game 游戏包名兜底值：JSON 内若有 `game` 字段以 JSON 为准，没有时才用该参数
   *             （UI 常把文件名当作兜底传入）。传空串表示不兜底。
   * 键对象支持两种写法（其余字段一律进 extra）：
   * - 原始 schema：`{"attribute":{"onDown":{"type":1,"x":405,"y":1665}}}`
   * - 紧凑写法：`{"type":1,"x":405,"y":1665,"endX":-101,"keyCode":25}`
   */
  static parseJsonString(game: string, jsonText: string): PresetParseResult {
    const r: PresetParseResult = new PresetParseResult();
    const src: string = PresetCodec.stripBom(jsonText).trim();
    if (src.length === 0) {
      r.error = 'JSON 为空';
      return r;
    }
    let root: Record<string, Object>;
    try {
      const parsed: Object = JSON.parse(src) as Object;
      if (!PresetCodec.isPlainObject(parsed)) {
        r.error = 'JSON 根节点不是对象';
        return r;
      }
      root = parsed as Record<string, Object>;
    } catch (e) {
      r.error = `JSON 解析失败：${PresetCodec.errText(e)}`;
      return r;
    }

    const preset: MappingPreset = r.preset;
    preset.rawJson = src;

    // game：JSON 内的 game 字段（权威，通常是游戏包名）优先；缺省时才用调用方给的兜底名
    const gameInJson: string = PresetCodec.readString(root, F.ROOT_GAME);
    preset.game = gameInJson.length > 0 ? gameInJson : game;

    const deviceInJson: number | null = PresetCodec.readNumber(root, F.ROOT_DEVICE);
    preset.device = deviceInJson === null ? MappingConst.DEFAULT_DEVICE : deviceInJson;
    if (preset.device < MappingConst.DEVICE_MIN || preset.device > MappingConst.DEVICE_MAX) {
      r.error = `设备型号越界：${preset.device}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}）`;
      return r;
    }

    const ratioInJson: string = PresetCodec.readString(root, F.ROOT_RATIO);
    preset.ratio = ratioInJson.length > 0 ? ratioInJson : MappingConst.DEFAULT_RATIO;
    if (MappingConst.RATIOS.indexOf(preset.ratio) < 0) {
      r.error = `宽高比非法：${preset.ratio}（合法 ${MappingConst.RATIOS.join(' / ')}）`;
      return r;
    }

    preset.title = PresetCodec.readString(root, F.ROOT_TITLE);

    const keysVal: Object | null = PresetCodec.getField(root, F.ROOT_KEYS);
    if (keysVal === null) {
      r.error = '缺少 keys 数组';
      return r;
    }
    if (!Array.isArray(keysVal)) {
      r.error = 'keys 字段不是数组';
      return r;
    }
    const arr: Array<Object> = keysVal as Array<Object>;
    if (arr.length === 0) {
      r.warnings.push('预设不含任何键位（keys 为空数组）');
    }
    for (let i = 0; i < arr.length; i++) {
      const key: MappingKey | null = PresetCodec.parseOneKey(r, arr[i], i);
      if (key === null) {
        return r;
      }
      preset.keys.push(key);
    }
    r.ok = true;
    r.error = '';
    return r;
  }

  // ---------------------------------------------------------------- 序列化

  /**
   * 回写为 `.d` 文本行（不含行尾换行符）：
   * `hasRatio=false`（3 段 custom.d 来源）→ `device/title/{JSON}`；否则 `device/ratio/title/{JSON}`。
   */
  static serialize(preset: MappingPreset): string {
    const jsonText: string = PresetCodec.buildJsonText(preset);
    const device: string = PresetCodec.writeNumber(preset.device);
    if (!preset.hasRatio) {
      return `${device}/${preset.title}/${jsonText}`;
    }
    const ratio: string = preset.ratio.length > 0 ? preset.ratio : MappingConst.DEFAULT_RATIO;
    return `${device}/${ratio}/${preset.title}/${jsonText}`;
  }

  // ---------------------------------------------------------------- 键名

  /** 设备键码 -> 可读名（复用 protocol/HjKeyEvent 的 HjKeyCode 名称表；0 表示未绑定） */
  static keyDisplayName(keyRaw: number): string {
    if (keyRaw === MappingConst.KEY_RAW_UNBOUND) {
      return MappingConst.KEY_NAME_UNBOUND;
    }
    return HjKeyCode.nameOf(keyRaw);
  }

  // ---------------------------------------------------------------- 解析内部实现

  private static parseOneKey(r: PresetParseResult, raw: Object, index: number): MappingKey | null {
    if (!PresetCodec.isPlainObject(raw)) {
      r.error = `keys[${index}] 不是对象`;
      return null;
    }
    const obj: Record<string, Object> = raw as Record<string, Object>;

    // 1) 定位 onDown：优先原始 schema 的 attribute.onDown，退化到平铺写法
    let attribute: Record<string, Object> | null = null;
    const attrVal: Object | null = PresetCodec.getField(obj, F.ATTRIBUTE);
    if (attrVal !== null) {
      if (!PresetCodec.isPlainObject(attrVal)) {
        r.error = `keys[${index}].attribute 不是对象`;
        return null;
      }
      attribute = attrVal as Record<string, Object>;
    }
    let onDown: Record<string, Object> | null = null;
    if (attribute !== null) {
      const odVal: Object | null = PresetCodec.getField(attribute, F.ON_DOWN);
      if (odVal !== null) {
        if (!PresetCodec.isPlainObject(odVal)) {
          r.error = `keys[${index}].attribute.onDown 不是对象`;
          return null;
        }
        onDown = odVal as Record<string, Object>;
      }
    }
    const src: Record<string, Object> = onDown !== null ? onDown : obj;

    // 2) 必要字段：type / x / y
    const typeN: number | null = PresetCodec.readNumber(src, F.TYPE);
    if (typeN === null) {
      r.error = `keys[${index}] 缺少字段 type`;
      return null;
    }
    const xN: number | null = PresetCodec.readNumber(src, F.X);
    if (xN === null) {
      r.error = `keys[${index}] 缺少字段 x`;
      return null;
    }
    const yN: number | null = PresetCodec.readNumber(src, F.Y);
    if (yN === null) {
      r.error = `keys[${index}] 缺少字段 y`;
      return null;
    }

    // 3) 坐标校验（虚拟坐标系，含 5% 容差；见 MappingConst.COORD_TOLERANCE_RATIO）
    const maxX: number = MappingConst.VIRTUAL_WIDTH * (1 + MappingConst.COORD_TOLERANCE_RATIO);
    const maxY: number = MappingConst.VIRTUAL_HEIGHT * (1 + MappingConst.COORD_TOLERANCE_RATIO);
    if (xN < 0 || xN > maxX || yN < 0 || yN > maxY) {
      r.error = `keys[${index}] 坐标越界：(${xN},${yN})，合法 x∈[0,${maxX}] y∈[0,${maxY}]`;
      return null;
    }
    if (xN > MappingConst.VIRTUAL_WIDTH || yN > MappingConst.VIRTUAL_HEIGHT) {
      r.warnings.push(`keys[${index}] 坐标溢出虚拟屏：(${xN},${yN})，已按原值保留`);
    }

    // 4) 第二点 endX/endY：缺省按 Gson 语义 = 0（EventAttribute 的 int 默认值），不是编辑器哨兵 -101
    //    （-101 / -100 / -2 只作为显式值原样保留；-2 来自 LocalMUtman:195-204 的吃鸡视角哨兵，Issue #40）
    const endXIn: number | null = PresetCodec.readNumber(src, F.END_X);
    const endX: number = endXIn === null ? MappingConst.END_X_DEFAULT : endXIn;
    if (endX !== MappingConst.END_X_SINGLE_POINT && endX !== MappingConst.END_X_FIRE_CIRCLE &&
      endX !== MappingConst.END_X_VIEW_SENTINEL) {
      if (endX < 0 || endX > maxX) {
        r.error = `keys[${index}] 第二点 endX 越界：${endX}`;
        return null;
      }
    }
    const endYIn: number | null = PresetCodec.readNumber(src, F.END_Y);
    const endY: number = endYIn === null ? MappingConst.END_Y_DEFAULT : endYIn;
    if (endY < 0 || endY > maxY) {
      r.error = `keys[${index}] 第二点 endY 越界：${endY}`;
      return null;
    }

    // 5) 键码与 id
    let keyRawIn: number | null = PresetCodec.readNumber(obj, F.KEY_CODE);
    if (keyRawIn === null) {
      keyRawIn = PresetCodec.readNumber(obj, F.KEY_RAW);
    }
    const keyRaw: number = keyRawIn === null ? MappingConst.KEY_RAW_UNBOUND : keyRawIn;
    const idIn: number | null = PresetCodec.readNumber(obj, F.ID);

    const key: MappingKey = new MappingKey();
    key.id = idIn === null ? index + 1 : idIn;
    key.type = typeN;
    key.keyRaw = keyRaw;
    key.keyName = PresetCodec.keyDisplayName(keyRaw);
    key.x = xN;
    key.y = yN;
    key.extra = PresetCodec.buildExtra(obj, onDown, endX, endY);

    // 6) 非致命提示
    if (!PresetCodec.isKnownType(typeN)) {
      r.warnings.push(`keys[${index}] 未收录的控件类型 type=${typeN}（见 docs/03 §3.1）`);
    }
    if (key.keyName === MappingConst.KEY_NAME_UNBOUND) {
      r.warnings.push(`keys[${index}] 未绑定按键（keyCode=0）`);
    } else if (key.keyName.startsWith('#')) {
      r.warnings.push(`keys[${index}] 未收录的键码 keyCode=${keyRaw}`);
    }
    return key;
  }

  /**
   * 把键对象里「未提升为 MappingKey 字段」的内容收进 extra（无损）。
   * 结构：`{"attribute":{"onDown":{endX,endY,...},"onUp":{...}},"devType":0,"entity":"key",...}`
   */
  private static buildExtra(obj: Record<string, Object>, onDown: Record<string, Object> | null,
    endX: number, endY: number): string {
    const out: Record<string, Object> = {};
    // 顶层其他字段（id/keyCode/type/x/y/endX/endY 已提升或另行重建）
    const names: Array<string> = Object.keys(obj);
    for (let i = 0; i < names.length; i++) {
      const n: string = names[i];
      if (n === F.ATTRIBUTE || n === F.ID || n === F.KEY_CODE || n === F.KEY_RAW || n === F.TYPE ||
        n === F.X || n === F.Y || n === F.END_X || n === F.END_Y) {
        continue;
      }
      out[n] = obj[n];
    }
    // attribute：保留 onDown/onUp 之外的全部子字段
    const attrOut: Record<string, Object> = {};
    const attrVal: Object | null = PresetCodec.getField(obj, F.ATTRIBUTE);
    if (attrVal !== null && PresetCodec.isPlainObject(attrVal)) {
      const attrIn: Record<string, Object> = attrVal as Record<string, Object>;
      const aNames: Array<string> = Object.keys(attrIn);
      for (let i = 0; i < aNames.length; i++) {
        const n: string = aNames[i];
        if (n === F.ON_DOWN || n === F.ON_UP) {
          continue;
        }
        attrOut[n] = attrIn[n];
      }
      const upVal: Object | null = PresetCodec.getField(attrIn, F.ON_UP);
      if (upVal !== null) {
        attrOut[F.ON_UP] = upVal;
      }
    }
    // onDown：只留第二点等非提升字段（type/x/y 已提升为 MappingKey 字段）
    const downOut: Record<string, Object> = {};
    if (onDown !== null) {
      const dNames: Array<string> = Object.keys(onDown);
      for (let i = 0; i < dNames.length; i++) {
        const n: string = dNames[i];
        if (n === F.TYPE || n === F.X || n === F.Y) {
          continue;
        }
        downOut[n] = onDown[n];
      }
    }
    downOut[F.END_X] = endX;
    downOut[F.END_Y] = endY;
    attrOut[F.ON_DOWN] = downOut;
    out[F.ATTRIBUTE] = attrOut;
    return PresetCodec.writeObject(out);
  }

  // ---------------------------------------------------------------- 序列化内部实现

  private static buildJsonText(preset: MappingPreset): string {
    const out: Record<string, Object> = {};
    // 以 rawJson 为底板，保留 direction / mouse / 其他未知顶层字段
    const base: Record<string, Object> | null = PresetCodec.parseObjectOrNull(preset.rawJson);
    if (base !== null) {
      const names: Array<string> = Object.keys(base);
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (n === F.ROOT_KEYS || F.META.indexOf(n) >= 0) {
          continue;
        }
        out[n] = base[n];
      }
    }
    const keys: Array<Object> = [];
    for (let i = 0; i < preset.keys.length; i++) {
      keys.push(PresetCodec.buildKeyObject(preset.keys[i]));
    }
    out[F.ROOT_KEYS] = keys;
    return PresetCodec.writeObject(out);
  }

  private static buildKeyObject(key: MappingKey): Record<string, Object> {
    const out: Record<string, Object> = {};
    const extra: Record<string, Object> | null = PresetCodec.parseObjectOrNull(key.extra);
    let attrIn: Record<string, Object> | null = null;
    if (extra !== null) {
      const names: Array<string> = Object.keys(extra);
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (n === F.ATTRIBUTE) {
          continue;
        }
        out[n] = extra[n];
      }
      const attrVal: Object | null = PresetCodec.getField(extra, F.ATTRIBUTE);
      if (attrVal !== null && PresetCodec.isPlainObject(attrVal)) {
        attrIn = attrVal as Record<string, Object>;
      }
    }
    const attrOut: Record<string, Object> = {};
    const downOut: Record<string, Object> = {};
    if (attrIn !== null) {
      const aNames: Array<string> = Object.keys(attrIn);
      for (let i = 0; i < aNames.length; i++) {
        const n: string = aNames[i];
        if (n === F.ON_DOWN) {
          continue;
        }
        attrOut[n] = attrIn[n];
      }
      const odVal: Object | null = PresetCodec.getField(attrIn, F.ON_DOWN);
      if (odVal !== null && PresetCodec.isPlainObject(odVal)) {
        const odIn: Record<string, Object> = odVal as Record<string, Object>;
        const dNames: Array<string> = Object.keys(odIn);
        for (let i = 0; i < dNames.length; i++) {
          const n: string = dNames[i];
          downOut[n] = odIn[n];
        }
      }
    }
    downOut[F.TYPE] = key.type;
    downOut[F.X] = key.x;
    downOut[F.Y] = key.y;
    if (PresetCodec.getField(downOut, F.END_X) === null) {
      // 缺省按 Gson 语义 0（不再写编辑器哨兵 -101）
      downOut[F.END_X] = MappingConst.END_X_DEFAULT;
    }
    if (PresetCodec.getField(downOut, F.END_Y) === null) {
      downOut[F.END_Y] = MappingConst.END_Y_DEFAULT;
    }
    attrOut[F.ON_DOWN] = downOut;
    out[F.ATTRIBUTE] = attrOut;
    out[F.ID] = key.id;
    out[F.KEY_CODE] = key.keyRaw;
    return out;
  }

  // ---------------------------------------------------------------- JSON 值读写

  /** 紧凑 + 键名升序输出对象（与出厂 `.d` 的序列化风格一致） */
  private static writeObject(obj: Record<string, Object>): string {
    const names: Array<string> = Object.keys(obj);
    names.sort();
    let s: string = '{';
    for (let i = 0; i < names.length; i++) {
      if (i > 0) {
        s += ',';
      }
      s += PresetCodec.quote(names[i]);
      s += ':';
      s += PresetCodec.writeValue(PresetCodec.getField(obj, names[i]));
    }
    return s + '}';
  }

  private static writeValue(v: Object | null): string {
    if (v === null || v === undefined) {
      return 'null';
    }
    const kind: string = typeof v;
    if (kind === 'string') {
      return PresetCodec.quote(v as string);
    }
    if (kind === 'number') {
      return PresetCodec.writeNumber(v as number);
    }
    if (kind === 'boolean') {
      return (v as boolean) ? 'true' : 'false';
    }
    if (Array.isArray(v)) {
      const a: Array<Object> = v as Array<Object>;
      let s: string = '[';
      for (let i = 0; i < a.length; i++) {
        if (i > 0) {
          s += ',';
        }
        s += PresetCodec.writeValue(a[i]);
      }
      return s + ']';
    }
    return PresetCodec.writeObject(v as Record<string, Object>);
  }

  private static writeNumber(n: number): string {
    if (!Number.isFinite(n)) {
      return '0';
    }
    return n.toString();
  }

  /** JSON 字符串字面量（保留非 ASCII 原字符，与出厂样本一致不做 \u 转义） */
  private static quote(s: string): string {
    let out: string = '"';
    for (let i = 0; i < s.length; i++) {
      const c: string = s.charAt(i);
      const code: number = s.charCodeAt(i);
      if (c === '"') {
        out += '\\"';
      } else if (c === '\\') {
        out += '\\\\';
      } else if (c === '\n') {
        out += '\\n';
      } else if (c === '\r') {
        out += '\\r';
      } else if (c === '\t') {
        out += '\\t';
      } else if (code < 0x20) {
        const hex: string = code.toString(16).toUpperCase();
        out += '\\u' + (hex.length < 4 ? '0000'.substring(hex.length) + hex : hex);
      } else {
        out += c;
      }
    }
    return out + '"';
  }

  /** 读对象成员；不存在 / undefined / null 一律返回 null */
  private static getField(obj: Record<string, Object>, name: string): Object | null {
    const raw: Object = obj[name];
    if (raw === undefined || raw === null) {
      return null;
    }
    return raw;
  }

  /** 读数值：接受 number，或纯数字字符串（手写 JSON 容错）；非法返回 null */
  private static readNumber(obj: Record<string, Object>, name: string): number | null {
    const v: Object | null = PresetCodec.getField(obj, name);
    if (v === null) {
      return null;
    }
    if (typeof v === 'number') {
      const n: number = v as number;
      return Number.isFinite(n) ? n : null;
    }
    if (typeof v === 'string') {
      const s: string = (v as string).trim();
      if (/^-?\d+(\.\d+)?$/.test(s)) {
        const n: number = Number.parseFloat(s);
        return Number.isFinite(n) ? n : null;
      }
    }
    return null;
  }

  /** 读字符串；不存在或非字符串返回空串 */
  private static readString(obj: Record<string, Object>, name: string): string {
    const v: Object | null = PresetCodec.getField(obj, name);
    if (v === null || typeof v !== 'string') {
      return '';
    }
    return v as string;
  }

  private static isPlainObject(v: Object | null): boolean {
    if (v === null || v === undefined) {
      return false;
    }
    if (Array.isArray(v)) {
      return false;
    }
    return typeof v === 'object';
  }

  private static parseObjectOrNull(text: string): Record<string, Object> | null {
    if (text === undefined || text === null || text.trim().length === 0) {
      return null;
    }
    try {
      const parsed: Object = JSON.parse(PresetCodec.stripBom(text)) as Object;
      if (!PresetCodec.isPlainObject(parsed)) {
        return null;
      }
      return parsed as Record<string, Object>;
    } catch (e) {
      return null;
    }
  }

  private static firstNonEmptyLine(text: string): string {
    if (text === undefined || text === null) {
      return '';
    }
    const normalized: string = PresetCodec.stripBom(text).replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: Array<string> = normalized.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length > 0) {
        return line;
      }
    }
    return '';
  }

  private static stripBom(text: string): string {
    if (text === undefined || text === null || text.length === 0) {
      return '';
    }
    if (text.charCodeAt(0) === 0xFEFF) {
      return text.substring(1);
    }
    return text;
  }

  private static errText(e: Object): string {
    if (e === null || e === undefined) {
      return '未知错误';
    }
    if (typeof e === 'string') {
      return e as string;
    }
    const err: Error = e as Error;
    return err.message === undefined ? `${e}` : err.message;
  }

  private static isKnownType(type: number): boolean {
    if (type >= MappingKeyType.NORMAL && type <= MappingKeyType.MACRO_UTMAN) {
      return true;
    }
    // 编辑器内部哨兵：重置映射 / 鼠标开关面板会写 1004 / 1005（docs/03 §1.3、§3.1 末）
    return type === 1004 || type === 1005;
  }
}
