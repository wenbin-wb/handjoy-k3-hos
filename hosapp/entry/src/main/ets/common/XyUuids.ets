/**
 * 逍遥模式（映射写入外设）专用 GATT 定义。
 * 逆向依据：com/handjoy/utman/hjdevice/g.java:22-33、z1/adl.java（V2XiaoyaoStrategy）。
 *
 * 该服务族**不是** Nordic DFU（docs/01 早期说法已由 docs/08 更正），
 * 而是 HandJoy 自研的「映射/压枪参数」通道。
 *
 * 通道语义（与 z1/adl.java 字段逐一对齐）：
 *   g.o=0x2000 服务；g.p=0x2001 触发/选槽；g.q=0x2002 回读A/降级块通道；
 *   g.r=0x2003 回读M/降级块通道；g.s=0x2004；g.t=0x2005 降级块通道；
 *   g.u=0x2006 剩余空间；g.v=0x2102 **主写入通道 + 回读A**；g.w=0x2103 回读M；
 *   g.x=0x2010 当前压枪档；g.y=0x2011 **写尾包 + 压枪参数**；g.z=0x2100 **宏/原始写入**。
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
  /** 配置包最大长度（adl：>291 → -3） */
  static readonly MAX_BLOB: number = 291;
  /** 配置包最小长度：38 字节包头 + 3 字节计数/长度 */
  static readonly MIN_BLOB: number = 41;
  /** 头块魔数 */
  static readonly HEAD_FF: number = 0xFF;
  /** 数据块魔数 */
  static readonly CHUNK_EF: number = 0xEF;
  /** 每块写入后的等待（源 Thread.sleep(50)） */
  static readonly WRITE_GAP_MS: number = 50;
  /** 单块等待应答超时（源 5000ms） */
  static readonly ACK_TIMEOUT_MS: number = 5000;
  /** 槽位：A=1 / M=2（源：acv 传 1；回读广播 EXTRA_NO_ 1/2） */
  static readonly SLOT_A: number = 1;
  static readonly SLOT_M: number = 2;

  /**
   * 连接后的等待时序，数值取自原版 `z1/adi.java` 与 `z1/ade.java`：
   * 服务发现后先等 1400ms（adi.java:41-46 postDelayed），再开通知，再等 1000ms（adi.java:69 sleep）
   * 才开始读设备信息。原版靠这两段等待让设备进入可读状态；缺少等待时真机上读回的数据不完整。
   */
  static readonly CONNECT_SETTLE_MS: number = 1400;
  static readonly NOTIFY_SETTLE_MS: number = 1000;
  /** 向 0x2001 写槽位号后、读取映射前的等待（原版写后由设备经通知回传，这里保守等待） */
  static readonly READ_SLOT_SETTLE_MS: number = 300;
  /** 原版判定回读数据有效的最小长度（z1/abt.java:80：length > 10） */
  static readonly MIN_READ_BYTES: number = 11;
}
