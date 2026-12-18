/**
 * 映射编辑器的本地持久化（应用沙箱文件，`@ohos.file.fs`）。
 *
 * 落盘位置：`<filesDir>/mappings/<name>.json`（每个映射一个文件；**不用 preferences 存大文本**，
 * preferences 值有大小上限且不适合多份映射的增删列表）。
 *
 * 文件格式（版本号 `v:1`，JSON 文本，UTF-8）：
 * ```
 * { "v": 1, "name": "<映射名>", "mapping": { ...EditMapping 全字段... } }
 * ```
 * 说明：
 * - `support` 是 `Uint8Array`，JSON 里落成 **4 个数字的数组**（`JSON.stringify` 对 TypedArray 会产出
 *   `{"0":0,...}` 这种对象，故显式转 `Array<number>`；读取时再按 4 字节回填并 `& 0xFF`）。
 * - `direction`/`mouse` 为 `null` 时落 `null`（保持"有无该控件"的语义，不用"字段缺失"表达）。
 * - 写入策略（#72）：**先写 `<name>.json.tmp` 再原子 rename 替换**；rename 失败时走
 *   `EditReplacePolicy` 的「备份旧档 → 替换 → 失败回滚」，绝不再先删旧档，也不回退直接写目标；
 *   只有写入成功才把新的 `updatedAt` 提交回内存模型（失败不污染指纹）。
 * - 文件名安全过滤见 `isValidName`/`nameError`：拒绝 `..`、`/`、`\`、前导 `.`、控制字符与
 *   `< > : " | ? *`，长度 1..64、不允许首尾空白、拒绝 `__` 前缀保留名（`__auto__` 等）——
 *   因此不存在路径穿越，也不会让用户存档与自动存档互相覆盖。
 * - `list()` 按 `updatedAt` **倒序**（同刻按名字升序），返回空数组而不是 null；跳过保留名文件。
 *
 * 生命周期：应用启动时（如 `EntryAbility.onCreate`）调一次 `EditStore.init(context.filesDir)`；
 * 未 init 时 `save/load/remove/list` 都是安全失败（返回 false/null/空数组 + 错误日志），不抛异常。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppLog } from './AppLog';
import { XyDirection, XyMotion, XyMouse, XyPoint } from '../protocol/XiaoyaoModel';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { XyOp } from '../protocol/XiaoyaoCodec';
import { MacroAction, MacroDef } from '../protocol/MacroModel';

/** 已保存映射的列表项（`list()` 用，不含全部控件数据，避免列表页把每份映射都完整解析） */
export class EditedMappingMeta {
  /** 文件名（不含 `.json`），`load`/`remove` 的入参 */
  name: string = '';
  /** 映射标题（`EditMapping.title`） */
  title: string = '';
  /** 数据描述（`EditMapping.desc`，安卓 save_data_description） */
  desc: string = '';
  /** 游戏包名（`EditMapping.game`） */
  game: string = '';
  /** 按键控件个数（`EditMapping.controls.length`） */
  controls: number = 0;
  /** 最后修改时间（毫秒时间戳） */
  updatedAt: number = 0;
  /** 映射保存时的目标机型（EditMapping.deviceType；K3=6，D4 USB=259）——按型号筛选/适用性提示用 */
  deviceType: number = 0;
}

/** 存储层常量（禁止裸数字/裸字符串散落） */
class EditStoreConst {
  /** 文件格式版本号（`v` 字段） */
  static readonly VERSION: number = 1;
  /** 子目录名：`<filesDir>/mappings` */
  static readonly DIR_NAME: string = 'mappings';
  /** 文件后缀 */
  static readonly SUFFIX: string = '.json';
  /** 临时文件后缀（先写它再改名） */
  static readonly TMP_SUFFIX: string = '.tmp';
  /** 映射名长度上限 */
  static readonly NAME_MAX: number = 64;
  /** `support` 固定 4 字节（`abw.e()`） */
  static readonly SUPPORT_LEN: number = 4;
  /** 日志分类（AppLog 的 tag 约定：conn/gatt/protocol/ui/biz） */
  static readonly TAG: string = 'biz';
  /** 路径分隔符 */
  static readonly SEP: string = '/';
  /** 异常退出/隐藏时的自动存档名（不出现在用户存档列表；Issue #20 对齐安卓 AutoSaved） */
  static readonly AUTO_NAME: string = '__auto__';
  /** 保留名前缀（`__auto__` 等内部名；用户存档名禁止以此开头，#72） */
  static readonly RESERVED_PREFIX: string = '__';
  /** 中文保留名「自动存档」（iOS 对齐 #82-2：禁止用户把配置命名为自动存档，避免与硬件自动槽位混淆） */
  static readonly AUTO_LABEL: string = '自动存档';
  /** 原子替换失败时的旧档备份后缀（先备份→替换→成功才清理；失败回滚备份，#72） */
  static readonly BAK_SUFFIX: string = '.bak';
}

// ═══════════════════════════════════════════════════════════════ 落盘 DTO（JSON 形状）
// 只用类 + 基础类型：ArkTS 禁无类型对象字面量，`JSON.stringify` 也需要明确的可枚举字段。

class EditPointDto {
  x: number = 0;
  y: number = 0;
}

class EditControlDto {
  uid: string = '';
  type: number = 1;
  keyRaw: number = 0;
  x: number = 0;
  y: number = 0;
  endX: number = 0;
  endY: number = 0;
  r: number = 0;
  freq: number = 0;
  upmouse: number = 0;
  mobaController: number = 0;
  switchKey: number = 0;
  macroId: number = 0;
  // #105：#105 多宏绑定（旧存档缺省 []）
  macroIds: Array<number> = [];
  /** #103：type26 三段延迟 */
  deltaTime1: number = 0;
  deltaTime2: number = 0;
  deltaTime3: number = 0;
  points: Array<EditPointDto> = [];
  label: string = '';
  // #3 设备回显字段（旧存档缺这些键时，fromJson 用类默认值），以及 type20 的 support1..4
  forceNoRepeat: boolean = false;
  periodRaw: number = -1;
  macroIndex: number = -1;
  /** #105：解码回显的多个宏槽位（旧存档缺省 []） */
  macroIndexes: Array<number> = [];
  macroValid: boolean = false;
  switchKeyDevice: number = -1;
  switchKeyMouseForm: boolean = false;
  hasRDevice: boolean = false;
  rDevice: number = 0;
  support1: number = 0;
  support2: number = 0;
  support3: number = 0;
  support4: number = 0;
}

class EditDirectionDto {
  up: number = 0;
  right: number = 0;
  down: number = 0;
  left: number = 0;
  centerX: number = 0;
  centerY: number = 0;
  r: number = 0;
  walkOn: number = 0;
  walkKey: number = 0;
  /** #3 设备回显（旧存档缺省 false/0） */
  hasRDevice: boolean = false;
  rDevice: number = 0;
}

class EditMouseDto {
  centerX: number = 0;
  centerY: number = 0;
  moveSpeed: number = 0;
  /** #106：resetTime（旧存档缺省 0） */
  resetTime: number = 0;
}

class EditMotionDto {
  motionId: number = 1;
  centerX: number = 0;
  centerY: number = 0;
  r: number = 0;
  lockRun: number = 0;
  /** #3 设备回显（旧存档缺省 false/0） */
  hasRDevice: boolean = false;
  rDevice: number = 0;
}

/** 宏动作落盘 DTO（字段名 = `MacroAction`；旧存档没有 `macros` → 空数组） */
class MacroActionDto {
  type: number = 101;
  x: number = 0;
  y: number = 0;
  endX: number = 0;
  endY: number = 0;
  delayMs: number = 0;
  durationMs: number = 0;
  startDurationMs: number = 0;
  endDurationMs: number = 0;
  slideDurationMs: number = 0;
  /** #96：循环宏第二遍过滤 flag（MacroKeyBean.cancelRepeat） */
  cancelRepeat: boolean = false;
}

/** 宏落盘 DTO（`MacroDef`；runMode 是 UI 元数据，不进 0x2100 字节） */
class MacroDefDto {
  macroId: number = 1;
  name: string = '';
  runMode: number = 1;
  actions: Array<MacroActionDto> = [];
}

class EditMappingDto {
  title: string = '';
  desc: string = '';
  game: string = '';
  deviceType: number = 6;
  // #5 设备画像（旧存档缺省 8/5/884/0，与 EditMapping 默认一致）
  firmwareMajor: number = 8;
  firmwareMinor: number = 5;
  firmwareGit: number = 884;
  strategyCode: number = 0;
  ratio: string = '16:9';
  gameId: number = 0;
  slot: number = 1;
  screenMin: number = 1080;
  direction: EditDirectionDto | null = null;
  mouse: EditMouseDto | null = null;
  motions: Array<EditMotionDto> = [];
  controls: Array<EditControlDto> = [];
  /** 按键宏库（旧存档缺省 []） */
  macros: Array<MacroDefDto> = [];
  repeatSwitch: number = 0;
  supportFireSwitch: number = 0;
  /** #52A 重复点击尾设备字节回显（旧存档缺省 -1） */
  repeatSwitchDevice: number = -1;
  support: Array<number> = [];
  updatedAt: number = 0;
}

class EditFileDto {
  v: number = EditStoreConst.VERSION;
  name: string = '';
  mapping: EditMappingDto = new EditMappingDto();
}

// ═══════════════════════════════════════════════════════════════ 读取用 JSON 形状
// 一律可选 + 允许 null：`JSON.parse` 遇到 `"field": null` 会真的给 null，而 `typeof null === 'object'`。

interface EditPointJson {
  x?: number | null;
  y?: number | null;
}

interface EditControlJson {
  uid?: string | null;
  type?: number | null;
  keyRaw?: number | null;
  x?: number | null;
  y?: number | null;
  endX?: number | null;
  endY?: number | null;
  r?: number | null;
  freq?: number | null;
  upmouse?: number | null;
  mobaController?: number | null;
  switchKey?: number | null;
  macroId?: number | null;
  macroIds?: Array<number> | null;
  deltaTime1?: number | null;
  deltaTime2?: number | null;
  deltaTime3?: number | null;
  points?: Array<EditPointJson> | null;
  label?: string | null;
  forceNoRepeat?: boolean | null;
  periodRaw?: number | null;
  macroIndex?: number | null;
  macroIndexes?: Array<number> | null;
  macroValid?: boolean | null;
  switchKeyDevice?: number | null;
  switchKeyMouseForm?: boolean | null;
  hasRDevice?: boolean | null;
  rDevice?: number | null;
  support1?: number | null;
  support2?: number | null;
  support3?: number | null;
  support4?: number | null;
}

interface EditDirectionJson {
  up?: number | null;
  right?: number | null;
  down?: number | null;
  left?: number | null;
  centerX?: number | null;
  centerY?: number | null;
  r?: number | null;
  walkOn?: number | null;
  walkKey?: number | null;
  hasRDevice?: boolean | null;
  rDevice?: number | null;
}

interface EditMouseJson {
  centerX?: number | null;
  centerY?: number | null;
  moveSpeed?: number | null;
  resetTime?: number | null;
}

interface EditMotionJson {
  motionId?: number | null;
  centerX?: number | null;
  centerY?: number | null;
  r?: number | null;
  lockRun?: number | null;
  hasRDevice?: boolean | null;
  rDevice?: number | null;
}

interface MacroActionJson {
  type?: number | null;
  x?: number | null;
  y?: number | null;
  endX?: number | null;
  endY?: number | null;
  delayMs?: number | null;
  durationMs?: number | null;
  startDurationMs?: number | null;
  endDurationMs?: number | null;
  slideDurationMs?: number | null;
  cancelRepeat?: boolean | null;
}

interface MacroDefJson {
  macroId?: number | null;
  name?: string | null;
  runMode?: number | null;
  actions?: Array<MacroActionJson> | null;
}

interface EditMappingJson {
  title?: string | null;
  desc?: string | null;
  game?: string | null;
  deviceType?: number | null;
  firmwareMajor?: number | null;
  firmwareMinor?: number | null;
  firmwareGit?: number | null;
  strategyCode?: number | null;
  ratio?: string | null;
  gameId?: number | null;
  slot?: number | null;
  screenMin?: number | null;
  direction?: EditDirectionJson | null;
  mouse?: EditMouseJson | null;
  motions?: Array<EditMotionJson> | null;
  controls?: Array<EditControlJson> | null;
  macros?: Array<MacroDefJson> | null;
  repeatSwitch?: number | null;
  supportFireSwitch?: number | null;
  repeatSwitchDevice?: number | null;
  support?: Array<number> | null;
  updatedAt?: number | null;
}

interface EditFileJson {
  v?: number | null;
  name?: string | null;
  mapping?: EditMappingJson | null;
}

/** 映射的本地 JSON 存储（静态工具类，无实例状态） */
export class EditStore {
  /** `<filesDir>/mappings`；init 之前为空串 */
  private static dirPath: string = '';
  /**
   * #135B：list() 的元数据缓存。列表在 PresetPage 的每次 build/applyFilter 中都会调用；
   * 之前每次都 fs.listFileSync + 逐个 readTextSync/JSON.parse（N 条存档 = N 次整档读盘）。
   * 缓存随 save/remove 失效（所有写路径都经过本类），外部不直接改文件。
   */
  private static listCache: Array<EditedMappingMeta> | null = null;

  private static invalidateListCache(): void {
    EditStore.listCache = null;
  }

  /**
   * 初始化（应用启动时调一次）。
   * @param filesDir `context.filesDir`（应用沙箱私有目录）
   */
  static init(filesDir: string): void {
    if (filesDir === undefined || filesDir === null) {
      AppLog.error(EditStoreConst.TAG, 'EditStore.init 失败：filesDir 为空');
      return;
    }
    const root: string = filesDir.trim();
    if (root.length === 0) {
      AppLog.error(EditStoreConst.TAG, 'EditStore.init 失败：filesDir 是空白串');
      return;
    }
    EditStore.dirPath = root + EditStoreConst.SEP + EditStoreConst.DIR_NAME;
    EditStore.listCache = null;
    if (EditStore.ensureDir()) {
      AppLog.info(EditStoreConst.TAG, `映射存储就绪（目录长度 ${EditStore.dirPath.length}）`);
    }
  }

  /** 当前存储目录（UI 展示/导出用；未 init 时为空串） */
  static directory(): string {
    return EditStore.dirPath;
  }

  /**
   * 列出已保存映射（按 `updatedAt` 倒序，同刻按名字升序）。
   * 单个文件损坏只跳过它并记日志，不影响其它映射；永不返回 null。
   */
  static list(): Array<EditedMappingMeta> {
    if (EditStore.listCache !== null) {
      return EditStore.listCache.slice();
    }
    const out: Array<EditedMappingMeta> = [];
    if (!EditStore.ensureDir()) {
      return out;
    }
    let names: Array<string> = [];
    try {
      names = fs.listFileSync(EditStore.dirPath);
    } catch (e) {
      AppLog.warn(EditStoreConst.TAG, `列出映射目录失败：${EditStore.errText(e)}`, e);
      return out;
    }
    for (let i = 0; i < names.length; i++) {
      const fileName: string = names[i];
      if (!fileName.endsWith(EditStoreConst.SUFFIX)) {
        continue;
      }
      const name: string = fileName.substring(0, fileName.length - EditStoreConst.SUFFIX.length);
      if (EditStore.isReservedName(name)) {
        continue; // 保留名（自动存档 __auto__ 等）不进入用户列表；自动存档另有「恢复自动存档」入口
      }
      const m: EditMapping | null = EditStore.load(name);
      if (m === null) {
        continue; // load 内部已记日志
      }
      const meta: EditedMappingMeta = new EditedMappingMeta();
      meta.name = name;
      meta.title = m.title;
      meta.desc = m.desc;
      meta.game = m.game;
      meta.controls = m.controls.length;
      meta.updatedAt = m.updatedAt;
      meta.deviceType = m.deviceType;
      out.push(meta);
    }
    out.sort((a: EditedMappingMeta, b: EditedMappingMeta): number => {
      if (b.updatedAt !== a.updatedAt) {
        return b.updatedAt - a.updatedAt;
      }
      return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0);
    });
    EditStore.listCache = out;
    return out.slice();
  }

  /**
   * 保存一份映射（同名覆盖）。
   * 副作用：**写入成功后**才把 `m.updatedAt` 刷新为本次时间（列表排序依据）。
   * #72：写入失败时 `m.updatedAt` 保持原值（否则 `JSON.stringify(mapping)` 指纹变化，
   * 原本干净的映射会被判 dirty，关闭时误弹「未保存的修改」）。
   * @returns true = 已写入；false = 名字非法 / 未 init / IO 失败（均已记日志，不抛异常）
   */
  static save(name: string, m: EditMapping): boolean {
    return EditStore.saveVia(name, m, EditStore.writeAtomic);
  }

  /**
   * 保存事务（#72；写入策略可注入，自检用假 writer 验证「失败不污染 updatedAt」）。
   * 序列化时用 `toJsonTextAt(name, m, stamp)` **不修改 m**；只有 writer 返回 true 才提交 `m.updatedAt`。
   */
  static saveVia(name: string, m: EditMapping,
    writer: (target: string, text: string) => boolean): boolean {
    const nameErr: string = EditStore.nameError(name);
    if (nameErr.length > 0) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝保存（${EditStore.safeRef(name)}）：${nameErr}`);
      return false;
    }
    if (m === undefined || m === null) {
      AppLog.warn(EditStoreConst.TAG, '映射为空，拒绝保存');
      return false;
    }
    if (!EditStore.ensureDir()) {
      return false;
    }
    return EditStore.saveTransaction(name, m, Date.now(), writer);
  }

  /**
   * 保存事务的纯核心（#72；自检可直接调用，不碰文件系统）：校验已由调用方完成。
   * 序列化时用 `toJsonTextAt(name, m, stamp)` **不修改 m**；只有 writer 返回 true 才提交 `m.updatedAt`。
   */
  static saveTransaction(name: string, m: EditMapping, stamp: number,
    writer: (target: string, text: string) => boolean): boolean {
    let text: string = '';
    try {
      text = EditStore.toJsonTextAt(name, m, stamp);
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `序列化映射失败（${EditStore.safeRef(name)}）：${EditStore.errText(e)}`, e);
      return false;
    }
    const target: string = EditStore.pathFor(name);
    if (!writer(target, text)) {
      // #72：不再「删旧档后直接写目标」；失败保持旧档与内存 updatedAt 原样
      AppLog.error(EditStoreConst.TAG, `写入映射失败，旧存档保持不变（${EditStore.safeRef(name)}）`);
      return false;
    }
    m.updatedAt = stamp;
    EditStore.invalidateListCache();
    AppLog.info(EditStoreConst.TAG,
      `映射已保存（${EditStore.safeRef(name)}，${m.controls.length} 控件，${text.length} 字符）`);
    return true;
  }

  /**
   * 原子写入：先写 `<name>.json.tmp`，再 rename 覆盖（`renameOver` 内部带备份回滚）。
   * 任何一步失败都保持旧目标文件不动，并清理临时文件。
   */
  private static writeAtomic(target: string, text: string): boolean {
    const tmp: string = target + EditStoreConst.TMP_SUFFIX;
    if (!EditStore.writeText(tmp, text)) {
      EditStore.tryRemove(tmp);
      return false;
    }
    if (EditStore.renameOver(tmp, target)) {
      return true;
    }
    EditStore.tryRemove(tmp);
    return false;
  }

  /** 写自动存档（异常退出/隐藏时；Issue #20）。不进入 list()，只供 EditorPage 恢复。 */
  static saveAuto(m: EditMapping): boolean {
    // #72 回归：自动存档名 __auto__ 本身是保留名，不能走 saveVia()（会先被 nameError 拒绝）。
    // 走内部写事务：跳过用户名的保留名校验，仍共用同一套 ensureDir / 写入 / updatedAt 提交逻辑。
    if (m === undefined || m === null) {
      AppLog.warn(EditStoreConst.TAG, '映射为空，拒绝保存');
      return false;
    }
    if (!EditStore.ensureDir()) {
      return false;
    }
    return EditStore.saveAutoTransaction(m, Date.now(), EditStore.writeAtomic);
  }

  /**
   * 自动存档的保存事务（纯核心，自检可直接传假 writer，不碰文件系统）。
   * 与用户保存共用 saveTransaction，唯一区别是**不经过** nameError 的保留名校验。
   */
  static saveAutoTransaction(m: EditMapping, stamp: number,
    writer: (target: string, text: string) => boolean): boolean {
    return EditStore.saveTransaction(EditStoreConst.AUTO_NAME, m, stamp, writer);
  }

  /** 读取自动存档；没有/损坏返回 null（不抛异常） */
  static loadAuto(): EditMapping | null {
    return EditStore.loadImpl(EditStoreConst.AUTO_NAME);
  }

  /** 删除自动存档（用户恢复/显式保存后调用） */
  static clearAuto(): boolean {
    return EditStore.removeImpl(EditStoreConst.AUTO_NAME);
  }

  /** 读取一份映射；文件不存在 / 名字非法 / 格式或版本不对 → null（并记日志） */
  static load(name: string): EditMapping | null {
    const nameErr: string = EditStore.nameError(name);
    if (nameErr.length > 0) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝读取（${EditStore.safeRef(name)}）：${nameErr}`);
      return null;
    }
    return EditStore.loadImpl(name);
  }

  private static loadImpl(name: string): EditMapping | null {
    if (EditStore.dirPath.length === 0) {
      AppLog.warn(EditStoreConst.TAG, 'EditStore 尚未 init(filesDir)，无法读取');
      return null;
    }
    const path: string = EditStore.pathFor(name);
    let text: string = '';
    try {
      if (!fs.accessSync(path)) {
        AppLog.warn(EditStoreConst.TAG, `映射不存在（${EditStore.safeRef(path)}）`);
        return null;
      }
      text = fs.readTextSync(path);
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `读取映射失败（${EditStore.safeRef(name)}）：${EditStore.errText(e)}`, e);
      return null;
    }
    const m: EditMapping | null = EditStore.fromJsonText(text);
    if (m === null) {
      AppLog.warn(EditStoreConst.TAG, `映射文件格式非法，已跳过（${EditStore.safeRef(path)}）`);
    }
    return m;
  }

  /** 删除一份映射；删到了 true，不存在/名字非法/IO 失败 false */
  static remove(name: string): boolean {
    const nameErr: string = EditStore.nameError(name);
    if (nameErr.length > 0) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝删除（${EditStore.safeRef(name)}）：${nameErr}`);
      return false;
    }
    return EditStore.removeImpl(name);
  }

  private static removeImpl(name: string): boolean {
    if (EditStore.dirPath.length === 0) {
      AppLog.warn(EditStoreConst.TAG, 'EditStore 尚未 init(filesDir)，无法删除');
      return false;
    }
    const path: string = EditStore.pathFor(name);
    try {
      if (!fs.accessSync(path)) {
        return false;
      }
      fs.unlinkSync(path);
      EditStore.invalidateListCache();
      AppLog.info(EditStoreConst.TAG, `映射已删除（${EditStore.safeRef(name)}）`);
      return true;
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `删除映射失败（${EditStore.safeRef(name)}）：${EditStore.errText(e)}`, e);
      return false;
    }
  }

  /** 是否保留名（`__` 前缀：自动存档 `__auto__` 等内部名，用户不可用作存档名，#72） */
  static isReservedName(name: string): boolean {
    return name !== undefined && name !== null &&
      (name.indexOf(EditStoreConst.RESERVED_PREFIX) === 0 || name === EditStoreConst.AUTO_LABEL);
  }

  /**
   * 映射名合法性（保存/读取/删除共用；也是 UI 输入框的校验依据）。
   * 拒绝：空串、超长（>64）、首尾空白、`..`、`/`、`\`、前导 `.`、控制字符与 `< > : " | ? *`，
   * 以及 `__` 前缀的保留名（`__auto__` 是自动存档名；让用户用它保存会当场被 clearAuto 删掉，Issue #72）。
   * 允许中文/空格（内部空格）/字母/数字/`_`/`-`/`(`/`)` 等文件名安全字符。
   * 需要具体原因给用户提示时用 `nameError()`。
   */
  static isValidName(name: string): boolean {
    return EditStore.nameError(name).length === 0;
  }

  /**
   * 映射名不合法原因（空串 = 合法）。UI 保存弹窗应直接展示该文案（`EditStore.isValidName` 只是其布尔封装）。
   */
  static nameError(name: string): string {
    if (name === undefined || name === null) {
      return '映射名不能为空';
    }
    if (name.length === 0) {
      return '映射名不能为空';
    }
    if (name.length > EditStoreConst.NAME_MAX) {
      return `映射名最长 ${EditStoreConst.NAME_MAX} 个字符`;
    }
    if (name !== name.trim()) {
      return '映射名首尾不能有空白';
    }
    if (name.indexOf('..') >= 0) {
      return '映射名不能包含 ..';
    }
    if (name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) {
      return '映射名不能包含 / 或 \\';
    }
    if (name.charAt(0) === '.') {
      return '映射名不能以 . 开头';
    }
    if (/[\u0000-\u001F\u007F<>:"|?*]/.test(name)) {
      return '映射名不能包含控制字符或 < > : " | ? *';
    }
    if (name === EditStoreConst.AUTO_LABEL) {
      return `「${EditStoreConst.AUTO_LABEL}」是保留名，请换一个名字`;
    }
    if (EditStore.isReservedName(name)) {
      return `以「${EditStoreConst.RESERVED_PREFIX}」开头的是保留名（如自动存档 ${EditStoreConst.AUTO_NAME}），请换一个名字`;
    }
    return '';
  }

  // ══════════════════════════════════════════════════════ JSON 文本 ↔ 模型（可单独测）

  /** 模型 → 落盘 JSON 文本（`save` 的纯函数部分；自检无需文件系统即可验证往返） */
  static toJsonText(name: string, m: EditMapping): string {
    return EditStore.toJsonTextAt(name, m, m.updatedAt);
  }

  /**
   * 同 `toJsonText`，但按给定 `updatedAt` 序列化且**不修改 `m`**（#72 保存事务用：
   * 写入成功后才把 stamp 提交到 `m.updatedAt`；任何失败路径都不污染内存模型）。
   */
  static toJsonTextAt(name: string, m: EditMapping, updatedAt: number): string {
    const file: EditFileDto = new EditFileDto();
    file.v = EditStoreConst.VERSION;
    file.name = name;
    file.mapping = EditStore.mappingToDto(m);
    file.mapping.updatedAt = updatedAt;
    return JSON.stringify(file);
  }

  /** 落盘 JSON 文本 → 模型；版本号不为 `v:1` 或根节点非法 → null */
  static fromJsonText(text: string): EditMapping | null {
    if (text === undefined || text === null || text.trim().length === 0) {
      AppLog.warn(EditStoreConst.TAG, 'JSON 文本为空');
      return null;
    }
    let root: EditFileJson | null = null;
    try {
      const parsed: Object = JSON.parse(text) as Object;
      if (!EditStore.isPlainObject(parsed)) {
        AppLog.warn(EditStoreConst.TAG, '映射文件根节点不是对象');
        return null;
      }
      root = parsed as EditFileJson;
    } catch (e) {
      AppLog.warn(EditStoreConst.TAG, `映射文件 JSON 解析失败：${EditStore.errText(e)}`, e);
      return null;
    }
    if (root === null) {
      return null;
    }
    const v: number = EditStore.readInt(root.v, -1);
    if (v !== EditStoreConst.VERSION) {
      AppLog.warn(EditStoreConst.TAG, `映射文件版本不支持：v=${v}（本实现只认 v=${EditStoreConst.VERSION}）`);
      return null;
    }
    const mj: EditMappingJson | null = EditStore.asMapping(root.mapping);
    if (mj === null) {
      AppLog.warn(EditStoreConst.TAG, '映射文件缺少 mapping 对象');
      return null;
    }
    return EditStore.mappingFromJson(mj);
  }

  // ══════════════════════════════════════════════════════ 内部：模型 ↔ DTO

  private static mappingToDto(m: EditMapping): EditMappingDto {
    const dto: EditMappingDto = new EditMappingDto();
    dto.title = m.title;
    dto.desc = m.desc;
    dto.game = m.game;
    dto.deviceType = m.deviceType;
    dto.firmwareMajor = m.firmwareMajor;
    dto.firmwareMinor = m.firmwareMinor;
    dto.firmwareGit = m.firmwareGit;
    dto.strategyCode = m.strategyCode;
    dto.ratio = m.ratio;
    dto.gameId = m.gameId;
    dto.slot = m.slot;
    dto.screenMin = m.screenMin;
    dto.repeatSwitch = m.repeatSwitch;
    dto.supportFireSwitch = m.supportFireSwitch;
    dto.repeatSwitchDevice = m.repeatSwitchDevice;
    dto.updatedAt = m.updatedAt;
    dto.support = EditStore.supportToArray(m.support);
    if (m.direction !== null) {
      const d: EditDirectionDto = new EditDirectionDto();
      d.up = m.direction.up;
      d.right = m.direction.right;
      d.down = m.direction.down;
      d.left = m.direction.left;
      d.centerX = m.direction.centerX;
      d.centerY = m.direction.centerY;
      d.r = m.direction.r;
      d.walkOn = m.direction.walkOn;
      d.walkKey = m.direction.walkKey;
      d.hasRDevice = m.direction.hasRDevice;
      d.rDevice = m.direction.rDevice;
      dto.direction = d;
    }
    if (m.mouse !== null) {
      const mo: EditMouseDto = new EditMouseDto();
      mo.centerX = m.mouse.centerX;
      mo.centerY = m.mouse.centerY;
      mo.moveSpeed = m.mouse.moveSpeed;
      mo.resetTime = m.mouse.resetTime;
      dto.mouse = mo;
    }
    for (let i = 0; i < m.motions.length; i++) {
      const src: XyMotion = m.motions[i];
      const e: EditMotionDto = new EditMotionDto();
      e.motionId = src.motionId;
      e.centerX = src.centerX;
      e.centerY = src.centerY;
      e.r = src.r;
      e.lockRun = src.lockRun;
      e.hasRDevice = src.hasRDevice;
      e.rDevice = src.rDevice;
      dto.motions.push(e);
    }
    for (let i = 0; i < m.controls.length; i++) {
      dto.controls.push(EditStore.controlToDto(m.controls[i]));
    }
    for (let i = 0; i < m.macros.length; i++) {
      dto.macros.push(EditStore.macroToDto(m.macros[i]));
    }
    return dto;
  }

  /** 宏 → DTO（动作字段一一对应，不做量化/换算） */
  private static macroToDto(m: MacroDef): MacroDefDto {
    const dto: MacroDefDto = new MacroDefDto();
    dto.macroId = m.macroId;
    dto.name = m.name;
    dto.runMode = m.runMode;
    for (let i = 0; i < m.actions.length; i++) {
      const src: MacroAction = m.actions[i];
      const a: MacroActionDto = new MacroActionDto();
      a.type = src.type;
      a.x = src.x;
      a.y = src.y;
      a.endX = src.endX;
      a.endY = src.endY;
      a.delayMs = src.delayMs;
      a.durationMs = src.durationMs;
      a.startDurationMs = src.startDurationMs;
      a.endDurationMs = src.endDurationMs;
      a.slideDurationMs = src.slideDurationMs;
      a.cancelRepeat = src.cancelRepeat;
      dto.actions.push(a);
    }
    return dto;
  }

  private static controlToDto(c: EditControl): EditControlDto {
    const dto: EditControlDto = new EditControlDto();
    dto.uid = c.uid;
    dto.type = c.type;
    dto.keyRaw = c.keyRaw;
    dto.x = c.x;
    dto.y = c.y;
    dto.endX = c.endX;
    dto.endY = c.endY;
    dto.r = c.r;
    dto.freq = c.freq;
    dto.upmouse = c.upmouse;
    dto.mobaController = c.mobaController;
    dto.switchKey = c.switchKey;
    dto.macroId = c.macroId;
    for (let j = 0; j < c.macroIds.length; j++) {
      dto.macroIds.push(c.macroIds[j]);
    }
    dto.deltaTime1 = c.deltaTime1;
    dto.deltaTime2 = c.deltaTime2;
    dto.deltaTime3 = c.deltaTime3;
    dto.label = c.label;
    dto.forceNoRepeat = c.forceNoRepeat;
    dto.periodRaw = c.periodRaw;
    dto.macroIndex = c.macroIndex;
    for (let j = 0; j < c.macroIndexes.length; j++) {
      dto.macroIndexes.push(c.macroIndexes[j]);
    }
    dto.macroValid = c.macroValid;
    dto.switchKeyDevice = c.switchKeyDevice;
    dto.switchKeyMouseForm = c.switchKeyMouseForm;
    dto.hasRDevice = c.hasRDevice;
    dto.rDevice = c.rDevice;
    dto.support1 = c.support1;
    dto.support2 = c.support2;
    dto.support3 = c.support3;
    dto.support4 = c.support4;
    for (let i = 0; i < c.points.length; i++) {
      const p: EditPointDto = new EditPointDto();
      p.x = c.points[i].x;
      p.y = c.points[i].y;
      dto.points.push(p);
    }
    return dto;
  }

  private static mappingFromJson(mj: EditMappingJson): EditMapping {
    // 先用类默认值建好（EditMapping 的字段初值即契约默认值），再逐字段覆盖已在文件里的值
    const m: EditMapping = new EditMapping();
    m.title = EditStore.readStr(mj.title, m.title);
    m.desc = EditStore.readStr(mj.desc, m.desc);
    m.game = EditStore.readStr(mj.game, m.game);
    m.deviceType = EditStore.readInt(mj.deviceType, m.deviceType);
    m.firmwareMajor = EditStore.readInt(mj.firmwareMajor, m.firmwareMajor);
    m.firmwareMinor = EditStore.readInt(mj.firmwareMinor, m.firmwareMinor);
    m.firmwareGit = EditStore.readInt(mj.firmwareGit, m.firmwareGit);
    m.strategyCode = EditStore.readInt(mj.strategyCode, m.strategyCode);
    m.ratio = EditStore.readStr(mj.ratio, m.ratio);
    m.gameId = EditStore.readInt(mj.gameId, m.gameId);
    m.slot = EditStore.readInt(mj.slot, m.slot);
    m.screenMin = EditStore.readInt(mj.screenMin, m.screenMin);
    m.repeatSwitch = EditStore.readInt(mj.repeatSwitch, m.repeatSwitch);
    m.supportFireSwitch = EditStore.readInt(mj.supportFireSwitch, m.supportFireSwitch);
    m.repeatSwitchDevice = EditStore.readInt(mj.repeatSwitchDevice, m.repeatSwitchDevice);
    m.updatedAt = EditStore.readInt(mj.updatedAt, m.updatedAt);
    m.support = EditStore.arrayToSupport(mj.support);
    const dirJson: EditDirectionJson | null = EditStore.asDirection(mj.direction);
    if (dirJson !== null) {
      m.direction = EditStore.directionFromJson(dirJson);
    }
    const mouseJson: EditMouseJson | null = EditStore.asMouse(mj.mouse);
    if (mouseJson !== null) {
      m.mouse = EditStore.mouseFromJson(mouseJson);
    }
    if (mj.motions !== undefined && mj.motions !== null) {
      if (!Array.isArray(mj.motions)) {
        AppLog.warn(EditStoreConst.TAG, 'motions 字段不是数组，已忽略');
      } else {
        const arr: Array<EditMotionJson> = mj.motions;
        for (let i = 0; i < arr.length; i++) {
          const one: EditMotionJson | null = EditStore.asMotion(arr[i]);
          if (one === null) {
            AppLog.warn(EditStoreConst.TAG, `motions[${i}] 不是对象，已跳过`);
            continue;
          }
          m.motions.push(EditStore.motionFromJson(one));
        }
      }
    }
    if (mj.controls !== undefined && mj.controls !== null) {
      if (!Array.isArray(mj.controls)) {
        AppLog.warn(EditStoreConst.TAG, 'controls 字段不是数组，已忽略');
      } else {
        const arr: Array<EditControlJson> = mj.controls;
        // 旧存档（v1 早期版本）：EditControl 没有 support1..4，只有 mapping.support 保存了 0x2011 尾包。
        // 若映射有非零 support 且尚未迁移过（首个 type20 控件缺 support1 键），把 mapping.support 迁到该控件。
        let legacySupport: Array<number> | null = null;
        let legacyDone: boolean = false;
        for (let i = 0; i < arr.length; i++) {
          const one: EditControlJson | null = EditStore.asControl(arr[i]);
          if (one === null) {
            AppLog.warn(EditStoreConst.TAG, `controls[${i}] 不是对象，已跳过`);
            continue;
          }
          if (!legacyDone && legacySupport === null && one.type === XyOp.TYPE_FIREKEY_SUPPORT &&
            one.support1 === undefined && EditStore.supportNonZero(m.support)) {
            legacySupport = EditStore.supportToArray(m.support);
            legacyDone = true;
          }
          m.controls.push(EditStore.controlFromJson(one, i, legacySupport));
        }
      }
    }
    // 按键宏库（#82）：旧存档没有 macros → 空数组；字段逐个带默认值，非对象条目跳过
    if (mj.macros !== undefined && mj.macros !== null) {
      if (!Array.isArray(mj.macros)) {
        AppLog.warn(EditStoreConst.TAG, 'macros 字段不是数组，已忽略');
      } else {
        const arr: Array<MacroDefJson> = mj.macros;
        for (let i = 0; i < arr.length; i++) {
          const one: MacroDefJson | null = EditStore.asMacro(arr[i]);
          if (one === null) {
            AppLog.warn(EditStoreConst.TAG, `macros[${i}] 不是对象，已跳过`);
            continue;
          }
          m.macros.push(EditStore.macroFromJson(one));
        }
      }
    }
    return m;
  }

  private static macroFromJson(mj: MacroDefJson): MacroDef {
    const m: MacroDef = new MacroDef();
    m.macroId = EditStore.readInt(mj.macroId, m.macroId);
    m.name = EditStore.readStr(mj.name, m.name);
    m.runMode = EditStore.readInt(mj.runMode, m.runMode);
    if (mj.actions !== undefined && mj.actions !== null) {
      if (!Array.isArray(mj.actions)) {
        AppLog.warn(EditStoreConst.TAG, 'macro.actions 字段不是数组，已忽略');
      } else {
        const arr: Array<MacroActionJson> = mj.actions;
        for (let i = 0; i < arr.length; i++) {
          const one: MacroActionJson | null = EditStore.asMacroAction(arr[i]);
          if (one === null) {
            AppLog.warn(EditStoreConst.TAG, `macro.actions[${i}] 不是对象，已跳过`);
            continue;
          }
          const a: MacroAction = new MacroAction();
          a.type = EditStore.readInt(one.type, a.type);
          a.x = EditStore.readInt(one.x, a.x);
          a.y = EditStore.readInt(one.y, a.y);
          a.endX = EditStore.readInt(one.endX, a.endX);
          a.endY = EditStore.readInt(one.endY, a.endY);
          a.delayMs = EditStore.readInt(one.delayMs, a.delayMs);
          a.durationMs = EditStore.readInt(one.durationMs, a.durationMs);
          a.startDurationMs = EditStore.readInt(one.startDurationMs, a.startDurationMs);
          a.endDurationMs = EditStore.readInt(one.endDurationMs, a.endDurationMs);
          a.slideDurationMs = EditStore.readInt(one.slideDurationMs, a.slideDurationMs);
          a.cancelRepeat = EditStore.readBool(one.cancelRepeat, a.cancelRepeat);
          m.actions.push(a);
        }
      }
    }
    return m;
  }

  private static controlFromJson(cj: EditControlJson, index: number,
    legacySupport: Array<number> | null = null): EditControl {
    const c: EditControl = new EditControl();
    // uid 缺失时按序号兜底，保证 UI 的 ForEach key 不会重复/为空
    c.uid = EditStore.readStr(cj.uid, `k${index + 1}`);
    c.type = EditStore.readInt(cj.type, c.type);
    c.keyRaw = EditStore.readInt(cj.keyRaw, c.keyRaw);
    c.x = EditStore.readInt(cj.x, c.x);
    c.y = EditStore.readInt(cj.y, c.y);
    c.endX = EditStore.readInt(cj.endX, c.endX);
    c.endY = EditStore.readInt(cj.endY, c.endY);
    c.r = EditStore.readInt(cj.r, c.r);
    c.freq = EditStore.readInt(cj.freq, c.freq);
    c.upmouse = EditStore.readInt(cj.upmouse, c.upmouse);
    c.mobaController = EditStore.readInt(cj.mobaController, c.mobaController);
    c.switchKey = EditStore.readInt(cj.switchKey, c.switchKey);
    c.macroId = EditStore.readInt(cj.macroId, c.macroId);
    c.macroIds = EditStore.readIntArray(cj.macroIds, c.macroIds);
    c.deltaTime1 = EditStore.readInt(cj.deltaTime1, c.deltaTime1);
    c.deltaTime2 = EditStore.readInt(cj.deltaTime2, c.deltaTime2);
    c.deltaTime3 = EditStore.readInt(cj.deltaTime3, c.deltaTime3);
    c.label = EditStore.readStr(cj.label, c.label);
    // #3 回显字段（旧存档缺字段 → 类默认值 -1/-1/false/0/false/0）
    c.forceNoRepeat = EditStore.readBool(cj.forceNoRepeat, c.forceNoRepeat);
    c.periodRaw = EditStore.readInt(cj.periodRaw, c.periodRaw);
    c.macroIndex = EditStore.readInt(cj.macroIndex, c.macroIndex);
    c.macroIndexes = EditStore.readIntArray(cj.macroIndexes, c.macroIndexes);
    c.macroValid = EditStore.readBool(cj.macroValid, c.macroValid);
    c.switchKeyDevice = EditStore.readInt(cj.switchKeyDevice, c.switchKeyDevice);
    c.switchKeyMouseForm = EditStore.readBool(cj.switchKeyMouseForm, c.switchKeyMouseForm);
    c.hasRDevice = EditStore.readBool(cj.hasRDevice, c.hasRDevice);
    c.rDevice = EditStore.readInt(cj.rDevice, c.rDevice);
    c.support1 = EditStore.readInt(cj.support1, legacySupport === null ? 0 : EditStore.arrAt(legacySupport, 0));
    c.support2 = EditStore.readInt(cj.support2, legacySupport === null ? 0 : EditStore.arrAt(legacySupport, 1));
    c.support3 = EditStore.readInt(cj.support3, legacySupport === null ? 0 : EditStore.arrAt(legacySupport, 2));
    c.support4 = EditStore.readInt(cj.support4, legacySupport === null ? 0 : EditStore.arrAt(legacySupport, 3));
    if (cj.points !== undefined && cj.points !== null) {
      if (!Array.isArray(cj.points)) {
        AppLog.warn(EditStoreConst.TAG, `controls[${index}].points 不是数组，已忽略`);
      } else {
        const pts: Array<EditPointJson> = cj.points;
        for (let j = 0; j < pts.length; j++) {
          const one: EditPointJson | null = EditStore.asPoint(pts[j]);
          if (one === null) {
            AppLog.warn(EditStoreConst.TAG, `controls[${index}].points[${j}] 不是对象，已跳过`);
            continue;
          }
          const p: XyPoint = new XyPoint();
          p.x = EditStore.readInt(one.x, 0);
          p.y = EditStore.readInt(one.y, 0);
          c.points.push(p);
        }
      }
    }
    return c;
  }

  private static directionFromJson(dj: EditDirectionJson): XyDirection {
    const d: XyDirection = new XyDirection();
    d.up = EditStore.readInt(dj.up, d.up);
    d.right = EditStore.readInt(dj.right, d.right);
    d.down = EditStore.readInt(dj.down, d.down);
    d.left = EditStore.readInt(dj.left, d.left);
    d.centerX = EditStore.readInt(dj.centerX, d.centerX);
    d.centerY = EditStore.readInt(dj.centerY, d.centerY);
    d.r = EditStore.readInt(dj.r, d.r);
    d.walkOn = EditStore.readInt(dj.walkOn, d.walkOn);
    d.walkKey = EditStore.readInt(dj.walkKey, d.walkKey);
    // #3：回显字段持久化（旧存档缺字段 → false/0）
    d.hasRDevice = EditStore.readBool(dj.hasRDevice, d.hasRDevice);
    d.rDevice = EditStore.readInt(dj.rDevice, d.rDevice);
    return d;
  }

  private static mouseFromJson(moj: EditMouseJson): XyMouse {
    const m: XyMouse = new XyMouse();
    m.centerX = EditStore.readInt(moj.centerX, m.centerX);
    m.centerY = EditStore.readInt(moj.centerY, m.centerY);
    m.moveSpeed = EditStore.readInt(moj.moveSpeed, m.moveSpeed);
    m.resetTime = EditStore.readInt(moj.resetTime, m.resetTime);
    return m;
  }

  private static motionFromJson(moj: EditMotionJson): XyMotion {
    const m: XyMotion = new XyMotion();
    m.motionId = EditStore.readInt(moj.motionId, m.motionId);
    m.centerX = EditStore.readInt(moj.centerX, m.centerX);
    m.centerY = EditStore.readInt(moj.centerY, m.centerY);
    m.r = EditStore.readInt(moj.r, m.r);
    m.lockRun = EditStore.readInt(moj.lockRun, m.lockRun);
    // #3：回显字段持久化（旧存档缺字段 → false/0）
    m.hasRDevice = EditStore.readBool(moj.hasRDevice, m.hasRDevice);
    m.rDevice = EditStore.readInt(moj.rDevice, m.rDevice);
    return m;
  }

  /** 读布尔：缺省/null/非 boolean 一律给默认（旧存档缺字段用默认值） */
  private static readBool(v: boolean | null | undefined, def: boolean): boolean {
    if (v === undefined || v === null) {
      return def;
    }
    if (typeof v !== 'boolean') {
      return def;
    }
    return v as boolean;
  }

  /** 数组取值：越界/缺省返回 0 */
  private static arrAt(arr: Array<number>, index: number): number {
    if (index < 0 || index >= arr.length) {
      return 0;
    }
    return EditStore.readInt(arr[index], 0);
  }

  /** support 是否含非零字节（旧存档迁移判定用） */
  private static supportNonZero(src: Uint8Array): boolean {
    for (let i = 0; i < src.length && i < EditStoreConst.SUPPORT_LEN; i++) {
      if ((src[i] & 0xFF) !== 0) {
        return true;
      }
    }
    return false;
  }

  private static supportToArray(src: Uint8Array): Array<number> {
    const out: Array<number> = [];
    for (let i = 0; i < EditStoreConst.SUPPORT_LEN; i++) {
      out.push(i < src.length ? src[i] & 0xFF : 0);
    }
    return out;
  }

  private static arrayToSupport(src: Array<number> | null | undefined): Uint8Array {
    const out: Uint8Array = new Uint8Array(EditStoreConst.SUPPORT_LEN);
    if (src === undefined || src === null || !Array.isArray(src)) {
      return out;
    }
    const arr: Array<number> = src;
    for (let i = 0; i < EditStoreConst.SUPPORT_LEN; i++) {
      if (i < arr.length) {
        const n: number = EditStore.readInt(arr[i], 0);
        out[i] = n & 0xFF;
      }
    }
    return out;
  }

  // ══════════════════════════════════════════════════════ 内部：文件 IO

  private static ensureDir(): boolean {
    if (EditStore.dirPath.length === 0) {
      AppLog.error(EditStoreConst.TAG, 'EditStore 尚未 init(filesDir)');
      return false;
    }
    try {
      if (!fs.accessSync(EditStore.dirPath)) {
        fs.mkdirSync(EditStore.dirPath);
      }
      return true;
    } catch (e) {
      AppLog.error(EditStoreConst.TAG,
        `创建映射目录失败（目录长度 ${EditStore.dirPath.length}）：${EditStore.errText(e)}`, e);
      return false;
    }
  }

  private static pathFor(name: string): string {
    return EditStore.dirPath + EditStoreConst.SEP + name + EditStoreConst.SUFFIX;
  }

  /**
   * 覆盖式改名（#72）：先尝试原子 rename（POSIX 下覆盖是原子的）；失败时走 `EditReplacePolicy`
   * 的「备份旧档 → 替换 → 失败回滚」策略，**绝不先删旧档**。
   */
  private static renameOver(from: string, to: string): boolean {
    const ok: boolean = EditReplacePolicy.replace(from, to,
      (p: string): boolean => EditStore.fileExists(p),
      (a: string, b: string): boolean => EditStore.renameRaw(a, b),
      (p: string): void => {
        EditStore.unlinkRaw(p);
      });
    if (!ok) {
      AppLog.error(EditStoreConst.TAG, '原子替换失败，旧存档保持不变');
    }
    return ok;
  }

  /** 是否存在（`fs.accessSync` 抛异常按不存在处理） */
  private static fileExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  /** 一次 rename；失败返回 false（不在这里删除任何文件） */
  private static renameRaw(from: string, to: string): boolean {
    try {
      fs.renameSync(from, to);
      return true;
    } catch (e) {
      return false;
    }
  }

  private static unlinkRaw(path: string): boolean {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 写 UTF-8 文本（open → write → close；任一步失败返回 false 并记日志） */
  private static writeText(path: string, text: string): boolean {
    let fd: number = -1;
    try {
      fd = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC).fd;
      fs.writeSync(fd, text);
      return true;
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `写文件失败（${EditStore.safeRef(path)}）：${EditStore.errText(e)}`, e);
      return false;
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e2) {
          AppLog.warn(EditStoreConst.TAG, `关闭文件失败（${EditStore.safeRef(path)}）：${EditStore.errText(e2)}`, e2);
        }
      }
    }
  }

  private static tryRemove(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (e) {
      AppLog.warn(EditStoreConst.TAG, `清理临时文件失败（${EditStore.safeRef(path)}）：${EditStore.errText(e)}`, e);
    }
  }

  // ══════════════════════════════════════════════════════ 内部：取值小工具

  /** JSON 里 `null`/数组/非对象一律视为「没有该字段」（`typeof null === 'object'`，必须显式判空） */
  private static asMapping(v: EditMappingJson | null | undefined): EditMappingJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asDirection(v: EditDirectionJson | null | undefined): EditDirectionJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asMouse(v: EditMouseJson | null | undefined): EditMouseJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asMotion(v: EditMotionJson | null | undefined): EditMotionJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asControl(v: EditControlJson | null | undefined): EditControlJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asPoint(v: EditPointJson | null | undefined): EditPointJson | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asMacro(v: MacroDefJson | null | undefined): MacroDefJson | null {
    if (v === undefined || v === null || typeof v !== 'object' || Array.isArray(v)) {
      return null;
    }
    return v;
  }

  private static asMacroAction(v: MacroActionJson | null | undefined): MacroActionJson | null {
    if (v === undefined || v === null || typeof v !== 'object' || Array.isArray(v)) {
      return null;
    }
    return v;
  }

  /** 读整数：缺省/null/非 number/非有限值一律给默认（不猜字符串里的数字） */
  private static readInt(v: number | null | undefined, def: number): number {
    if (v === undefined || v === null || typeof v !== 'number') {
      return def;
    }
    const n: number = v;
    return Number.isFinite(n) ? Math.trunc(n) : def;
  }

  /** 读整数数组（#105/#103）：缺省/null/非数组/非 number 元素一律跳过；返回新数组 */
  private static readIntArray(v: Array<number> | null | undefined, def: Array<number>): Array<number> {
    if (v === undefined || v === null || !Array.isArray(v)) {
      return def;
    }
    const src: Array<number> = v;
    const out: Array<number> = [];
    for (let i = 0; i < src.length; i++) {
      const n: number = src[i];
      if (typeof n === 'number' && Number.isFinite(n)) {
        out.push(Math.trunc(n));
      }
    }
    return out;
  }

  /** 读字符串：缺省/null/非 string 一律给默认 */
  private static readStr(v: string | null | undefined, def: string): string {
    if (v === undefined || v === null || typeof v !== 'string') {
      return def;
    }
    return v;
  }

  private static isPlainObject(v: Object | null | undefined): boolean {
    if (v === null || v === undefined) {
      return false;
    }
    if (Array.isArray(v)) {
      return false;
    }
    return typeof v === 'object';
  }

  /**
   * 日志脱敏（r4-refactor #66/#67）：不把用户存档名/完整路径直接写进 AppLog，
   * 只用「长度 + 32 位短 hash」标识，仍可对照排查同一个文件。
   */
  private static safeRef(text: string): string {
    let h: number = 5381;
    for (let i = 0; i < text.length; i++) {
      h = ((h * 33) ^ text.charCodeAt(i)) >>> 0;
    }
    return `len=${text.length},hash=${h.toString(16)}`;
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
}

/**
 * #72 原子替换策略（纯算法；IO 以回调注入，EditSelfTest 可用内存假文件系统模拟 rename 失败）。
 *
 * 算法（全程**不先删旧档**）：
 * 1. `rename(from,to)` 成功 → 完成（POSIX rename 覆盖已有目标是原子操作）；
 * 2. 失败且目标不存在 → 再试一次 `rename(from,to)`；
 * 3. 目标存在（文件系统不覆盖已有文件）：先把**旧档 rename 到 `.bak` 备份**，再 `rename(from,to)`；
 *    成功 → 删备份；失败 → `rename(.bak,to)` 把旧档原样恢复。
 *
 * 任一步失败时旧目标要么原封不动（步骤 1/2 或备份失败），要么由备份恢复（步骤 3 第二次失败）。
 * 只有「备份改回也失败」这种极端情况才会留下 `.bak`（旧内容仍在，可人工恢复）。
 */
export class EditReplacePolicy {
  static replace(from: string, to: string,
    exists: (path: string) => boolean,
    rename: (from: string, to: string) => boolean,
    unlink: (path: string) => void): boolean {
    if (rename(from, to)) {
      return true;
    }
    if (!exists(to)) {
      return rename(from, to);
    }
    const bak: string = to + EditStoreConst.BAK_SUFFIX;
    if (exists(bak)) {
      unlink(bak);
    }
    if (!rename(to, bak)) {
      return false; // 旧档还没动过
    }
    if (rename(from, to)) {
      unlink(bak);
      return true;
    }
    // 替换第二次仍失败：把备份改回目标，旧档恢复
    if (!rename(bak, to)) {
      return false;
    }
    return false;
  }
}
