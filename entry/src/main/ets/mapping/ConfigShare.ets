/**
 * 配置分享文本打包/解包（纯文本，不含 UI / 平台 API）。
 *
 * 设计目标：
 * 1. 文件格式对齐：分隔线内的正文就是原版 `.d` 一行（device/ratio/title/{json}）或纯 JSON，
 *    不添加自定义包装字段到正文，与原版解析器逐字节兼容。
 * 2. 本应用好友分享：附带中文标题、游戏、机型等可读信息；接收端只取分隔线内正文。
 * 3. 本应用导出的文本/文件可直接粘贴或导入本应用；Android 原版 App 的配置接收只有扫码/识图/口令
 *    （依赖登录云服务），没有本地文件导入入口；iOS 离线导入未核实。
 *
 * 注意：原版安卓/iOS 的「二维码分享 / 口令分享」是登录后走官方云服务的在线交换；
 * 本应用不伪造云端，离线分享使用系统分享/剪贴板/文件。
 */
import { MappingConst, MappingKey, MappingPreset } from './MappingTypes';
import { PresetCodec } from './PresetCodec';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { XyMotion, XyPoint } from '../protocol/XiaoyaoModel';

export const SHARE_BEGIN: string = '----- HANDJOY CONFIG BEGIN -----';
export const SHARE_END: string = '----- HANDJOY CONFIG END -----';
export const SHARE_FORMAT_D: string = 'd';
export const SHARE_FORMAT_JSON: string = 'json';
/** #137：外部文本（剪贴板/分享）硬上限：256K 字符。超过直接报错，不进入 replace/split 的重活。 */
export const MAX_SHARE_TEXT_CHARS: number = 256 * 1024;

export class ShareExtractResult {
  ok: boolean = false;
  payload: string = '';
  format: string = '';
  error: string = '';

  constructor(ok: boolean = false, payload: string = '', format: string = '', error: string = '') {
    this.ok = ok;
    this.payload = payload;
    this.format = format;
    this.error = error;
  }
}

export class ConfigShare {
  /** 把一份 MappingPreset 打包为可发给好友的多行分享文本；分隔线内的正文与安卓 `.d` 完全一致。 */
  static buildMessage(preset: MappingPreset, gameName: string = '', deviceLabel: string = ''): string {
    const payload: string = PresetCodec.serialize(preset);
    const title: string = ConfigShare.oneLine(preset.title.length > 0 ? preset.title : 'HandJoy 配置');
    const game: string = ConfigShare.oneLine(gameName.length > 0 ? gameName : preset.game);
    const device: string = ConfigShare.oneLine(deviceLabel.length > 0 ? deviceLabel : `机型 ${preset.device}`);
    const lines: Array<string> = [
      'HandJoy 键位配置',
      `方案：${title}`
    ];
    if (game.length > 0) {
      lines.push(`游戏：${game}`);
    }
    lines.push(`适用：${device} · ${preset.ratio.length > 0 ? preset.ratio : '未标比例'} · ${preset.keys.length} 个按键`);
    lines.push('格式：HandJoy .d（安卓原版兼容）');
    lines.push('');
    lines.push('把整段文字发给好友，在「选择方案 → 导入 / 接收配置」粘贴识别。');
    lines.push(preset.hasRatio
      ? '分隔线内是四段 .d 正文（default.d 格式）；原版 App 的二维码/口令分享依赖官方登录云服务，本应用不伪造。'
      : '分隔线内是三段 .d 正文（custom.d 格式）；原版 App 的二维码/口令分享依赖官方登录云服务，本应用不伪造。');
    lines.push('');
    lines.push(SHARE_BEGIN);
    lines.push(payload);
    lines.push(SHARE_END);
    lines.push('');
    return lines.join('\n');
  }

  /** 从剪贴板/聊天文本中取出正文并识别格式；返回失败时给出可读原因。 */
  static extract(raw: string): ShareExtractResult {
    if (raw.length > MAX_SHARE_TEXT_CHARS) {
      return new ShareExtractResult(false, '', '', '内容过大（超过 256K 字符），已拒绝解析');
    }
    const text: string = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n').trim();
    if (text.length === 0) {
      return new ShareExtractResult(false, '', '', '内容为空');
    }
    const beginAt: number = text.indexOf(SHARE_BEGIN);
    const endAt: number = text.indexOf(SHARE_END);
    if (beginAt >= 0 || endAt >= 0) {
      if (beginAt < 0 || endAt < 0 || endAt <= beginAt) {
        return new ShareExtractResult(false, '', '', '分享文本不完整：缺少开始或结束标记');
      }
      const inner: string = text.substring(beginAt + SHARE_BEGIN.length, endAt).trim();
      return ConfigShare.classify(inner);
    }
    return ConfigShare.classify(text);
  }

  /**
   * 判断正文并返回规范化的 payload；纯 JSON 保持原样；
   * `.d` 返回**全部**匹配行（用 `\n` 连接）——多行 default.d / custom.d 的选行由
   * `PresetCodec.parseFileTextAt` 按当前设备/比例完成（#125 A），不能只取首行。
   */
  private static classify(text: string): ShareExtractResult {
    const payload: string = text.trim();
    if (payload.length === 0) {
      return new ShareExtractResult(false, '', '', '内容为空');
    }
    if (ConfigShare.looksLikeJson(payload)) {
      return new ShareExtractResult(true, payload, SHARE_FORMAT_JSON, '');
    }
    const lines: Array<string> = payload.split('\n');
    const dLines: Array<string> = [];
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (ConfigShare.looksLikeDLine(line)) {
        dLines.push(line);
      }
    }
    if (dLines.length > 0) {
      return new ShareExtractResult(true, dLines.join('\n'), SHARE_FORMAT_D, '');
    }
    return new ShareExtractResult(false, '', '',
      '没有找到可识别的配置正文（需要 .d 文本或以 { 开头的 JSON）');
  }

  private static looksLikeJson(text: string): boolean {
    const s: string = text.trim();
    return s.startsWith('{') && s.endsWith('}');
  }

  private static looksLikeDLine(line: string): boolean {
    if (line.length < 12) {
      return false;
    }
    // 不能用只允许 `数字:数字` 的正则：MappingConst.RATIOS 还包含 `19.5:9`。
    // 按 PresetCodec 的分段合同判定：3 段 device/title/{json}（custom.d）或 4 段 device/ratio/title/{json}。
    const braceAt: number = line.indexOf('{');
    if (braceAt <= 0 || !line.endsWith('}')) {
      return false;
    }
    const prefix: string = line.substring(0, braceAt);
    if (!prefix.endsWith('/')) {
      return false;
    }
    const parts: Array<string> = prefix.substring(0, prefix.length - 1).split('/');
    if (parts.length !== 2 && parts.length !== 3) {
      return false;
    }
    if (!/^\d+$/.test(parts[0])) {
      return false;
    }
    // 与 PresetCodec.splitRow 同一合同：title 允许为空（设备已识别时 UI 有默认名）。
    if (parts.length === 3) {
      return MappingConst.RATIOS.indexOf(parts[1].trim()) >= 0;
    }
    return true;
  }

  private static oneLine(text: string): string {
    return text.replace(/\r?\n/g, ' ').trim();
  }

  // ---------------------------------------------------------------- #126 我的配置分享/导出

  /**
   * 把一份「我的配置」（`EditMapping`，编辑器/本地副本的可编辑模型）转成可分享/导出的
   * `MappingPreset`，供 `buildMessage`/`PresetCodec.serialize` 产出标准 `.d` 文本。
   *
   * 字段对齐依据：`protocol/XyPresetBridge.ets` 的 `buildKey`/`buildDirection`/`buildMouse`/
   * `buildMotion`（JSON → `XyConfig` 的权威解码器，已逐字段核对 `acd.java`/`aca.java`/`acf.java`/
   * `ace.java`）——这里按字段名原样镜像回写，保证「编辑器模型 → 分享 JSON → 再被
   * `XyPresetBridge`/`EditCodec.fromPresetText` 解析」往返一致：
   * - 按键：`type/x/y` 提升为 `MappingKey` 字段；`endX/endY` 进 `attribute.onDown`；
   *   `freq/upmouse/r/mobaController/support.{switchKey,support1..4}/macroAttribute.macroId/points`
   *   原样写进 `attribute`（只在非默认值时写出，减少 JSON 体积，不影响解码——这些字段缺省值
   *   均按 0/空数组处理，和 `XyPresetBridge.readInt` 的缺省语义一致）。
   * - `direction`/`mouse`/`motions`：按根节点字段写进 `rawJson`，交给
   *   `PresetCodec.serialize`/`buildJsonText` 的「以 rawJson 为底板」机制随 keys 一起回写。
   * 已知限制：按键宏（type23 的 `macros` 库）与设备回读专用字段（`hasRDevice`/`periodRaw`/
   * `switchKeyDevice` 等）不参与分享——它们是本地写入细节，不是预设 JSON 契约的一部分。
   */
  static fromEditMapping(m: EditMapping): MappingPreset {
    const preset: MappingPreset = new MappingPreset();
    // `.d` 机型段只接受 1..8（PresetCodec.splitRow 校验）；我的配置在 D4 USB 下 deviceType=259，
    // 直接写进去自己都导不回来。按 DeviceCompat.PRESET_FAMILY_D4=3 的兼容族口径落到默认段 3。
    // 注意：不能 import common/DeviceHub（会把 UI/设备层依赖带进纯 mapping 自检）。
    preset.device = (m.deviceType >= MappingConst.DEVICE_MIN && m.deviceType <= MappingConst.DEVICE_MAX)
      ? m.deviceType : MappingConst.DEFAULT_DEVICE;
    preset.ratio = m.ratio;
    preset.hasRatio = MappingConst.RATIOS.indexOf(m.ratio) >= 0;
    preset.title = m.title;
    preset.game = m.game;
    const keys: Array<MappingKey> = [];
    for (let i = 0; i < m.controls.length; i++) {
      keys.push(ConfigShare.controlToMappingKey(m.controls[i], i));
    }
    preset.keys = keys;
    preset.rawJson = JSON.stringify(ConfigShare.buildRootExtras(m));
    return preset;
  }

  private static controlToMappingKey(c: EditControl, index: number): MappingKey {
    const key: MappingKey = new MappingKey();
    key.id = index + 1;
    key.type = c.type;
    key.keyRaw = c.keyRaw;
    key.keyName = PresetCodec.keyDisplayName(c.keyRaw);
    key.x = c.x;
    key.y = c.y;
    const attr: Record<string, Object> = {};
    if (c.freq !== 0) {
      attr['freq'] = c.freq;
    }
    if (c.upmouse !== 0) {
      attr['upmouse'] = c.upmouse;
    }
    if (c.r !== 0) {
      attr['r'] = c.r;
    }
    if (c.mobaController !== 0) {
      attr['mobaController'] = c.mobaController;
    }
    if (c.switchKey !== 0 || c.support1 !== 0 || c.support2 !== 0 || c.support3 !== 0 || c.support4 !== 0 ||
      c.deltaTime1 !== 0 || c.deltaTime2 !== 0 || c.deltaTime3 !== 0) {
      const sup: Record<string, Object> = {};
      sup['switchKey'] = c.switchKey;
      sup['support1'] = c.support1;
      sup['support2'] = c.support2;
      sup['support3'] = c.support3;
      sup['support4'] = c.support4;
      // #103/B4：type26 的三段延迟真实路径是 attribute.support.deltaTime1..3
      sup['deltaTime1'] = c.deltaTime1;
      sup['deltaTime2'] = c.deltaTime2;
      sup['deltaTime3'] = c.deltaTime3;
      attr['support'] = sup;
    }
    if (c.macroId !== 0) {
      const mac: Record<string, Object> = {};
      mac['macroId'] = c.macroId;
      attr['macroAttribute'] = mac;
    }
    // #105：多宏绑定（新基准 macroAttributes[]），保留上面的旧单数 macroAttribute 兼容
    if (c.macroIds.length > 0) {
      const macs: Array<Record<string, Object>> = [];
      for (let mi = 0; mi < c.macroIds.length; mi++) {
        const one: Record<string, Object> = {};
        one['macroId'] = c.macroIds[mi];
        macs.push(one);
      }
      attr['macroAttributes'] = macs;
    }
    if (c.points.length > 0) {
      const pts: Array<Record<string, Object>> = [];
      for (let i = 0; i < c.points.length; i++) {
        const p: XyPoint = c.points[i];
        const pt: Record<string, Object> = {};
        pt['x'] = p.x;
        pt['y'] = p.y;
        pts.push(pt);
      }
      attr['points'] = pts;
    }
    const down: Record<string, Object> = {};
    down['endX'] = c.endX;
    down['endY'] = c.endY;
    attr['onDown'] = down;
    const root: Record<string, Object> = {};
    root['attribute'] = attr;
    key.extra = JSON.stringify(root);
    return key;
  }

  /** direction / mouse / motions 根节点字段，字段名对齐 `XyPresetBridge` 解码器 */
  private static buildRootExtras(m: EditMapping): Record<string, Object> {
    const out: Record<string, Object> = {};
    if (m.direction !== null) {
      const dir: Record<string, Object> = {};
      dir['up'] = m.direction.up;
      dir['right'] = m.direction.right;
      dir['down'] = m.direction.down;
      dir['left'] = m.direction.left;
      dir['walk_on'] = m.direction.walkOn;
      dir['keycode_walk'] = m.direction.walkKey;
      const da: Record<string, Object> = {};
      da['centerX'] = m.direction.centerX;
      da['centerY'] = m.direction.centerY;
      da['radius'] = m.direction.r;
      dir['attribute'] = da;
      out['direction'] = dir;
    }
    if (m.mouse !== null) {
      const ms: Record<string, Object> = {};
      ms['centerX'] = m.mouse.centerX;
      ms['centerY'] = m.mouse.centerY;
      ms['moveSpeed'] = m.mouse.moveSpeed;
      // #106：resetTime（缺省 0 也写，保持 .d 往返完整）
      ms['resetTime'] = m.mouse.resetTime;
      const moOut: Record<string, Object> = {};
      moOut['attribute'] = ms;
      out['mouse'] = moOut;
    }
    if (m.motions.length > 0) {
      const motions: Array<Record<string, Object>> = [];
      for (let i = 0; i < m.motions.length; i++) {
        const mo: XyMotion = m.motions[i];
        const rec: Record<string, Object> = {};
        rec['motionId'] = mo.motionId;
        const ma: Record<string, Object> = {};
        ma['centerX'] = mo.centerX;
        ma['centerY'] = mo.centerY;
        ma['r'] = mo.r;
        ma['lock_run'] = mo.lockRun;
        rec['attribute'] = ma;
        motions.push(rec);
      }
      out['motions'] = motions;
    }
    // #100/#101：全局 config（repeatClickSwitch / supportFireSwitch）随 rawJson 透传
    if (m.repeatSwitch !== 0 || m.supportFireSwitch !== 0) {
      const gc: Record<string, Object> = {};
      gc['repeatClickSwitch'] = m.repeatSwitch;
      gc['supportFireSwitch'] = m.supportFireSwitch;
      out['globalConfigBean'] = gc;
    }
    return out;
  }
}
