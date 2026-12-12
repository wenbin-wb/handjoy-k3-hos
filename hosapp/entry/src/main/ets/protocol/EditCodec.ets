/**
 * 映射编辑器的编解码层：**可编辑模型（`EditMapping`）↔ 设备写入模型（`XyConfig`）/ 原版预设**，
 * 外加控件增删查、校验与摘要。纯函数式静态工具类，无状态（可重入），不碰文件 IO。
 *
 * 依赖（均为只读文件，本层不改动它们）：
 * - `protocol/XiaoyaoModel.ets`：`XyConfig`/`XyKey`/`XyDirection`/`XyMouse`/`XyMotion`/`XyPoint`/`XyDeviceProfile`
 * - `protocol/XiaoyaoCodec.ets`：`XyOp`（控件类型常量）；缩放由调用方交给 `XiaoyaoCodec.encode`
 * - `protocol/XyPresetBridge.ets`：`fromDotText`（预设 → `XyConfig`）、`defaultProfile`（默认设备画像）
 * - `mapping/MappingTypes.ets`：`MappingConst`（宽高比枚举、设备号段、`keyRaw=0` 约定）
 *
 * ══════════════ 三条硬约定（与任务要求逐条对应，勿"优化"）══════════════
 * 1. **半径 r 的单位是屏幕像素 px，本层不做任何缩放。**
 *    `toXy` 把 `EditControl.r` / `direction.r` / `motions[].r` 原样写进 `XyKey.r` / `XyDirection.r` / `XyMotion.r`
 *    且 `hasRDevice=false`，由 `XiaoyaoCodec.encode` 内部的 `rScaled(r, screenMin)` 做唯一一次换算
 *    （`BaseBean.transformRForDirection`：`r*3240/min(W,H)`）。若本层再乘/除，就是二次缩放。
 *    `fromXy` 只在 **解码回读**（`hasRDevice=true`，半径已是设备单位、短边=3240）时做一次逆向归一化
 *    `r_px = rDevice*screenMin/3240`，把模型统一回 px 域（否则 UI 画不出正确半径、再编码会丢值）。
 * 2. **坐标是 5760×3240 设计坐标原值**（`XY_WIDTH_PRECISION`/`XY_HEIGHT_PRECISION`），不做像素换算。
 * 3. **往返不改语义**：`fromXy(toXy(m))` 保持控件数量/类型/坐标/keyRaw/endX/endY/r/freq/upmouse/points 不变
 *    （uid 允许按序号重新生成；`title`/`ratio`/`game`/`screenMin`/`updatedAt` 是纯编辑器字段，
 *    `XyConfig` 里没有对应字段，天然不会跟着往返）。
 */
import { MappingConst } from '../mapping/MappingTypes';
import {
  XY_HEIGHT_PRECISION,
  XY_WIDTH_PRECISION,
  XyConfig,
  XyDeviceProfile,
  XyDirection,
  XyKey,
  XyMotion,
  XyMouse,
  XyPoint
} from './XiaoyaoModel';
import { XyOp } from './XiaoyaoCodec';
import { XyBridgeResult, XyPresetBridge } from './XyPresetBridge';
import { EditControl, EditMapping } from './EditModel';

/** 本层用到的取值域常量（禁止在业务代码里散落裸数字） */
export class EditConst {
  /** 槽位 A=1 / M=2（`XyConfig.slot` 注释、`acc.java:20`） */
  static readonly SLOT_A: number = 1;
  static readonly SLOT_M: number = 2;
  /** gameId 只有 1 字节（`acc.java:22`） */
  static readonly GAME_ID_MAX: number = 255;
  /** 默认编码目标机型：K3（`XyPresetBridge.defaultProfile()` 同值） */
  static readonly DEVICE_TYPE_DEFAULT: number = 6;
  /** `deviceType==4` 时编码器整段不写鼠标（`hjdevice/a.java:146-149`） */
  static readonly DEVICE_TYPE_NO_MOUSE: number = 4;
  /** `KeyBean.type` 取值域 1..23（docs/03 §3.1 全表） */
  static readonly TYPE_MIN: number = 1;
  static readonly TYPE_MAX: number = 23;
  /** `KeyBean.TYPE_MOVE`（拖拽类，需要第二点） */
  static readonly TYPE_MOVE: number = 2;
  /** 连发档位上限（`acd.java:236-238` 的交互域 0..10） */
  static readonly FREQ_MAX: number = 10;
  /** 默认屏幕短边像素（与 `XyPresetBridgeTest`/`XiaoyaoSelfTest` 一致的测试档位） */
  static readonly SCREEN_MIN_DEFAULT: number = 1080;
  /** `abw.e()` 的 4 字节 support */
  static readonly SUPPORT_LEN: number = 4;
  /** `upmouse` 取值域 0/1/2（`acd.java:77/159/181/197`） */
  static readonly UPMOUSE_MAX: number = 2;
  /** 静步开关「开」（`DirectionBean.SLOWLY_MOVE_ON`） */
  static readonly WALK_ON: number = 1;
  /** uid 前缀：按键 / 摇杆 / 方向盘 / 鼠标（`EditCodec.nextUid` 用） */
  static readonly UID_KEY: string = 'k';
  static readonly UID_MOTION: string = 'm';
  static readonly UID_DIRECTION: string = 'd';
  static readonly UID_MOUSE: string = 'mo';
  /** 默认标题 / 默认宽高比 */
  static readonly TITLE_DEFAULT: string = '我的映射';
  static readonly RATIO_DEFAULT: string = '16:9';
  /**
   * `acd/aca/ace/acf` 会真正序列化的 9 种 `KeyBean.type`（`acd.java:73-223`）。
   * 其余类型可以编辑、可以保存，但**不产生字节**（记录数仍按原版各 +1）。
   */
  static readonly SERIALIZED_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_MACRO_UTMAN
  ];
  /** 必须绑定 `keyRaw` 才有意义（设备 usage 0 是无效键）的类型 */
  static readonly BOUND_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_MACRO_UTMAN
  ];
}

/** 编辑器模型与设备模型/预设之间的双向转换 + 控件操作 + 校验 */
export class EditCodec {
  /**
   * 上一次 `fromPresetText` 的失败原因（空串 = 成功）。
   * 与 `XiaoyaoCodec.lastEncodeTruncated` 同一风格：契约里的返回值不带错误通道，用静态回显补充，
   * 不改变返回类型。UI 侧：`const m = EditCodec.fromPresetText(...); if (m.controls.length === 0 &&
   * EditCodec.lastPresetError.length > 0) { 提示错误 }`。
   */
  static lastPresetError: string = '';
  /** 上一次 `fromPresetText` 的非致命问题（来自桥接层，最多 48 条） */
  static lastPresetWarnings: Array<string> = [];

  // ══════════════════════════════════════════════════════ 构造

  /** 空映射（默认 K3 画像 / A 槽 / 1080 短边 / 5760×3240 设计坐标） */
  static blank(): EditMapping {
    const m: EditMapping = new EditMapping();
    m.title = EditConst.TITLE_DEFAULT;
    m.game = '';
    m.deviceType = EditConst.DEVICE_TYPE_DEFAULT;
    m.ratio = EditConst.RATIO_DEFAULT;
    m.gameId = 0;
    m.slot = EditConst.SLOT_A;
    m.screenMin = EditConst.SCREEN_MIN_DEFAULT;
    m.direction = null;
    m.mouse = null;
    m.motions = [];
    m.controls = [];
    m.repeatSwitch = 0;
    m.support = new Uint8Array(EditConst.SUPPORT_LEN);
    m.updatedAt = 0;
    return m;
  }

  /** 深拷贝（UI「复制映射」用；所有子对象都新建，不共享引用） */
  static clone(m: EditMapping): EditMapping {
    const out: EditMapping = EditCodec.blank();
    out.title = m.title;
    out.game = m.game;
    out.deviceType = m.deviceType;
    out.ratio = m.ratio;
    out.gameId = m.gameId;
    out.slot = m.slot;
    out.screenMin = m.screenMin;
    out.repeatSwitch = m.repeatSwitch;
    out.support = EditCodec.supportCopy(m.support);
    out.updatedAt = m.updatedAt;
    if (m.direction !== null) {
      out.direction = EditCodec.directionToEdit(m.direction, m.screenMin);
    }
    if (m.mouse !== null) {
      out.mouse = EditCodec.mouseToEdit(m.mouse);
    }
    for (let i = 0; i < m.motions.length; i++) {
      out.motions.push(EditCodec.motionToEdit(m.motions[i], m.screenMin));
    }
    for (let i = 0; i < m.controls.length; i++) {
      out.controls.push(EditCodec.controlCopy(m.controls[i]));
    }
    return out;
  }

  // ══════════════════════════════════════════════════════ 设备模型 ↔ 编辑器模型

  /**
   * 设备写入模型 → 编辑器模型。
   * - 每个 `XyKey` 变成一个 `EditControl`（`uid = k1..kN`，顺序与 `keys` 一致）。
   * - `direction`/`mouse`/`motions` 各自转成新对象（不与入参共享引用）。
   * - 解码回读的「设备单位半径」（`hasRDevice=true`）用 `m.screenMin` 做一次逆向归一化成 px。
   * - `title`/`game`/`ratio` 用默认值（`XyConfig` 里没有这些字段）。
   */
  static fromXy(cfg: XyConfig, screenMin: number = EditConst.SCREEN_MIN_DEFAULT): EditMapping {
    const m: EditMapping = EditCodec.blank();
    m.slot = cfg.slot;
    m.gameId = cfg.gameId;
    m.repeatSwitch = cfg.repeatSwitch;
    m.support = EditCodec.supportCopy(cfg.support);
    m.deviceType = cfg.device.deviceType;
    // 回读的设备单位半径需要按**真实短边**逆向归一化，否则换机后 r 会二次缩放
    m.screenMin = screenMin > 0 ? screenMin : EditConst.SCREEN_MIN_DEFAULT;
    m.updatedAt = Date.now();
    if (cfg.direction !== null) {
      m.direction = EditCodec.directionToEdit(cfg.direction, m.screenMin);
    }
    if (cfg.mouse !== null) {
      m.mouse = EditCodec.mouseToEdit(cfg.mouse);
    }
    for (let i = 0; i < cfg.motions.length; i++) {
      m.motions.push(EditCodec.motionToEdit(cfg.motions[i], m.screenMin));
    }
    for (let i = 0; i < cfg.keys.length; i++) {
      m.controls.push(EditCodec.keyToControl(cfg.keys[i], i, m.screenMin));
    }
    return m;
  }

  /**
   * 编辑器模型 → 设备写入模型（可直接交给 `XiaoyaoCodec.encode(cfg, screenMin)`）。
   *
   * `screenMin`：编码目标屏幕短边像素。**不参与 r 的换算**（r 仍是 px，缩放由编码器做），
   * 只用于把模型里的 `screenMin` 同步成真实编码档位，避免"保存的档位"与"实际编码档位"不一致。
   * 传 0 或不传有效值时沿用 `m.screenMin`。
   *
   * 注意：`XyKey` 的 `periodRaw/macroIndex/hasRDevice/rDevice/switchKeyDevice/switchKeyMouseForm/forceNoRepeat`
   * 这些「解码回显」字段一律取类默认值（-1/-1/false/0/false），因为编辑器模型统一在 px + 语义值域里表达；
   * 这不是遗漏：编码器只在这些回显字段 >=0 时才优先用它们，默认值即"按语义重新算"。
   */
  static toXy(m: EditMapping, screenMin: number): XyConfig {
    const eff: number = screenMin > 0 ? screenMin : m.screenMin;
    if (eff > 0 && m.screenMin !== eff) {
      m.screenMin = eff;
    }
    const cfg: XyConfig = new XyConfig();
    cfg.slot = m.slot;
    cfg.gameId = m.gameId;
    cfg.repeatSwitch = m.repeatSwitch;
    cfg.support = EditCodec.supportCopy(m.support);
    const profile: XyDeviceProfile = XyPresetBridge.defaultProfile();
    profile.deviceType = m.deviceType;
    cfg.device = profile;
    if (m.direction !== null) {
      cfg.direction = EditCodec.directionToXy(m.direction);
    }
    if (m.mouse !== null) {
      cfg.mouse = EditCodec.mouseToXy(m.mouse);
    }
    for (let i = 0; i < m.motions.length; i++) {
      cfg.motions.push(EditCodec.motionToXy(m.motions[i]));
    }
    for (let i = 0; i < m.controls.length; i++) {
      cfg.keys.push(EditCodec.controlToKey(m.controls[i]));
    }
    return cfg;
  }

  // ══════════════════════════════════════════════════════ 预设 → 编辑器模型

  /**
   * 原版预设（`.d` 行 `型号/比例/标题/{JSON}`，或纯 `ParamsBean` JSON）→ 编辑器模型。
   *
   * 解析交给 `XyPresetBridge.fromDotText`（它负责字段映射/容错/warnings）；本方法额外把 `.d` 行前缀里的
   * **标题**与**宽高比**回填到 `title`/`ratio`（桥接层只做校验不回填，见其文件头「不确定项 3」）。
   * 前缀里的**型号**故意**不**覆盖 `deviceType`：那是"预设适用机型"，而 `deviceType` 是"当前设备实测能力"，
   * 两者语义不同（`hjdevice/a.java:146-149`、`HJDevice.java:120-133` 读的是后者），故沿用桥接层决定。
   *
   * 失败时返回 `blank()`（带 `slot`/`gameId` 头部信息），原因见 `EditCodec.lastPresetError`。
   */
  static fromPresetText(dotText: string, gameId: number, slot: number): EditMapping {
    EditCodec.lastPresetError = '';
    EditCodec.lastPresetWarnings = [];
    const m: EditMapping = EditCodec.blank();
    m.slot = slot;
    m.gameId = gameId;
    const res: XyBridgeResult = XyPresetBridge.fromDotText(dotText, gameId, slot);
    if (!res.ok) {
      EditCodec.lastPresetError = res.error.length > 0 ? res.error : '预设解析失败（桥接层未给出原因）';
      EditCodec.lastPresetWarnings = res.warnings.slice(0);
      return m;
    }
    const built: EditMapping = EditCodec.fromXy(res.cfg);
    EditCodec.applyPresetPrefix(built, dotText);
    EditCodec.lastPresetWarnings = res.warnings.slice(0);
    return built;
  }

  // ══════════════════════════════════════════════════════ 控件增删查

  /**
   * 生成同一份映射内唯一的 uid：`prefix` + (已有同前缀最大数字 + 1)。
   * 例：`nextUid(m, 'k')` → `'k1'`；已有 `k1/k3` → `'k4'`。前缀彼此不同（k/m/d/mo）故不会冲突；
   * 非「前缀 + 纯数字」的 uid 不参与计数（UI 手工改过的 uid 不会被覆盖）。
   */
  static nextUid(m: EditMapping, prefix: string): string {
    let max: number = 0;
    for (let i = 0; i < m.controls.length; i++) {
      const uid: string = m.controls[i].uid;
      if (uid.length <= prefix.length || uid.indexOf(prefix) !== 0) {
        continue;
      }
      const tail: string = uid.substring(prefix.length);
      if (!/^\d+$/.test(tail)) {
        continue;
      }
      const n: number = Number.parseInt(tail, 10);
      if (Number.isFinite(n) && n > max) {
        max = n;
      }
    }
    return `${prefix}${max + 1}`;
  }

  /**
   * 新增一个按键控件并返回它（已 push 进 `m.controls`，`uid` 由 `nextUid(m,'k')` 生成）。
   * 新控件 `keyRaw=0`（未绑定），UI 应随后让用户按一下手柄键来绑定；
   * `type=10`（一键两击）的终点先落在起点，方便直接拖；`type=8`（分身触点）先给 1 个点，保证可编码。
   */
  static addControl(m: EditMapping, type: number, x: number, y: number): EditControl {
    const c: EditControl = new EditControl();
    c.uid = EditCodec.nextUid(m, EditConst.UID_KEY);
    c.type = type;
    c.keyRaw = MappingConst.KEY_RAW_UNBOUND;
    c.x = x;
    c.y = y;
    c.endX = 0;
    c.endY = 0;
    if (type === XyOp.TYPE_DOUBLE_POINT || type === EditConst.TYPE_MOVE) {
      c.endX = x;
      c.endY = y;
    }
    c.r = 0;
    c.freq = 0;
    c.upmouse = 0;
    c.mobaController = 0;
    c.switchKey = 0;
    c.macroId = 0;
    c.points = [];
    if (type === XyOp.TYPE_MUTIPOINT) {
      const p: XyPoint = new XyPoint();
      p.x = x;
      p.y = y;
      c.points.push(p);
    }
    c.label = EditCodec.typeName(type);
    m.controls.push(c);
    m.updatedAt = Date.now();
    return c;
  }

  /** 删除控件（按 uid）；删到了返回 true，没找到返回 false */
  static removeControl(m: EditMapping, uid: string): boolean {
    for (let i = 0; i < m.controls.length; i++) {
      if (m.controls[i].uid === uid) {
        m.controls.splice(i, 1);
        m.updatedAt = Date.now();
        return true;
      }
    }
    return false;
  }

  /** 查控件（按 uid）；找不到返回 null（契约要求，UI 需判空） */
  static findControl(m: EditMapping, uid: string): EditControl | null {
    for (let i = 0; i < m.controls.length; i++) {
      if (m.controls[i].uid === uid) {
        return m.controls[i];
      }
    }
    return null;
  }

  // ══════════════════════════════════════════════════════ 校验 / 摘要

  /**
   * 返回人类可读的问题列表（空数组 = 没有发现问题）。
   * 覆盖：坐标越界（0..5760 / 0..3240）、r<0、type 非法、freq 越界、type8 无 points、type23 无 macroId、
   *       type 不产生字节、未绑定按键、uid 缺失/重复、槽位/gameId/设备型号/screenMin/support 非法、
   *       type13 缺 mouse、空映射。
   * 说明：出厂预设（type 1/10/13 + direction + mouse）过校验是**零问题**的 —— 比如单点控件的
   *       `endX=-101` 哨兵不会被误报（`endX/endY` 只对拖拽类 type10/type2 校验）。
   */
  static validate(m: EditMapping): Array<string> {
    const issues: Array<string> = [];
    const w: number = XY_WIDTH_PRECISION;
    const h: number = XY_HEIGHT_PRECISION;
    if (m.slot !== EditConst.SLOT_A && m.slot !== EditConst.SLOT_M) {
      issues.push(`槽位非法：slot=${m.slot}（A=1 / M=2）`);
    }
    if (!Number.isFinite(m.gameId) || m.gameId < 0 || m.gameId > EditConst.GAME_ID_MAX) {
      issues.push(`gameId 越界：${m.gameId}（合法 0..${EditConst.GAME_ID_MAX}）`);
    }
    if (!Number.isFinite(m.deviceType) || m.deviceType < MappingConst.DEVICE_MIN ||
      m.deviceType > MappingConst.DEVICE_MAX) {
      issues.push(`设备型号越界：deviceType=${m.deviceType}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}）`);
    } else if (m.deviceType === EditConst.DEVICE_TYPE_NO_MOUSE && m.mouse !== null) {
      issues.push('deviceType=4：编码器整段不写鼠标段，当前 mouse 控件会被丢弃');
    }
    if (!Number.isFinite(m.screenMin) || m.screenMin <= 0) {
      issues.push(`屏幕短边非法：screenMin=${m.screenMin}（应 > 0，否则编码器不对半径缩放）`);
    }
    if (m.support.length !== EditConst.SUPPORT_LEN) {
      issues.push(`support 字节数非法：${m.support.length}（应为 ${EditConst.SUPPORT_LEN}）`);
    }

    // ── 三个特殊控件 ──
    if (m.direction !== null) {
      EditCodec.checkPoint(issues, 'direction', m.direction.centerX, m.direction.centerY, w, h);
      if (!Number.isFinite(m.direction.r) || m.direction.r < 0) {
        issues.push(`direction：半径 r=${m.direction.r} 非法（px，应 ≥ 0）`);
      }
      if (m.direction.walkOn !== 0 && m.direction.walkOn !== EditConst.WALK_ON) {
        issues.push(`direction：静步开关 walkOn=${m.direction.walkOn} 非 0/1（编码器只认 1）`);
      }
    }
    if (m.mouse !== null) {
      EditCodec.checkPoint(issues, 'mouse', m.mouse.centerX, m.mouse.centerY, w, h);
      if (!Number.isFinite(m.mouse.moveSpeed) || m.mouse.moveSpeed < 0) {
        issues.push(`mouse：灵敏度 moveSpeed=${m.mouse.moveSpeed} 非法（0 = 编码器取默认 32）`);
      }
    }
    for (let i = 0; i < m.motions.length; i++) {
      const mo: XyMotion = m.motions[i];
      const who: string = `motions[${i}]`;
      EditCodec.checkPoint(issues, who, mo.centerX, mo.centerY, w, h);
      if (!Number.isFinite(mo.r) || mo.r < 0) {
        issues.push(`${who}：半径 r=${mo.r} 非法（px，应 ≥ 0）`);
      }
      if (!Number.isFinite(mo.lockRun) || mo.lockRun < 0) {
        issues.push(`${who}：锁跑键 lockRun=${mo.lockRun} 非法（内部键码或 0）`);
      }
    }

    // ── 按键控件 ──
    const seen: Array<string> = [];
    let hasKeepMouse: boolean = false;
    for (let i = 0; i < m.controls.length; i++) {
      const c: EditControl = m.controls[i];
      const who: string = c.uid.length > 0 ? c.uid : `controls[${i}]`;
      if (c.uid.length === 0) {
        issues.push(`${who}：控件缺少 uid`);
      } else if (seen.indexOf(c.uid) >= 0) {
        issues.push(`${who}：uid 重复`);
      } else {
        seen.push(c.uid);
      }
      if (c.type === XyOp.TYPE_KEEP_MOUSE) {
        hasKeepMouse = true;
      }
      if (EditConst.SERIALIZED_TYPES.indexOf(c.type) < 0) {
        if (!Number.isFinite(c.type) || c.type < EditConst.TYPE_MIN || c.type > EditConst.TYPE_MAX) {
          issues.push(`${who}：控件类型非法 type=${c.type}（合法 ${EditConst.TYPE_MIN}..${EditConst.TYPE_MAX}）`);
        } else {
          issues.push(`${who}：type=${c.type}（${EditCodec.typeName(c.type)}）不产生设备字节` +
            '（编码器只处理 1/3/7/8/10/13/17/20/23）');
        }
      }
      EditCodec.checkPoint(issues, who, c.x, c.y, w, h);
      if (c.type === XyOp.TYPE_DOUBLE_POINT || c.type === EditConst.TYPE_MOVE) {
        EditCodec.checkPoint(issues, `${who}.end`, c.endX, c.endY, w, h);
      }
      if (!Number.isFinite(c.r) || c.r < 0) {
        issues.push(`${who}：半径 r=${c.r} 非法（px，应 ≥ 0）`);
      }
      if (!Number.isFinite(c.upmouse) || c.upmouse < 0 || c.upmouse > EditConst.UPMOUSE_MAX) {
        issues.push(`${who}：upmouse=${c.upmouse} 越界（0/1/2，编码器按非 0 处理）`);
      }
      if ((c.type === XyOp.TYPE_AUTO_CLICK || c.type === XyOp.TYPE_FIREKEY_SUPPORT) &&
        (!Number.isFinite(c.freq) || c.freq < 0 || c.freq > EditConst.FREQ_MAX)) {
        issues.push(`${who}：连发频率 freq=${c.freq} 越界（0..${EditConst.FREQ_MAX}）`);
      }
      if (c.type === XyOp.TYPE_MUTIPOINT) {
        if (c.points.length === 0) {
          issues.push(`${who}：分身触点控件（type8）缺 points，编码器不产生任何字节`);
        } else {
          for (let j = 0; j < c.points.length; j++) {
            EditCodec.checkPoint(issues, `${who}.points[${j}]`, c.points[j].x, c.points[j].y, w, h);
          }
        }
      }
      if (c.type === XyOp.TYPE_MACRO_UTMAN && (!Number.isFinite(c.macroId) || c.macroId <= 0)) {
        issues.push(`${who}：按键宏控件（type23）缺 macroId（当前 ${c.macroId}），编码器不产生任何字节`);
      }
      if (EditConst.BOUND_TYPES.indexOf(c.type) >= 0 &&
        (!Number.isFinite(c.keyRaw) || c.keyRaw === MappingConst.KEY_RAW_UNBOUND)) {
        issues.push(`${who}：未绑定按键（keyRaw=0），编码器会把设备 usage 0 写进包`);
      }
    }
    if (hasKeepMouse && m.mouse === null) {
      issues.push('存在吃鸡视角控件（type13）但没有 mouse 控件：原版该类型依赖鼠标动作（docs/03 §3.1）');
    }
    if (m.controls.length === 0 && m.direction === null && m.mouse === null && m.motions.length === 0) {
      issues.push('映射为空：没有任何可写入设备的控件');
    }
    return issues;
  }

  /**
   * 一行摘要，如 `12 控件 / 1 摇杆 / 含方向盘`。
   * 计数口径：`控件` = 按键控件个数（不含 direction/mouse/motions，它们单独成段）；
   * `摇杆` 仅在有摇杆时出现；`含方向盘`/`含鼠标` 同理。
   */
  static summary(m: EditMapping): string {
    const parts: Array<string> = [];
    parts.push(`${m.controls.length} 控件`);
    if (m.motions.length > 0) {
      parts.push(`${m.motions.length} 摇杆`);
    }
    if (m.direction !== null) {
      parts.push('含方向盘');
    }
    if (m.mouse !== null) {
      parts.push('含鼠标');
    }
    return parts.join(' / ');
  }

  /** 控件类型的官方中文名（docs/03 §3.1 的「官方中文名」列，去掉菜单 id） */
  static typeName(type: number): string {
    switch (type) {
      case 1: return '普通点击';
      case 2: return '移动模式';
      case 3: return 'MOBA模式';
      case 4: return '组合键';
      case 5: return 'MOBA模式';
      case 6: return 'MOBA模式';
      case 7: return '连续点击';
      case 8: return '分身触点';
      case 9: return '功能模式';
      case 10: return '一键两击';
      case 11: return '扫射模式';
      case 12: return '视觉模式';
      case 13: return '吃鸡视角';
      case 14: return '重置映射';
      case 15: return '鼠标开关';
      case 16: return '手势模拟';
      case 17: return '按下点击';
      case 18: return '模式切换';
      case 19: return '分身连击';
      case 20: return '辅助射击';
      case 21: return '辅助射击';
      case 22: return '辅助射击';
      case 23: return '按键宏';
      default: return '未知控件';
    }
  }

  // ══════════════════════════════════════════════════════ 内部：单控件/单段转换

  /** 内部键码 → 编辑控件（`index` 只用于稳定 uid） */
  private static keyToControl(k: XyKey, index: number, screenMin: number): EditControl {
    const c: EditControl = new EditControl();
    c.uid = `${EditConst.UID_KEY}${index + 1}`;
    c.type = k.type;
    c.keyRaw = k.keyCode;
    c.x = k.x;
    c.y = k.y;
    c.endX = k.endX;
    c.endY = k.endY;
    c.r = EditCodec.radiusToPx(k.hasRDevice, k.rDevice, k.r, screenMin);
    c.freq = k.freq;
    c.upmouse = k.upmouse;
    c.mobaController = k.mobaController;
    c.switchKey = k.switchKey;
    c.macroId = k.macroId;
    c.points = EditCodec.pointsCopy(k.points);
    c.label = EditCodec.typeName(k.type);
    return c;
  }

  /** 编辑控件 → 内部键（r 保持 px，`hasRDevice=false` 交给编码器缩放） */
  private static controlToKey(c: EditControl): XyKey {
    const k: XyKey = new XyKey();
    k.type = c.type;
    k.keyCode = c.keyRaw;
    k.upmouse = c.upmouse;
    k.x = c.x;
    k.y = c.y;
    k.endX = c.endX;
    k.endY = c.endY;
    k.freq = c.freq;
    k.r = c.r;
    k.mobaController = c.mobaController;
    k.switchKey = c.switchKey;
    k.macroId = c.macroId;
    k.points = EditCodec.pointsCopy(c.points);
    k.hasRDevice = false;
    k.rDevice = 0;
    return k;
  }

  private static directionToEdit(src: XyDirection, screenMin: number): XyDirection {
    const d: XyDirection = new XyDirection();
    d.up = src.up;
    d.right = src.right;
    d.down = src.down;
    d.left = src.left;
    d.centerX = src.centerX;
    d.centerY = src.centerY;
    d.r = EditCodec.radiusToPx(src.hasRDevice, src.rDevice, src.r, screenMin);
    d.walkOn = src.walkOn;
    d.walkKey = src.walkKey;
    d.hasRDevice = false;
    d.rDevice = 0;
    return d;
  }

  private static directionToXy(src: XyDirection): XyDirection {
    const d: XyDirection = new XyDirection();
    d.up = src.up;
    d.right = src.right;
    d.down = src.down;
    d.left = src.left;
    d.centerX = src.centerX;
    d.centerY = src.centerY;
    d.r = src.r;
    d.walkOn = src.walkOn;
    d.walkKey = src.walkKey;
    d.hasRDevice = false;
    d.rDevice = 0;
    return d;
  }

  private static mouseToEdit(src: XyMouse): XyMouse {
    const m: XyMouse = new XyMouse();
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.moveSpeed = src.moveSpeed;
    return m;
  }

  private static mouseToXy(src: XyMouse): XyMouse {
    return EditCodec.mouseToEdit(src);
  }

  private static motionToEdit(src: XyMotion, screenMin: number): XyMotion {
    const m: XyMotion = new XyMotion();
    m.motionId = src.motionId;
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.r = EditCodec.radiusToPx(src.hasRDevice, src.rDevice, src.r, screenMin);
    m.lockRun = src.lockRun;
    m.hasRDevice = false;
    m.rDevice = 0;
    return m;
  }

  private static motionToXy(src: XyMotion): XyMotion {
    const m: XyMotion = new XyMotion();
    m.motionId = src.motionId;
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.r = src.r;
    m.lockRun = src.lockRun;
    m.hasRDevice = false;
    m.rDevice = 0;
    return m;
  }

  private static controlCopy(src: EditControl): EditControl {
    const c: EditControl = new EditControl();
    c.uid = src.uid;
    c.type = src.type;
    c.keyRaw = src.keyRaw;
    c.x = src.x;
    c.y = src.y;
    c.endX = src.endX;
    c.endY = src.endY;
    c.r = src.r;
    c.freq = src.freq;
    c.upmouse = src.upmouse;
    c.mobaController = src.mobaController;
    c.switchKey = src.switchKey;
    c.macroId = src.macroId;
    c.points = EditCodec.pointsCopy(src.points);
    c.label = src.label;
    return c;
  }

  /** 点集合深拷贝（避免 UI 与模型共享 `XyPoint` 引用） */
  private static pointsCopy(src: Array<XyPoint>): Array<XyPoint> {
    const out: Array<XyPoint> = [];
    for (let i = 0; i < src.length; i++) {
      const p: XyPoint = new XyPoint();
      p.x = src[i].x;
      p.y = src[i].y;
      out.push(p);
    }
    return out;
  }

  /** `support` 恒 4 字节；入参长度异常时按缺省 0 补齐（不抛异常） */
  private static supportCopy(src: Uint8Array): Uint8Array {
    const out: Uint8Array = new Uint8Array(EditConst.SUPPORT_LEN);
    for (let i = 0; i < EditConst.SUPPORT_LEN; i++) {
      out[i] = i < src.length ? src[i] : 0;
    }
    return out;
  }

  /**
   * 半径归一化到 px 域。
   * `hasRDevice=false`（预设/新建）→ 原值是 px，原样返回；
   * `hasRDevice=true`（解码回读）→ 反解 `r_px = rDevice*screenMin/3240`（`rScaled` 的逆，向 0 截断）。
   */
  private static radiusToPx(hasRDevice: boolean, rDevice: number, r: number, screenMin: number): number {
    if (!hasRDevice) {
      return r;
    }
    if (screenMin <= 0) {
      return rDevice;
    }
    return Math.trunc((rDevice * screenMin) / XY_HEIGHT_PRECISION);
  }

  /** 单点坐标校验（设计坐标域） */
  private static checkPoint(issues: Array<string>, who: string, x: number, y: number,
    maxX: number, maxY: number): void {
    if (!Number.isFinite(x) || x < 0 || x > maxX) {
      issues.push(`${who}：x=${x} 超出 0..${maxX}`);
    }
    if (!Number.isFinite(y) || y < 0 || y > maxY) {
      issues.push(`${who}：y=${y} 超出 0..${maxY}`);
    }
  }

  // ══════════════════════════════════════════════════════ 内部：`.d` 行前缀

  /**
   * 把 `.d` 行前缀 `型号/比例/标题/{JSON}` 里的标题与比例回填到模型。
   * 型号默认不覆盖 `deviceType`（理由见 `fromPresetText` 注释）。
   */
  private static applyPresetPrefix(m: EditMapping, text: string): void {
    const lines: Array<string> = EditCodec.nonEmptyLines(text);
    if (lines.length === 0) {
      return;
    }
    const first: string = lines[0];
    if (first.charAt(0) === '{') {
      return; // 纯 JSON 文本：没有前缀段
    }
    const parts: Array<string> = EditCodec.splitPrefix(first);
    if (parts.length < 4) {
      return;
    }
    const title: string = parts[2].trim();
    if (title.length > 0) {
      m.title = title;
    }
    const ratio: string = parts[1].trim();
    if (MappingConst.RATIOS.indexOf(ratio) >= 0) {
      m.ratio = ratio;
    }
  }

  /** 首个非空行（对齐 `XyPresetBridge.fromDotText` 的取行语义） */
  private static nonEmptyLines(text: string): Array<string> {
    const out: Array<string> = [];
    if (text === undefined || text === null || text.length === 0) {
      return out;
    }
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const all: Array<string> = normalized.split('\n');
    for (let i = 0; i < all.length; i++) {
      const line: string = all[i].trim();
      if (line.length > 0) {
        out.push(line);
      }
    }
    return out;
  }

  /**
   * Java `String.split("/", 4)` 等价：按 `/` **最多切 3 次**，第 4 段保留余下内容（JSON 里可能含 `/`）。
   * 与 `XyPresetBridge` 内部实现同语义（那边是 private，故此处重复一份；两边都由同一 Java 行
   * `ParamsFileBean.fromFileString` 约束）。
   */
  private static splitPrefix(line: string): Array<string> {
    const out: Array<string> = [];
    let rest: string = line;
    for (let i = 0; i < 3; i++) {
      const idx: number = rest.indexOf('/');
      if (idx < 0) {
        return out;
      }
      out.push(rest.substring(0, idx));
      rest = rest.substring(idx + 1);
    }
    out.push(rest);
    return out;
  }
}
