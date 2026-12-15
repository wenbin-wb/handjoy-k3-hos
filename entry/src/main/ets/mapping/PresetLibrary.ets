/**
 * 内置预设库：从 `resources/rawfile/presets/<name>.json` 读取出厂预设。
 * 依赖显式传入 resourceManager（无 UI 耦合，非 UI 文件里不能用 getContext(this)）。
 *
 * 目录约定：`resources/rawfile/presets/<别名>.json`，<别名> 即 PresetMeta.name（如 pubgm / hyxd）。
 * 文件内容：`{"game":"<游戏包名>","device":3,"ratio":"16:9","title":"官方预设","keys":[...]}`
 */
import { resourceManager } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MappingPreset, PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';

/** 内置预设的摘要信息（列表页用，不必加载全部键位） */
export class PresetMeta {
  /** 预设名 = rawfile 文件名（不含 .json） */
  name: string = '';
  /** 预设标题（源 .d 第 3 段，如「官方预设」） */
  title: string = '';
  /** 游戏包名（如 com.tencent.tmgp.pubgm） */
  game: string = '';
  keyCount: number = 0;
}

export class PresetLibrary {
  /** rawfile 下的子目录 */
  static readonly DIR: string = 'presets';
  private static readonly SUFFIX: string = '.json';
  private static readonly DOMAIN: number = 0x0001;
  private static readonly TAG: string = 'PresetLibrary';
  /** getRawFileListSync 不可用/为空时的兜底清单（与本工程交付的 rawfile 保持一致） */
  private static readonly FALLBACK: Array<string> = ['pubgm', 'hyxd', 'cf', 'zjz', 'lx12'];

  /** 列出内置预设摘要（按文件名升序） */
  static async listBuiltin(rm: resourceManager.ResourceManager): Promise<Array<PresetMeta>> {
    const out: Array<PresetMeta> = [];
    if (rm === undefined || rm === null) {
      hilog.error(PresetLibrary.DOMAIN, PresetLibrary.TAG, 'listBuiltin: resourceManager 为空');
      return out;
    }
    const names: Array<string> = PresetLibrary.listNames(rm);
    for (let i = 0; i < names.length; i++) {
      const meta: PresetMeta | null = PresetLibrary.readMeta(rm, names[i]);
      if (meta !== null) {
        out.push(meta);
      }
    }
    return out;
  }

  /** 载入一个内置预设；name 为 rawfile 文件名（不含 .json） */
  static async loadBuiltin(rm: resourceManager.ResourceManager, name: string): Promise<PresetParseResult> {
    const r: PresetParseResult = new PresetParseResult();
    if (rm === undefined || rm === null) {
      r.error = 'resourceManager 为空';
      return r;
    }
    const safe: string = name === undefined || name === null ? '' : name.trim();
    if (safe.length === 0) {
      r.error = '预设名为空';
      return r;
    }
    // 只接受安全字符，杜绝 ../ 路径穿越
    if (!/^[A-Za-z0-9._-]+$/.test(safe)) {
      r.error = `预设名非法：${name}`;
      return r;
    }
    const text: string | null = PresetLibrary.readText(rm, `${PresetLibrary.DIR}/${safe}${PresetLibrary.SUFFIX}`);
    if (text === null) {
      r.error = `内置预设不存在或不可读：${safe}`;
      return r;
    }
    const parsed: PresetParseResult = PresetCodec.parseJsonString('', text);
    if (parsed.ok && parsed.preset.game.length === 0) {
      parsed.preset.game = safe;
    }
    return parsed;
  }

  // ---------------------------------------------------------------- 内部实现

  private static listNames(rm: resourceManager.ResourceManager): Array<string> {
    const out: Array<string> = [];
    try {
      const listed: Array<string> = rm.getRawFileListSync(PresetLibrary.DIR);
      for (let i = 0; i < listed.length; i++) {
        const n: string = listed[i];
        if (n.endsWith(PresetLibrary.SUFFIX)) {
          out.push(n.substring(0, n.length - PresetLibrary.SUFFIX.length));
        }
      }
      out.sort();
    } catch (e) {
      // 目录不存在 / 空目录会抛异常（@ohos.resourceManager 文档：目录内无文件时抛错）
      hilog.warn(PresetLibrary.DOMAIN, PresetLibrary.TAG,
        `getRawFileListSync(${PresetLibrary.DIR}) 失败，改用兜底清单：${PresetLibrary.errText(e)}`);
    }
    if (out.length === 0) {
      for (let i = 0; i < PresetLibrary.FALLBACK.length; i++) {
        out.push(PresetLibrary.FALLBACK[i]);
      }
    }
    return out;
  }

  private static readMeta(rm: resourceManager.ResourceManager, name: string): PresetMeta | null {
    const text: string | null = PresetLibrary.readText(rm, `${PresetLibrary.DIR}/${name}${PresetLibrary.SUFFIX}`);
    if (text === null) {
      hilog.warn(PresetLibrary.DOMAIN, PresetLibrary.TAG, `跳过不可读的内置预设：${name}`);
      return null;
    }
    const parsed: PresetParseResult = PresetCodec.parseJsonString('', text);
    if (!parsed.ok) {
      hilog.warn(PresetLibrary.DOMAIN, PresetLibrary.TAG, `跳过解析失败的内置预设 ${name}：${parsed.error}`);
      return null;
    }
    const preset: MappingPreset = parsed.preset;
    const meta: PresetMeta = new PresetMeta();
    meta.name = name;
    meta.title = preset.title;
    meta.game = preset.game;
    meta.keyCount = preset.keys.length;
    return meta;
  }

  private static readText(rm: resourceManager.ResourceManager, path: string): string | null {
    try {
      const bytes: Uint8Array = rm.getRawFileContentSync(path);
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      const text: string = decoder.decodeToString(bytes);
      // 去掉 UTF-8 BOM，避免 JSON.parse 因首字符 \uFEFF 失败
      return text.length > 0 && text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
    } catch (e) {
      hilog.error(PresetLibrary.DOMAIN, PresetLibrary.TAG, `读取 rawfile 失败 ${path}：${PresetLibrary.errText(e)}`);
      return null;
    }
  }

  private static errText(e: Object): string {
    if (e === null || e === undefined) {
      return '未知错误';
    }
    const err: Error = e as Error;
    return err.message === undefined ? `${e}` : err.message;
  }
}
