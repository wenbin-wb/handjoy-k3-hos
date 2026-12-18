/**
 * 按键宏库（应用侧，`MacroUtmanBean[]`，对齐 `macro_touch.d`）的纯逻辑 + 0x2100 写包计划。
 *
 * 依据（`re/android/jadx/sources/`，均为真行号）：
 * - `zo.java:246-272`：写映射前从宏库按 **映射里 type23 按键顺序** 收集宏（`getKeys()`），
 *   `macroId → 槽位` 写进 `acd.a`（HashMap，后写覆盖 → 同 macroId 取最后槽位），
 *   累计 <5 才追加，然后 `abyVar.a(i)` 的 **i（0 起）** 就是 0x2100 头包第 4 字节的宏索引。
 * - `zo.java:259`：只有宏存在且 `actions.size() > 0` 才占槽。
 * - 1.30.3.3326 `z1/yx.java:28-58`：一个宏的字节流 = 动作(+循环时过滤 cancelRepeat 的第二遍 + `[34][d]`)；
 *   旧包 `yx.java#c():32-79` 不读 runMode，新基准已改（#96）；
 *   `MacroKeyBean.java:18-19` 默认 `duration=15`、`slideDuration=90`。
 *
 * 本模块不碰 BLE，也不 import UI；只做模型操作、槽位推导与写包计划（可被 MacroSelfTest 直接验证）。
 * 槽位口径与 `XiaoyaoCodec.macroIndexMap`（type23 + macroValid 的按键顺序）一致：
 * `collectDeviceMacros` 也按 `controls` 顺序收集，而不是按 `macros` 数组顺序。
 */
import { MACRO_SLOT_MAX, MACRO_TYPE_CLICK, MACRO_TYPE_SLIDE, MacroAction, MacroDef, MacroSet } from './MacroModel';
import { MacroCodec } from './MacroCodec';
import { EditControl, EditMapping } from './EditModel';
import { XiaoyaoCodec, XyOp } from './XiaoyaoCodec';
import { XY_HEIGHT_PRECISION, XY_WIDTH_PRECISION } from './XiaoyaoModel';

/** 新建宏的默认名前缀（仅展示用） */
export const MACRO_NAME_PREFIX: string = '按键宏';
/** 点击动作默认按住时长 = `MacroKeyBean.duration` 默认 15（MacroKeyBean.java:18） */
export const MACRO_CLICK_DURATION_DEFAULT_MS: number = 15;
/** 滑动动作默认总时长 = `MacroKeyBean.slideDuration` 默认 90（MacroKeyBean.java:19） */
export const MACRO_SLIDE_DURATION_DEFAULT_MS: number = 90;
/** 新动作默认放在 5760×3240 设计画布中心 */
export const MACRO_CENTER_X: number = Math.floor(XY_WIDTH_PRECISION / 2);
/** 见 MACRO_CENTER_X */
export const MACRO_CENTER_Y: number = Math.floor(XY_HEIGHT_PRECISION / 2);
/** 新滑动动作默认终点（中心向右 400 设计像素，避免起终点重合速度=0） */
export const MACRO_SLIDE_DX_DEFAULT: number = 400;

/** 一条 type23 按键的宏绑定展示信息（编辑器宏面板用） */
export class MacroBindingInfo {
  uid: string = '';
  keyRaw: number = 0;
  macroId: number = 0;
  macroName: string = '';
  /** 保存后实际写入的槽位（0..4）；-1 = 不占槽/未生效 */
  slot: number = -1;
  /** 回读的槽位（仅 legacy：macroId=0 且 macroIndex>=0，来自设备回读） */
  legacySlot: number = -1;
  /** 宏有效（存在且 actions.length>0） */
  valid: boolean = false;
}

/** 一条待写 0x2100 的宏（槽位 + 字节） */
export class MacroWritePlan {
  macro: MacroDef = new MacroDef();
  /** 0 起槽位（`abyVar.a(i)` → 0x2100 头包第 4 字节） */
  slot: number = 0;
  bytes: Uint8Array = new Uint8Array(0);
}

export class MacroStore {
  // ────────────────────────────────────── 库操作

  static findMacro(macros: Array<MacroDef>, macroId: number): MacroDef | null {
    for (let i = 0; i < macros.length; i++) {
      if (macros[i].macroId === macroId) {
        return macros[i];
      }
    }
    return null;
  }

  static findMacroIndex(macros: Array<MacroDef>, macroId: number): number {
    for (let i = 0; i < macros.length; i++) {
      if (macros[i].macroId === macroId) {
        return i;
      }
    }
    return -1;
  }

  /** 新宏 id：max(id)+1（空库从 1 开始；Android getNewMacroId 用 last.id+1，max 更稳） */
  static nextMacroId(macros: Array<MacroDef>): number {
    let maxId: number = 0;
    for (let i = 0; i < macros.length; i++) {
      if (macros[i].macroId > maxId) {
        maxId = macros[i].macroId;
      }
    }
    return maxId + 1;
  }

  /** 在宏库里新建一个空宏（name 可由调用方随后改） */
  static addMacro(macros: Array<MacroDef>): MacroDef {
    const m: MacroDef = new MacroDef();
    m.macroId = MacroStore.nextMacroId(macros);
    m.name = `${MACRO_NAME_PREFIX}${m.macroId}`;
    m.runMode = 1;
    m.actions = [];
    macros.push(m);
    return m;
  }

  static cloneAction(src: MacroAction): MacroAction {
    const a: MacroAction = new MacroAction();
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
    return a;
  }

  static cloneMacro(src: MacroDef): MacroDef {
    const m: MacroDef = new MacroDef();
    m.macroId = src.macroId;
    m.name = src.name;
    m.runMode = src.runMode;
    for (let i = 0; i < src.actions.length; i++) {
      m.actions.push(MacroStore.cloneAction(src.actions[i]));
    }
    return m;
  }

  static cloneMacros(src: Array<MacroDef>): Array<MacroDef> {
    const out: Array<MacroDef> = [];
    for (let i = 0; i < src.length; i++) {
      out.push(MacroStore.cloneMacro(src[i]));
    }
    return out;
  }

  /** 新动作（默认值对齐 MacroKeyBean.java:18-19：点击 duration=15 / 滑动 slideDuration=90） */
  static newAction(type: number): MacroAction {
    const a: MacroAction = new MacroAction();
    a.type = type;
    a.x = MACRO_CENTER_X;
    a.y = MACRO_CENTER_Y;
    if (type === MACRO_TYPE_SLIDE) {
      a.endX = Math.min(XY_WIDTH_PRECISION, MACRO_CENTER_X + MACRO_SLIDE_DX_DEFAULT);
      a.endY = MACRO_CENTER_Y;
      a.slideDurationMs = MACRO_SLIDE_DURATION_DEFAULT_MS;
    } else {
      a.type = MACRO_TYPE_CLICK;
      a.durationMs = MACRO_CLICK_DURATION_DEFAULT_MS;
    }
    return a;
  }

  // ────────────────────────────────────── type23 绑定维护

  /** #105：EditControl 的生效宏 id 列表（多宏 macroIds 优先，空则回退旧单数 macroId） */
  static effectiveIds(c: EditControl): Array<number> {
    if (c.macroIds.length > 0) {
      return c.macroIds;
    }
    if (c.macroId > 0) {
      return [c.macroId];
    }
    return [];
  }

  /**
   * 按宏库重算所有 type23 按键的 `macroValid` 与 `macroIndex`：
   * - macroId 指向宏库里「存在且 actions.length>0」的宏 → macroValid=true、macroIndex=-1（保存时由
   *   XiaoyaoCodec.macroIndexMap 按 type23 顺序重算槽位，对齐 zo.java:259-263）。
   * - 宏不存在 / 无动作 → macroValid=false、macroIndex=-1（不占槽；acd 不写 136）。
   * - **回读 legacy**：macroId=0 且 macroIndex>=0（设备回读只带槽位）→ 原样保留，不破坏回读字节。
   */
  static syncBindings(mapping: EditMapping): void {
    const cs: Array<EditControl> = mapping.controls;
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type !== XyOp.TYPE_MACRO_UTMAN) {
        continue;
      }
      const ids: Array<number> = MacroStore.effectiveIds(c);
      if (ids.length === 0 && (c.macroIndex >= 0 || c.macroIndexes.length > 0)) {
        continue; // 回读 legacy，无 macroId 可对
      }
      let allOk: boolean = ids.length > 0;
      for (let j = 0; j < ids.length; j++) {
        const m: MacroDef | null = MacroStore.findMacro(mapping.macros, ids[j]);
        if (m === null || m.actions.length === 0) {
          allOk = false;
        }
      }
      c.macroValid = allOk;
      c.macroIndex = -1;
      if (ids.length > 0) {
        c.macroId = ids[0];
      }
    }
  }

  /**
   * 按 zo.java:255-265 的收集顺序返回要写进设备的宏（槽位即下标，0 起、最多 5 个）。
   * 输入是 `controls` 顺序（Android getKeys()），不是宏库数组顺序。
   * 不做 macroId 去重（与 Java 一致：同一宏被两个 type23 引用会占两个槽）。
   */
  static collectDeviceMacros(mapping: EditMapping, slotLimit: number = MACRO_SLOT_MAX): Array<MacroDef> {
    const set: MacroSet = new MacroSet();
    const cs: Array<EditControl> = mapping.controls;
    const limit: number = slotLimit > 0 ? slotLimit : MACRO_SLOT_MAX;
    for (let i = 0; i < cs.length && set.macros.length < limit; i++) {
      const c: EditControl = cs[i];
      if (c.type !== XyOp.TYPE_MACRO_UTMAN || !c.macroValid) {
        continue;
      }
      const ids: Array<number> = MacroStore.effectiveIds(c);
      for (let j = 0; j < ids.length && set.macros.length < limit; j++) {
        const m: MacroDef | null = MacroStore.findMacro(mapping.macros, ids[j]);
        if (m !== null && m.actions.length > 0) {
          set.macros.push(m);
        }
      }
    }
    return MacroCodec.orderForDevice(set, limit);
  }

  /** 写外设前的宏相关校验（追加在 EditCodec.validate 之后；空数组 = 通过） */
  static validateForWrite(mapping: EditMapping, slotLimit: number = MACRO_SLOT_MAX,
    byteLimit: number = MacroCodec.MAX_BYTES,
    bufferCap: number = MacroCodec.BUFFER_CAP): Array<string> {
    const errs: Array<string> = [];
    const cs: Array<EditControl> = mapping.controls;
    let validType23: number = 0;
    const checked: Array<number> = [];
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type !== XyOp.TYPE_MACRO_UTMAN) {
        continue;
      }
      const ids: Array<number> = MacroStore.effectiveIds(c);
      if (c.macroValid) {
        validType23 += ids.length;
        for (let j = 0; j < ids.length; j++) {
          const m: MacroDef | null = MacroStore.findMacro(mapping.macros, ids[j]);
          if (m === null) {
            errs.push(`按键宏（${c.uid.length > 0 ? c.uid : `controls[${i}]`}）指向不存在的宏 id=${ids[j]}`);
            continue;
          }
          if (checked.indexOf(m.macroId) >= 0) {
            continue;
          }
          checked.push(m.macroId);
          const one: Array<string> = MacroCodec.validate(m, byteLimit, bufferCap);
          for (let k = 0; k < one.length; k++) {
            errs.push(`宏「${m.name.length > 0 ? m.name : m.macroId}」：${one[k]}`);
          }
        }
      } else if (ids.length > 0 && c.macroIndex < 0 && c.macroIndexes.length === 0) {
        for (let j = 0; j < ids.length; j++) {
          const m: MacroDef | null = MacroStore.findMacro(mapping.macros, ids[j]);
          const why: string = m === null ? '宏库中不存在该宏' : '该宏没有动作';
          errs.push(`按键宏（${c.uid.length > 0 ? c.uid : `controls[${i}]`}）绑定的宏 id=${ids[j]} 未生效：${why}；` +
            '请补动作或解绑后再保存');
        }
      }
    }
    const limit: number = slotLimit > 0 ? slotLimit : MACRO_SLOT_MAX;
    if (validType23 > limit) {
      errs.push(`有效宏按键 ${validType23} 个，超过设备宏槽位上限 ${limit} 个（实际由设备决定：K3 BLE 5 / USB 10）；` +
        '多出的宏不会写入设备');
    }
    return errs;
  }

  /** 写外设用的宏计划：按按键顺序收集并逐个编码（`MacroCodec.encode(macro, screenMin)`） */
  static plansForWrite(mapping: EditMapping, screenMin: number,
    slotLimit: number = MACRO_SLOT_MAX,
    bufferCap: number = MacroCodec.BUFFER_CAP): Array<MacroWritePlan> {
    const out: Array<MacroWritePlan> = [];
    const ms: Array<MacroDef> = MacroStore.collectDeviceMacros(mapping, slotLimit);
    for (let i = 0; i < ms.length; i++) {
      const p: MacroWritePlan = new MacroWritePlan();
      p.macro = ms[i];
      p.slot = i; // yx.java：`abyVar.a(i)`，i 从 0 开始；adl.java:144 头包第 4 字节
      p.bytes = MacroCodec.encode(ms[i], screenMin, bufferCap);
      out.push(p);
    }
    return out;
  }

  /** 选中宏的槽位：在 `collectDeviceMacros` 结果里找 macroId 最后一次出现（HashMap 覆盖语义） */
  static slotOfMacro(mapping: EditMapping, macroId: number,
    slotLimit: number = MACRO_SLOT_MAX): number {
    const ms: Array<MacroDef> = MacroStore.collectDeviceMacros(mapping, slotLimit);
    for (let i = ms.length - 1; i >= 0; i--) {
      if (ms[i].macroId === macroId) {
        return i;
      }
    }
    return -1;
  }

  /**
   * 把宏库数组顺序整理成「当前槽位顺序」（前 N 个 = `collectDeviceMacros` 的 0..N-1 槽），
   * 其余宏保持相对顺序追加。**不改变任何字节**（设备槽位仍由 type23 按键顺序决定），
   * 只为「设备回读只剩槽位索引」时 `relinkReadback` 能按槽位反查到正确的 macroId。
   * 保存到外设前（doWrite 开头）调用。
   */
  static normalizeLibraryOrder(mapping: EditMapping, slotLimit: number = MACRO_SLOT_MAX): void {
    const collected: Array<MacroDef> = MacroStore.collectDeviceMacros(mapping, slotLimit);
    const macros: Array<MacroDef> = mapping.macros;
    if (collected.length === 0 || macros.length === 0) {
      return;
    }
    const used: Array<boolean> = [];
    for (let i = 0; i < macros.length; i++) {
      used.push(false);
    }
    const out: Array<MacroDef> = [];
    for (let c = 0; c < collected.length; c++) {
      for (let i = 0; i < macros.length; i++) {
        if (!used[i] && macros[i].macroId === collected[c].macroId) {
          used[i] = true;
          out.push(macros[i]);
          break;
        }
      }
    }
    for (let i = 0; i < macros.length; i++) {
      if (!used[i]) {
        out.push(macros[i]);
      }
    }
    let same: boolean = out.length === macros.length;
    for (let i = 0; same && i < out.length; i++) {
      if (out[i].macroId !== macros[i].macroId) {
        same = false;
      }
    }
    if (!same) {
      mapping.macros = out;
    }
  }

  /** type23 按键绑定列表（宏面板展示 + 解绑用） */
  static bindingInfos(mapping: EditMapping,
    slotLimit: number = MACRO_SLOT_MAX): Array<MacroBindingInfo> {
    const out: Array<MacroBindingInfo> = [];
    const cs: Array<EditControl> = mapping.controls;
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type !== XyOp.TYPE_MACRO_UTMAN) {
        continue;
      }
      const info: MacroBindingInfo = new MacroBindingInfo();
      info.uid = c.uid;
      info.keyRaw = c.keyRaw;
      info.macroId = c.macroId;
      info.valid = c.macroValid;
      info.legacySlot = c.macroIndex >= 0 && c.macroId === 0 ? c.macroIndex : -1;
      const m: MacroDef | null = MacroStore.findMacro(mapping.macros, c.macroId);
      info.macroName = m === null ? '' : m.name;
      info.slot = c.macroValid ? MacroStore.slotOfMacro(mapping, c.macroId, slotLimit) : -1;
      out.push(info);
    }
    return out;
  }

  /**
   * 设备回读后尝试把「只有槽位、没有 macroId」的 type23 按键重新关联到本机宏库。
   * 只在**纯回读且槽位 0,1,2… 严格顺序**（上次保存顺序）时尝试，否则返回 0、不动模型：
   * 关联错宏比不关联更危险。调用方需先保留旧宏库（宏库是应用侧数据，不随设备映射回读清空）。
   */
  static relinkReadback(mapping: EditMapping, slotLimit: number = MACRO_SLOT_MAX): number {
    const cs: Array<EditControl> = mapping.controls;
    const legacy: Array<EditControl> = [];
    let expected: number = 0;
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type !== XyOp.TYPE_MACRO_UTMAN) {
        continue;
      }
      if (c.macroId !== 0 || c.macroIndex < 0) {
        return 0; // 混合态（已有宏 id / 空 type23）不猜
      }
      if (c.macroIndex !== expected) {
        return 0; // 槽位非严格顺序（重复引用等）不猜
      }
      expected++;
      legacy.push(c);
    }
    if (legacy.length === 0) {
      return 0;
    }
    const set: MacroSet = new MacroSet();
    set.macros = mapping.macros;
    // 宏库按「上次保存时的槽位顺序」摆放时，前 legacy.length 个就是各槽宏；要求 id 不重复
    const ordered: Array<MacroDef> = MacroCodec.orderForDevice(set, slotLimit);
    if (ordered.length < legacy.length) {
      return 0;
    }
    for (let i = 0; i < legacy.length; i++) {
      if (ordered[i].actions.length === 0) {
        return 0;
      }
      if (i > 0 && ordered[i].macroId === ordered[i - 1].macroId) {
        return 0; // 同 id 重复占槽时回读槽位已被 HashMap 覆盖，无法反推
      }
    }
    // 试写 macroId 后模拟槽位，确认槽位与回读完全一致才保留
    for (let i = 0; i < legacy.length; i++) {
      legacy[i].macroId = ordered[i].macroId;
      legacy[i].macroValid = true;
      legacy[i].macroIndex = -1;
    }
    MacroStore.syncBindings(mapping);
    // 模拟 XiaoyaoCodec.macroIndexMap：同 id 后写覆盖、先 put 后判上限
    const map: Map<number, number> = new Map<number, number>();
    let count: number = 0;
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type === XyOp.TYPE_MACRO_UTMAN && c.macroValid) {
        map.set(c.macroId, count);
        count++;
      }
    }
    let ok: boolean = true;
    for (let i = 0; i < legacy.length; i++) {
      const s: number | undefined = map.get(legacy[i].macroId);
      if (s === undefined || s !== i) {
        ok = false;
      }
    }
    if (!ok) {
      // 回滚
      for (let i = 0; i < legacy.length; i++) {
        legacy[i].macroId = 0;
        legacy[i].macroValid = false;
        legacy[i].macroIndex = i;
      }
      return 0;
    }
    return legacy.length;
  }
}
