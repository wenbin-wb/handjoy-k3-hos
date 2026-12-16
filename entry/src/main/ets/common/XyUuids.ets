/**
 * 逍遥模式（映射写入外设）专用 GATT 定义。
 * 逆向依据：com/handjoy/utman/hjdevice/g.java:22-33、z1/adl.java（V2XiaoyaoStrategy）。
 *
 * 该服务族**不是** Nordic DFU（docs/01 早期说法已由 docs/08 更正），
 * 而是 HandJoy 自研的「映射/压枪参数」通道。
 *
 * 通道语义（与 z1/adl.java 字段逐一对齐）：
 *   g.o=0x2000 服务；g.p=0x2001 模式触发（原版仅 abt.d()→adl.d(0) 写字节 0，setAutoMode 用；
 *     **回读不写 0x2001，也不用于选槽/写槽位**：abt.java:82-86、mvp/presenter/a.java:289-292、adl.java:110-112）；
 *   g.q=0x2002 回读A/降级块通道；g.r=0x2003 回读M/降级块通道；g.s=0x2004；g.t=0x2005 降级块通道；
 *   g.u=0x2006 剩余空间（agh.java:15 用 getIntValue(34, 0) 即 FORMAT_UINT16 读取，2 字节无符号小端；2026-12-15 真机复测 108 字节剩余空间）；
 *   g.v=0x2102 **主写入通道 + 回读A**；g.w=0x2103 回读M；
 *   g.x=0x2010 当前压枪档；g.y=0x2011 **写尾包 + 压枪参数**（仅 V2 且型号 type∈{3,6} 可写）；
 *   g.z=0x2100 **宏/原始写入**。
 */
export class XyUuid {
  static readonly SERVICE: string = '00002000-E619-419B-BC43-821E71A409B8';
  static readonly TRIGGER: string = '00002001-E619-419B-BC43-821E71A409B8';
  static readonly Q: string = '00002002-E619-419B-BC43-821E71A409B8';
  static readonly R: string = '00002003-E619-419B-BC43-821E71A409B8';
  static readonly S: string = '00002004-E619-419B-BC43-821E71A409B8';
  static readonly T: string = '00002005-E619-419B-BC43-821E71A409B8';
  static readonly SPACE: string = '00002006-E619-419B-BC43-821E71A409B8';
  static readonly RECOIL_CUR: string = '00002010-E619-419B-BC43-821E71A409B8';
  static readonly RECOIL_PARAM: string = '00002011-E619-419B-BC43-821E71A409B8';
  static readonly Z_RAW: string = '00002100-E619-419B-BC43-821E71A409B8';
  static readonly V_CFG: string = '00002102-E619-419B-BC43-821E71A409B8';
  static readonly W_MAP2: string = '00002103-E619-419B-BC43-821E71A409B8';
}

/** 逍遥模式写入参数（与 z1/adl.java 常量一致） */
export class XyConst {
  /** 有 0x2102 时的分块大小（adl.A=16） */
  static readonly CHUNK_PRIMARY: number = 16;
  /** 无 0x2102 时的降级分块大小（adl.A=70） */
  static readonly CHUNK_LEGACY: number = 70;
  /** 配置包最大长度（adl.java:172-173：>291 → -3） */
  static readonly MAX_BLOB: number = 291;
  /** 宏数据最大长度（adl.java:135-136：>250 → -3） */
  static readonly MAX_MACRO: number = 250;
  /** 配置包最小长度：38 字节包头 + 3 字节计数/长度 */
  static readonly MIN_BLOB: number = 41;
  /** 头块魔数 */
  static readonly HEAD_FF: number = 0xFF;
  /** 数据块魔数 */
  static readonly CHUNK_EF: number = 0xEF;
  /** 主通道（0x2102）/宏写入每块后的等待（源 adl.java:150/190 Thread.sleep(50L)） */
  static readonly WRITE_GAP_MS: number = 50;
  /** 降级路径（逐块写 adl.B）每块后的等待（源 adl.java:221 Thread.sleep(100L)） */
  static readonly WRITE_GAP_LEGACY_MS: number = 100;
  /** 单块等待应答超时（源 adl.java:191/222 poll(5000ms)；acv.java:143-160 重试延时另计） */
  static readonly ACK_TIMEOUT_MS: number = 5000;
  /** 槽位：A=1 / M=2（源：acv 传 1；回读广播 EXTRA_NO_ 1/2） */
  static readonly SLOT_A: number = 1;
  static readonly SLOT_M: number = 2;

  /**
   * 写入/回读结果码（与 Android 原版逐一对齐；证据见各条注释）：
   * - 0：成功；
   * - -1：设备剩余空间不足，写入终止（adl.java:264-266）；
   * - -2：等待写应答超时（adl.java:194-200；acv.java:143-147 等 1000ms 重试）；
   * - -3：数据超长（映射 >291：adl.java:172-173；宏 >250：adl.java:135-136）；
   * - -4：无可用写入通道（宏：adl.v==null，adl.java:131-132）；
   * - -96：写入过程异常（abt.java:144-147；acv.java:162-170 映射为「数据异常」）；
   * - -97：非 adl 策略/不支持写入（abt.java:114、abx.java:32；acv.java:131-135 等 3000ms 重试）；
   * - -98：未选择游戏（包名为空，abt.java:96-98）；**本层 API 不携带游戏包名，不会返回该码**，
   *        仅在 HjSession.writeDeviceConfig 业务层之外的概念中存在；
   * - -99：配置数据为空（abt.java:99-101；acv.java:168-170 映射为「没有数据」）。
   * 无法区分的场景（如设备端返回非 0 的写入状态）统一按 -96 或 -2 处理并在调用处注释。
   */
  static readonly ERR_OK: number = 0;
  static readonly ERR_NO_SPACE: number = -1;
  static readonly ERR_TIMEOUT: number = -2;
  static readonly ERR_TOO_LONG: number = -3;
  static readonly ERR_NO_CHANNEL: number = -4;
  static readonly ERR_EXCEPTION: number = -96;
  static readonly ERR_NOT_ADL: number = -97;
  static readonly ERR_EMPTY_PKG: number = -98;
  static readonly ERR_PARAM_NULL: number = -99;
  /** 0x2006 剩余空间读取失败（不足 2 字节）：返回 -1（与 ERR_NO_SPACE 同值但语义是读取失败，见 agh.java:15） */
  static readonly SPACE_UNKNOWN: number = -1;

  /** 结果码 → 中文可读说明（供编辑器和设备页展示；文案对应 adl.java:258-285、acv.java:162-170） */
  static describeError(code: number): string {
    switch (code) {
      case XyConst.ERR_OK:
        return '成功';
      case XyConst.ERR_NO_SPACE:
        return '设备剩余空间不足，写入已终止';
      case XyConst.ERR_TIMEOUT:
        return '写入超时（可能是 GATT 133 / 连接拥挤），请靠近键盘后重试';
      case XyConst.ERR_TOO_LONG:
        return '数据超长（映射上限 291 字节、宏上限 250 字节）';
      case XyConst.ERR_NO_CHANNEL:
        return '设备没有可用的写入通道';
      case XyConst.ERR_EXCEPTION:
        return '数据异常，请重新设置';
      case XyConst.ERR_NOT_ADL:
        return '当前设备暂不支持写入外设（不是可写的 V2 策略），请确认机型后重试';
      case XyConst.ERR_EMPTY_PKG:
        return '未选择游戏（包名为空）；本机写入层不产生该码';
      case XyConst.ERR_PARAM_NULL:
        return '没有可写入的数据，请重新设置';
      // #53/#75④：GATT 失败保留 BusinessError.code 原值（本机 SDK 为 2900xxx 正数），不再折叠成 -96；
      // 这里对常见码给可读说明并原样带出码值，其它正码走 default 的「未知错误（返回码 N）」。
      case 2900011:
        return '操作失败：上一次蓝牙操作尚未完成（2900011 设备忙），请稍后重试';
      case 2900099:
        return '操作失败（2900099）：蓝牙服务未完成该操作，请靠近键盘后重试';
      case 2900001:
        return '操作失败（2900001）：蓝牙服务已停止，请重开蓝牙后重试';
      case 2900003:
        return '操作失败（2900003）：蓝牙未开启';
      default:
        return `未知错误（返回码 ${code}）`;
    }
  }

  /**
   * 连接后的等待时序，数值取自原版 `z1/adi.java` 与 `z1/ade.java`：
   * 服务发现后先等 1400ms（adi.java:41-46 postDelayed），再开通知，再等 1000ms（adi.java:69 sleep）
   * 才开始读设备信息。原版靠这两段等待让设备进入可读状态；缺少等待时真机上读回的数据不完整。
   */
  static readonly CONNECT_SETTLE_MS: number = 1400;
  static readonly NOTIFY_SETTLE_MS: number = 1000;
  /** 原版判定回读数据有效的最小长度（z1/abt.java:80：length > 10） */
  static readonly MIN_READ_BYTES: number = 11;
}
