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
import { MappingConst, MappingPreset } from './MappingTypes';
import { PresetCodec } from './PresetCodec';

export const SHARE_BEGIN: string = '----- HANDJOY CONFIG BEGIN -----';
export const SHARE_END: string = '----- HANDJOY CONFIG END -----';
export const SHARE_FORMAT_D: string = 'd';
export const SHARE_FORMAT_JSON: string = 'json';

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

  /** 判断正文并返回规范化的 payload；纯 JSON 保持原样，.d 只取第一条匹配行。 */
  private static classify(text: string): ShareExtractResult {
    const payload: string = text.trim();
    if (payload.length === 0) {
      return new ShareExtractResult(false, '', '', '内容为空');
    }
    if (ConfigShare.looksLikeJson(payload)) {
      return new ShareExtractResult(true, payload, SHARE_FORMAT_JSON, '');
    }
    const lines: Array<string> = payload.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (ConfigShare.looksLikeDLine(line)) {
        return new ShareExtractResult(true, line, SHARE_FORMAT_D, '');
      }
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
}
