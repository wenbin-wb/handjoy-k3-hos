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
 * - 写入策略与 `docs/03-mapping-model.md` §6.1 原版一致：**先写 `<name>.json.tmp` 再改名替换**，
 *   中途失败不会留下半截文件（改名失败才回退直接写，并记日志）。
 * - 文件名安全过滤见 `isValidName`：拒绝 `..`、`/`、`\`、前导 `.`、控制字符与 `< > : " | ? *`，
 *   长度 1..64、不允许首尾空白 —— 因此不存在路径穿越。
 * - `list()` 按 `updatedAt` **倒序**（同刻按名字升序），返回空数组而不是 null。
 *
 * 生命周期：应用启动时（如 `EntryAbility.onCreate`）调一次 `EditStore.init(context.filesDir)`；
 * 未 init 时 `save/load/remove/list` 都是安全失败（返回 false/null/空数组 + 错误日志），不抛异常。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppLog } from './AppLog';
import { XyDirection, XyMotion, XyMouse, XyPoint } from '../protocol/XiaoyaoModel';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { XyOp } from '../protocol/XiaoyaoCodec';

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
  points: Array<EditPointDto> = [];
  label: string = '';
  // #3 设备回显字段（旧存档缺这些键时，fromJson 用类默认值），以及 type20 的 support1..4
  forceNoRepeat: boolean = false;
  periodRaw: number = -1;
  macroIndex: number = -1;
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
  repeatSwitch: number = 0;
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
  points?: Array<EditPointJson> | null;
  label?: string | null;
  forceNoRepeat?: boolean | null;
  periodRaw?: number | null;
  macroIndex?: number | null;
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
  repeatSwitch?: number | null;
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
    if (EditStore.ensureDir()) {
      AppLog.info(EditStoreConst.TAG, `映射存储就绪：${EditStore.dirPath}`);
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
      if (name === EditStoreConst.AUTO_NAME) {
        continue; // 自动存档不进入用户列表（在「更多 → 恢复自动存档」里单独入口，Issue #20）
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
      out.push(meta);
    }
    out.sort((a: EditedMappingMeta, b: EditedMappingMeta): number => {
      if (b.updatedAt !== a.updatedAt) {
        return b.updatedAt - a.updatedAt;
      }
      return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0);
    });
    return out;
  }

  /**
   * 保存一份映射（同名覆盖）。
   * 副作用：把 `m.updatedAt` 刷新为当前时间（列表排序依据），再落盘。
   * @returns true = 已写入；false = 名字非法 / 未 init / IO 失败（均已记日志，不抛异常）
   */
  static save(name: string, m: EditMapping): boolean {
    if (!EditStore.isValidName(name)) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝保存：「${name}」`);
      return false;
    }
    if (m === undefined || m === null) {
      AppLog.warn(EditStoreConst.TAG, '映射为空，拒绝保存');
      return false;
    }
    if (!EditStore.ensureDir()) {
      return false;
    }
    m.updatedAt = Date.now();
    let text: string = '';
    try {
      text = EditStore.toJsonText(name, m);
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `序列化映射失败（${name}）：${EditStore.errText(e)}`, e);
      return false;
    }
    const target: string = EditStore.pathFor(name);
    const tmp: string = target + EditStoreConst.TMP_SUFFIX;
    if (!EditStore.writeText(tmp, text)) {
      return false;
    }
    if (EditStore.renameOver(tmp, target)) {
      AppLog.info(EditStoreConst.TAG,
        `映射已保存：${name}（${m.controls.length} 控件，${text.length} 字符）`);
      return true;
    }
    // 改名失败：删临时文件后回退直接写目标文件（宁可少一次原子性，也不要丢用户编辑）
    EditStore.tryRemove(tmp);
    if (EditStore.writeText(target, text)) {
      AppLog.warn(EditStoreConst.TAG, `映射已写入（非原子路径）：${name}`);
      return true;
    }
    return false;
  }

  /** 读取一份映射；文件不存在 / 名字非法 / 格式或版本不对 → null（并记日志） */
  /** 写自动存档（异常退出/隐藏时；Issue #20）。不进入 list()，只供 EditorPage 恢复。 */
  static saveAuto(m: EditMapping): boolean {
    return EditStore.save(EditStoreConst.AUTO_NAME, m);
  }

  /** 读取自动存档；没有/损坏返回 null（不抛异常） */
  static loadAuto(): EditMapping | null {
    return EditStore.load(EditStoreConst.AUTO_NAME);
  }

  /** 删除自动存档（用户恢复/显式保存后调用） */
  static clearAuto(): boolean {
    return EditStore.remove(EditStoreConst.AUTO_NAME);
  }

  static load(name: string): EditMapping | null {
    if (!EditStore.isValidName(name)) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝读取：「${name}」`);
      return null;
    }
    if (EditStore.dirPath.length === 0) {
      AppLog.warn(EditStoreConst.TAG, 'EditStore 尚未 init(filesDir)，无法读取');
      return null;
    }
    const path: string = EditStore.pathFor(name);
    let text: string = '';
    try {
      if (!fs.accessSync(path)) {
        AppLog.warn(EditStoreConst.TAG, `映射不存在：${path}`);
        return null;
      }
      text = fs.readTextSync(path);
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `读取映射失败（${name}）：${EditStore.errText(e)}`, e);
      return null;
    }
    const m: EditMapping | null = EditStore.fromJsonText(text);
    if (m === null) {
      AppLog.warn(EditStoreConst.TAG, `映射文件格式非法，已跳过：${path}`);
    }
    return m;
  }

  /** 删除一份映射；删到了 true，不存在/名字非法/IO 失败 false */
  static remove(name: string): boolean {
    if (!EditStore.isValidName(name)) {
      AppLog.warn(EditStoreConst.TAG, `映射名非法，拒绝删除：「${name}」`);
      return false;
    }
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
      AppLog.info(EditStoreConst.TAG, `映射已删除：${name}`);
      return true;
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `删除映射失败（${name}）：${EditStore.errText(e)}`, e);
      return false;
    }
  }

  /**
   * 映射名合法性（保存/读取/删除共用；也是 UI 输入框的校验依据）。
   * 拒绝：空串、超长（>64）、首尾空白、`..`、`/`、`\`、前导 `.`、控制字符与 `< > : " | ? *`。
   * 允许中文/空格（内部空格）/字母/数字/`_`/`-`/`(`/`)` 等文件名安全字符。
   */
  static isValidName(name: string): boolean {
    if (name === undefined || name === null) {
      return false;
    }
    if (name.length === 0 || name.length > EditStoreConst.NAME_MAX) {
      return false;
    }
    if (name !== name.trim()) {
      return false;
    }
    if (name.indexOf('..') >= 0) {
      return false;
    }
    if (name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) {
      return false;
    }
    if (name.charAt(0) === '.') {
      return false;
    }
    if (/[\u0000-\u001F\u007F<>:"|?*]/.test(name)) {
      return false;
    }
    return true;
  }

  // ══════════════════════════════════════════════════════ JSON 文本 ↔ 模型（可单独测）

  /** 模型 → 落盘 JSON 文本（`save` 的纯函数部分；自检无需文件系统即可验证往返） */
  static toJsonText(name: string, m: EditMapping): string {
    const file: EditFileDto = new EditFileDto();
    file.v = EditStoreConst.VERSION;
    file.name = name;
    file.mapping = EditStore.mappingToDto(m);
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
    dto.label = c.label;
    dto.forceNoRepeat = c.forceNoRepeat;
    dto.periodRaw = c.periodRaw;
    dto.macroIndex = c.macroIndex;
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
    c.label = EditStore.readStr(cj.label, c.label);
    // #3 回显字段（旧存档缺字段 → 类默认值 -1/-1/false/0/false/0）
    c.forceNoRepeat = EditStore.readBool(cj.forceNoRepeat, c.forceNoRepeat);
    c.periodRaw = EditStore.readInt(cj.periodRaw, c.periodRaw);
    c.macroIndex = EditStore.readInt(cj.macroIndex, c.macroIndex);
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
        `创建映射目录失败（${EditStore.dirPath}）：${EditStore.errText(e)}`, e);
      return false;
    }
  }

  private static pathFor(name: string): string {
    return EditStore.dirPath + EditStoreConst.SEP + name + EditStoreConst.SUFFIX;
  }

  /** 覆盖式改名；任何一步失败返回 false（由调用方回退） */
  private static renameOver(from: string, to: string): boolean {
    try {
      fs.renameSync(from, to);
      return true;
    } catch (e) {
      // 某些文件系统 rename 不覆盖已有文件：先删目标再改名（非原子但可用）
      AppLog.warn(EditStoreConst.TAG, `改名失败，尝试先删后改名：${EditStore.errText(e)}`, e);
    }
    try {
      if (fs.accessSync(to)) {
        fs.unlinkSync(to);
      }
      fs.renameSync(from, to);
      return true;
    } catch (e) {
      AppLog.error(EditStoreConst.TAG, `改名仍失败：${EditStore.errText(e)}`, e);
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
      AppLog.error(EditStoreConst.TAG, `写文件失败（${path}）：${EditStore.errText(e)}`, e);
      return false;
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e2) {
          AppLog.warn(EditStoreConst.TAG, `关闭文件失败（${path}）：${EditStore.errText(e2)}`, e2);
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
      AppLog.warn(EditStoreConst.TAG, `清理临时文件失败（${path}）：${EditStore.errText(e)}`, e);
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

  /** 读整数：缺省/null/非 number/非有限值一律给默认（不猜字符串里的数字） */
  private static readInt(v: number | null | undefined, def: number): number {
    if (v === undefined || v === null || typeof v !== 'number') {
      return def;
    }
    const n: number = v;
    return Number.isFinite(n) ? Math.trunc(n) : def;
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
