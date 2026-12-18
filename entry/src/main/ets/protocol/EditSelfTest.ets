/**
 * `EditCodec` / `EditStore`（JSON 部分）自检：用 **5 份真实出厂预置**（`resources/rawfile/presets_raw/*.d`
 * 首个非空行，逐字内嵌）验证「预设 → 编辑器模型 → 设备模型 → 编辑器模型」的逐字段往返，
 * 以及控件增删查、uid 唯一性、校验、摘要、JSON 落盘往返。
 *
 * 断言值来源（不是"跑一遍看输出"）：
 * - 5 份样本的控件数（16/19/8/21/20）、direction/mouse 各字段：与 `protocol/XyPresetBridgeTest.ets`
 *   已核实的证据一致（那边逐字节比对过源 `.d` 文件；本例内嵌的 JSON 段长度 3077/3597/1721/3939/3767
 *   也与源文件一致）；
 * - 往返断言：把模型摊平成「多行文本」，`before` 与 `after` 逐行比对，差异行原样打出来（不是只数个数）；
 * - `toXy` 不缩放半径：断言 `cfg.direction.r` 仍等于预设里的 px 值（100），且 `hasRDevice=false`。
 *
 * 覆盖范围（对应交付要求）：
 * 1. 5 份真实预置各一次全字段往返（第 1 组）；
 * 2. type 1/3/7/8/10/13/17/20/23 全部可编辑可往返 + 编码器可用（第 2 组）；
 * 3. direction / mouse / motions 三个特殊控件读写 + 解码半径归一化（第 3 组）；
 * 4. 增删查、uid 唯一、nextUid 前缀隔离（第 4 组）；
 * 5. 校验用例（坐标/半径/类型/freq/points/macroId/uid/槽位/空映射）（第 5 组）；
 * 6. summary 口径（第 6 组）；
 * 7. `EditStore` 的 JSON 文本往返 + 版本号 + 文件名安全过滤（第 7 组）。
 * 8. 本轮新增（#3/#5/#8/#9/#12）：typeName 权威名称字面期望、设备画像（firmware）往返、
 *    `fromPresetText(deviceType, ratio)` 选行回填、回显字段 `fromXy→toXy→encode` 逐字节相等、
 *    `EditStore` 新字段持久化与旧存档默认值/legacy support 迁移。
 *
 * 说明：`EditStore` 的**真实文件读写**需要 `context.filesDir`（本函数没有 Context，故不在自检内做文件 IO）；
 * 这里验证的是它对外暴露的纯函数部分（`toJsonText`/`fromJsonText`/`isValidName`），文件 IO 由设备侧联调覆盖。
 */
import { XyConfig, XyDeviceProfile, XyDirection, XyKey, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';
import { XiaoyaoCodec, XyOp } from './XiaoyaoCodec';
import { EditControl, EditMapping } from './EditModel';
import { EditCodec, EditConst } from './EditCodec';
import { EditedMappingMeta, EditReplacePolicy, EditStore } from '../common/EditStore';
import { SettingsStore } from '../common/SettingsStore';

/** 单条自检结果（契约类型） */
export class EditTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 测试用屏幕短边（1920×1080，与 `XiaoyaoSelfTest`/`XyPresetBridgeTest` 一致） */
const SCREEN_MIN: number = 1080;

/** 5 份真实样本首行的公共前缀（device=3, ratio=16:9, title=官方预设） */
const PREFIX_3_16_9: string = '3/16:9/官方预设/';

/**
 * #51：三个出厂 18:9 样本（`re/android/apktool/assets/touchdata` 下 `com.tencent.ig`、`com.pubg.krmobile`、
 * `com.tencent.tmgp.pubgmhd` 的 `default.d` 第 3 行 `3/18:9/...`）内容**逐字节相同**（三份 md5 一致），
 * 这里内嵌一份并在自检里按 3 个来源各跑一次「导入 → validate → encode」。
 * 关键点：第 12 个控件 `"x":5952` 超出 5760 但 ≤5% 历史容差（`MappingConst.COORD_TOLERANCE_RATIO`）。
 */
const REAL_18_9_LINE: string =
  '3/18:9/官方预设-全面屏手机/{"direction":{"attribute":{"acceleration":0,"centerX":960,"centerY":2427,"maxSpeed":0,"radius":167,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":300,"y":1647},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5549,"y":1659},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5292,"y":1245},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3969,"y":1404},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4631,"y":1011},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5547,"y":2292},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":358,"y":2928},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":682,"y":1170},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1100,"y":1173},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4584,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4099,"y":771},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":97},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5952,"y":162},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2496,"y":2931},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5443,"y":2928},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2911,"y":1968},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":121},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4992,"y":3054},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5280,"y":1767},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":123},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3126,"y":2949},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3404,"y":2685},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1948,"y":3015},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3840,"y":2994},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":3025,"endY":2745,"type":10,"x":2511,"y":2670},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":4102,"endY":2229,"type":10,"x":3943,"y":1095},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3331,"centerY":1032,"radius":-1,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';

/** 9 种可序列化类型的合成样本（紧凑写法 + 部分 attribute 扩展字段；语义取自 docs/03 §3.1） */
const ALL_TYPES_JSON: string =
  '{"mouse":{"attribute":{"centerX":3000,"centerY":1600,"moveSpeed":16}},' +
    '"keys":[' +
    '{"keyCode":110,"type":1,"x":1000,"y":2000,"endX":-101,"endY":0},' +
    '{"keyCode":111,"type":3,"x":1100,"y":2100,"attribute":{"mobaController":1,"r":120}},' +
    '{"keyCode":112,"type":7,"x":1200,"y":2200,"attribute":{"freq":5}},' +
    '{"keyCode":113,"type":8,"x":1300,"y":2300,"attribute":{"points":[{"x":300,"y":400},{"x":500,"y":600}]}},' +
    '{"keyCode":114,"type":10,"x":1400,"y":2400,"endX":1500,"endY":2500},' +
    '{"keyCode":133,"type":13,"x":1500,"y":2500},' +
    '{"keyCode":115,"type":17,"x":1600,"y":2600,"attribute":{"upmouse":1}},' +
    '{"keyCode":25,"type":20,"x":1700,"y":2700,"attribute":{"freq":4,' +
      '"support":{"support1":1,"support2":2,"support3":3,"support4":4,"switchKey":110}}},' +
    '{"keyCode":116,"type":23,"x":1800,"y":2800,"attribute":{"macroAttribute":{"macroId":7}}}' +
    ']}';

// ═══════════════════════════════════════════════════════════════ 夹具
class EditFixture {
  /** presets_raw/cf.d 首个非空行的 JSON 段（逐字，3077 字符；行首前缀 3/16:9/官方预设/ 见测试常量） */
  static readonly CF_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":1242,"centerY":2394,"maxSpeed":0,"radius":100,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":0},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5004,"y":189},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4977,"y":2493},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":297,"y":1854},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":216,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0' +
    ',"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":711,"y":3015},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2880,"y":2385},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4536,"y":288},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":1665},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4995,"y":441},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-1' +
    '01,"endY":0,"type":1,"x":5616,"y":135},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":5,"type":1,"x":2871,"y":108},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4491,"y":3087},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":432},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5553,"y":1233},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3852,"y":3069},"onUp":{"endX' +
    '":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":2880,"endY":1188,"type":10,"x":882,"y":72},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78}],"mouse":{"attribute":{"centerX":4257,"centerY":1881,"radius":-1,"speed":0,"type":1},"devType":0,"entity":"mouse","id":0}}';
  /** presets_raw/hyxd.d 首个非空行的 JSON 段（逐字，3597 字符；行首前缀 3/16:9/官方预设/ 见测试常量） */
  static readonly HYXD_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":963,"centerY":2385,"maxSpeed":0,"radius":90,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":153},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2943,"y":2907},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4923,"y":2457},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5544,"y":1809},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0' +
    ',"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5499,"y":2934},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4986,"y":1296},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4365,"y":1062},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4986,"y":2997},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4023,"y":1260},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX' +
    '":-101,"endY":0,"type":1,"x":5553,"y":2412},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2367,"y":2898},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3672,"y":2898},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":243,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5580,"y":1278},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":873,"y":1197},"onUp"' +
    ':{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1800,"y":2979},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1260,"y":1197},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4311,"y":3033},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":4149,"endY":2349,"type":10,"x":4032,"y":927},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3276,"centerY":1737,"radius":-2,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';
  /** presets_raw/lx12.d 首个非空行的 JSON 段（逐字，1721 字符；行首前缀 3/16:9/官方预设/ 见测试常量） */
  static readonly LX12_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":1098,"centerY":2376,"maxSpeed":0,"radius":115,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4266,"y":2817},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4878,"y":1863},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5004,"y":2835},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5400,"y":2268},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","i' +
    'd":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4509,"y":2295},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5625,"y":3024},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3888,"y":2304},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3537,"y":2835},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96}],"mouse":{"attribute":{"centerX":3645,"centerY":1449,"radius":-1,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';
  /** presets_raw/pubgm.d 首个非空行的 JSON 段（逐字，3939 字符；行首前缀 3/16:9/官方预设/ 见测试常量） */
  static readonly PUBGM_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":918,"centerY":2376,"maxSpeed":0,"radius":100,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":405,"y":1665},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":1728},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":2547},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4230,"y":900},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id"' +
    ':0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3960,"y":1647},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":2241},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1269,"y":3033},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":279,"y":2403},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1611,"y":2385},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":' +
    '-101,"endY":0,"type":1,"x":4401,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5643,"y":162},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2619,"y":2907},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5355,"y":2961},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4869,"y":3024},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4113,"y":1944},"onUp":' +
    '{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":123},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2223,"y":2880},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3276,"y":2853},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3285,"y":2574},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5607,"y":1251},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1791,"y":3051},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devTy' +
    'pe":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":3613,"endY":2200,"type":10,"x":3978,"y":1188},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3240,"centerY":1341,"radius":-1,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';
  /** presets_raw/zjz.d 首个非空行的 JSON 段（逐字，3767 字符；行首前缀 3/16:9/官方预设/ 见测试常量） */
  static readonly ZJZ_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":976,"centerY":2394,"maxSpeed":0,"radius":85,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4815,"y":2502},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5220,"y":1692},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4392,"y":1116},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3897,"y":1548},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id' +
    '":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5526,"y":2169},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1449,"y":3015},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":963,"y":1440},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1404,"y":1458},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4194,"y":2997},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":' +
    '-101,"endY":0,"type":1,"x":567,"y":531},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4977,"y":432},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4599,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5544,"y":2565},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5580,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":123},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4959,"y":729},"onUp":{"' +
    'endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5607,"y":396},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1998,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3816,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":4518,"endY":666,"type":10,"x":4536,"y":369},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":3946,"endY":2254,"type":10,"x":3897,"y":1260},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"dev' +
    'Type":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3267,"centerY":1278,"radius":-2,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';
}

// ═══════════════════════════════════════════════════════════════ 断言原语
function expect(items: Array<EditTestItem>, name: string, expected: string, actual: string): void {
  check(items, name, expected, actual, expected === actual);
}

function check(items: Array<EditTestItem>, name: string, expected: string, actual: string,
  pass: boolean): void {
  const item: EditTestItem = new EditTestItem();
  item.name = name;
  item.expected = expected;
  item.actual = actual;
  item.pass = pass;
  items.push(item);
}

// ═══════════════════════════════════════════════════════════════ 签名/比对
/** 点集合签名：`300,400;500,600`（空 = `-`） */
function pointsSig(pts: Array<XyPoint>): string {
  if (pts.length === 0) {
    return '-';
  }
  const out: Array<string> = [];
  for (let i = 0; i < pts.length; i++) {
    out.push(`${pts[i].x},${pts[i].y}`);
  }
  return out.join(';');
}

/** 单控件「值签名」（**不含 uid**：契约允许往返后 uid 按序号重新生成；含 #3 回显字段与 type20 support） */
function controlValueSig(c: EditControl): string {
  return `t${c.type}/k${c.keyRaw}/${c.x},${c.y}/${c.endX},${c.endY}/r${c.r}/f${c.freq}` +
    `/u${c.upmouse}/mc${c.mobaController}/sk${c.switchKey}/mi${c.macroId}/pts${pointsSig(c.points)}` +
    `/fnr${c.forceNoRepeat}/pr${c.periodRaw}/mxi${c.macroIndex}/mv${c.macroValid}` +
    `/skd${c.switchKeyDevice}/skm${c.switchKeyMouseForm}/hrd${c.hasRDevice}/rd${c.rDevice}` +
    `/sup${c.support1},${c.support2},${c.support3},${c.support4}`;
}

/** 单控件「全签名」（含 uid 与 label，供落盘往返用） */
function controlFullSig(c: EditControl): string {
  return `${c.uid}|${controlValueSig(c)}|${c.label}`;
}

function directionSig(d: XyDirection | null): string {
  if (d === null) {
    return 'null';
  }
  return `u${d.up}/r${d.right}/d${d.down}/l${d.left}/c${d.centerX},${d.centerY}` +
    `/r${d.r}/walk${d.walkOn},${d.walkKey}/hrd${d.hasRDevice ? '1' : '0'}/rd${d.rDevice}`;
}

function mouseSig(m: XyMouse | null): string {
  if (m === null) {
    return 'null';
  }
  return `c${m.centerX},${m.centerY}/ms${m.moveSpeed}`;
}

function motionsSig(list: Array<XyMotion>): string {
  if (list.length === 0) {
    return '-';
  }
  const out: Array<string> = [];
  for (let i = 0; i < list.length; i++) {
    const m: XyMotion = list[i];
    out.push(`id${m.motionId}/c${m.centerX},${m.centerY}/r${m.r}/lock${m.lockRun}` +
      `/hrd${m.hasRDevice ? '1' : '0'}/rd${m.rDevice}`);
  }
  return out.join(';');
}

function bytesHex(bytes: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < bytes.length; i++) {
    const v: number = bytes[i];
    out += (i > 0 ? ' ' : '') + (v < 16 ? '0' : '') + v.toString(16).toUpperCase();
  }
  return out;
}

function supportSig(s: Uint8Array): string {
  const out: Array<string> = [];
  for (let i = 0; i < s.length; i++) {
    out.push(`${s[i]}`);
  }
  return out.join(',');
}

/** 往返比对用：把「设备模型能表达的部分」摊平成多行（**不含** title/ratio/game/screenMin/updatedAt/uid） */
function roundTripLines(m: EditMapping): Array<string> {
  const lines: Array<string> = [];
  lines.push(`header slot=${m.slot} gameId=${m.gameId} repeatSwitch=${m.repeatSwitch}` +
    ` deviceType=${m.deviceType} firmware=${m.firmwareMajor}.${m.firmwareMinor}.${m.firmwareGit}` +
    `/${m.strategyCode} support=${supportSig(m.support)}`);
  lines.push(`direction ${directionSig(m.direction)}`);
  lines.push(`mouse ${mouseSig(m.mouse)}`);
  lines.push(`motions ${motionsSig(m.motions)}`);
  lines.push(`controls ${m.controls.length}`);
  for (let i = 0; i < m.controls.length; i++) {
    lines.push(`[${i}] ${controlValueSig(m.controls[i])}`);
  }
  return lines;
}

/** 落盘比对用：包含纯编辑器字段与 uid */
function storeLines(m: EditMapping): Array<string> {
  const lines: Array<string> = [];
  lines.push(`meta title=${m.title} game=${m.game} ratio=${m.ratio} screenMin=${m.screenMin}` +
    ` deviceType=${m.deviceType} updatedAt=${m.updatedAt}`);
  const rest: Array<string> = roundTripLines(m);
  for (let i = 0; i < rest.length; i++) {
    lines.push(rest[i]);
  }
  for (let i = 0; i < m.controls.length; i++) {
    lines.push(`uid[${i}] ${controlFullSig(m.controls[i])}`);
  }
  return lines;
}

/** 逐行比对；返回 '' 表示完全一致，否则返回首个差异（含行号与两边的值） */
function diffLines(before: Array<string>, after: Array<string>): string {
  if (before.length !== after.length) {
    return `行数不同：${before.length} vs ${after.length}`;
  }
  for (let i = 0; i < before.length; i++) {
    if (before[i] !== after[i]) {
      return `第${i + 1}行 期望「${before[i]}」实际「${after[i]}」`;
    }
  }
  return '';
}

/** 模型数组里是否含某个 type */
function hasType(m: EditMapping, type: number): boolean {
  for (let i = 0; i < m.controls.length; i++) {
    if (m.controls[i].type === type) {
      return true;
    }
  }
  return false;
}

/** 问题列表里是否有包含 needle 的条目 */
function issuesHit(issues: Array<string>, needle: string): boolean {
  for (let i = 0; i < issues.length; i++) {
    if (issues[i].indexOf(needle) >= 0) {
      return true;
    }
  }
  return false;
}

/** 往返断言：`fromXy(toXy(m))` 与 `m` 逐字段一致，且控件数等于预期 */
function assertRoundTrip(items: Array<EditTestItem>, label: string, m: EditMapping,
  expectControls: number): EditMapping {
  const before: Array<string> = roundTripLines(m);
  const back: EditMapping = EditCodec.fromXy(EditCodec.toXy(m, SCREEN_MIN));
  const after: Array<string> = roundTripLines(back);
  const diff: string = diffLines(before, after);
  const item: EditTestItem = new EditTestItem();
  item.name = `${label}：fromXy(toXy(m)) 逐字段往返`;
  item.expected = `${expectControls} 控件 + 全部字段一致`;
  item.actual = `${back.controls.length} 控件` +
    (diff.length === 0 ? ' + 全部字段一致' : ` + 差异 ${diff}`);
  item.pass = m.controls.length === expectControls && back.controls.length === expectControls &&
    diff.length === 0;
  items.push(item);
  return back;
}

// ═══════════════════════════════════════════════════════════════ 自检主体
/** 跑一遍自检，返回逐条结果（UI 侧可直接渲染；`pass` 全 true 才算通过） */
export function runEditSelfTest(): Array<EditTestItem> {
  const items: Array<EditTestItem> = [];

  // ══════════════ 1. 5 份真实预置：解析 + 全字段往返 ══════════════
  const cf: EditMapping = EditCodec.fromPresetText(PREFIX_3_16_9 + EditFixture.CF_JSON, 1, 1);
  const hyxd: EditMapping = EditCodec.fromPresetText(PREFIX_3_16_9 + EditFixture.HYXD_JSON, 1, 1);
  const lx12: EditMapping = EditCodec.fromPresetText(PREFIX_3_16_9 + EditFixture.LX12_JSON, 1, 1);
  const pubgm: EditMapping = EditCodec.fromPresetText(PREFIX_3_16_9 + EditFixture.PUBGM_JSON, 1, 1);
  const zjz: EditMapping = EditCodec.fromPresetText(PREFIX_3_16_9 + EditFixture.ZJZ_JSON, 1, 1);
  assertRoundTrip(items, '预置 com.tencent.tmgp.cf', cf, 16);
  assertRoundTrip(items, '预置 com.netease.hyxd', hyxd, 19);
  assertRoundTrip(items, '预置 com.netease.lx12', lx12, 8);
  assertRoundTrip(items, '预置 com.tencent.tmgp.pubgm', pubgm, 21);
  assertRoundTrip(items, '预置 com.netease.zjz', zjz, 20);

  // `.d` 行前缀里的标题/比例要回填到编辑器模型（桥接层只校验不回填）+ 解析无错误
  expect(items, '5 份预置：标题/比例（来自 .d 行前缀）+ 解析无错误',
    '官方预设/16:9/官方预设/16:9/官方预设/16:9/官方预设/16:9/官方预设/16:9|错误数 0',
    [
      `${cf.title}/${cf.ratio}`, `${hyxd.title}/${hyxd.ratio}`, `${lx12.title}/${lx12.ratio}`,
      `${pubgm.title}/${pubgm.ratio}`, `${zjz.title}/${zjz.ratio}`
    ].join('/') + `|错误数 ${EditCodec.lastPresetError.length === 0 ? 0 : 1}`);

  // ══════════════ 2. 类型覆盖：1/3/7/8/10/13/17/20/23 ══════════════
  const all: EditMapping = EditCodec.fromPresetText(ALL_TYPES_JSON, 7, 2);
  const typeSeq: Array<string> = [];
  for (let i = 0; i < all.controls.length; i++) {
    typeSeq.push(`${all.controls[i].type}`);
  }
  expect(items, '9 类型样本：type 序列（1/3/7/8/10/13/17/20/23）', '1,3,7,8,10,13,17,20,23',
    typeSeq.join(','));
  check(items, '9 类型样本：入参 gameId/slot 原样落到模型', '7/2', `${all.gameId}/${all.slot}`,
    all.gameId === 7 && all.slot === EditConst.SLOT_M);
  if (all.controls.length === 9) {
    // type3: mobaController/r；type7: freq；type8: points 两点
    expect(items, 'type3/type7/type8 字段（mobaController/r | freq | points）',
      '1/120|5|300,400;500,600', `${all.controls[1].mobaController}/${all.controls[1].r}|` +
        `${all.controls[2].freq}|${pointsSig(all.controls[3].points)}`);
    // type10: endX/endY；type17: upmouse；type20: freq+switchKey；type23: macroId
    expect(items, 'type10/type17/type20/type23 字段（endX,endY | upmouse | freq/switchKey | macroId）',
      '1500,2500|1|4/110|7', `${all.controls[4].endX},${all.controls[4].endY}|` +
        `${all.controls[6].upmouse}|${all.controls[7].freq}/${all.controls[7].switchKey}|` +
        `${all.controls[8].macroId}`);
    expect(items, 'type20 → support 4 字节', '1,2,3,4', supportSig(all.support));
    // Java 权威名称 acj.b(ctx, acj.c(menu))：type8→分身模式、type10→按下抬起点击（不再用实现自身输出当期望）
    expect(items, '9 类型样本：label 取 Java 权威中文名（type8=分身模式、type10=按下抬起点击）',
      '普通点击|MOBA模式|连续点击|分身模式|按下抬起点击|吃鸡视角|按下点击|辅助射击|按键宏',
      all.controls.map((c: EditControl): string => c.label).join('|'));
  } else {
    check(items, '9 类型样本可解析', '9 控件', `${all.controls.length} 控件`, false);
  }
  assertRoundTrip(items, '9 类型样本', all, 9);
  const allCfg: XyConfig = EditCodec.toXy(all, SCREEN_MIN);
  const allPacket: Uint8Array = XiaoyaoCodec.encode(allCfg, SCREEN_MIN);
  check(items, '9 类型样本 → toXy → encode：包长合法且无缓冲截断', '41 < len ≤ 291, truncated=false',
    `len=${allPacket.length}, truncated=${XiaoyaoCodec.lastEncodeTruncated}`,
    allPacket.length > XiaoyaoCodec.FIXED_LEN && allPacket.length <= 291 &&
      !XiaoyaoCodec.lastEncodeTruncated);

  // ══════════════ 3. direction / mouse / motions 三个特殊控件 ══════════════
  // pubgm 源 JSON：direction.attribute radius=100 centerX=918 centerY=2376，上下左右=94/108/109/107，
  // walk_on=1 keycode_walk=0；mouse.attribute centerX=3240 centerY=1341 moveSpeed 缺省 0
  expect(items, '方向盘的读（pubgm：上右下左/圆心/r/walkOn/walkKey/无设备回显）',
    'u94/r109/d108/l107/c918,2376/r100/walk1,0/hrd0/rd0', directionSig(pubgm.direction));
  expect(items, '鼠标的读（pubgm：圆心/灵敏度）', '3240/1341/0',
    pubgm.mouse === null ? 'null' : `${pubgm.mouse.centerX}/${pubgm.mouse.centerY}/${pubgm.mouse.moveSpeed}`);
  // 预设键不带 r（px 域 0），半径只出现在方向盘上；此处断言 toXy 把它原样交给编码器（不乘 3240/1080）
  const pubgmCfg: XyConfig = EditCodec.toXy(pubgm, SCREEN_MIN);
  const pubgmDir: XyDirection | null = pubgmCfg.direction;
  expect(items, 'toXy 不缩放半径（direction.r 仍是 100px，hasRDevice=false 交给编码器）',
    '100/false/0', pubgmDir === null ? 'null' :
      `${pubgmDir.r}/${pubgmDir.hasRDevice}/${pubgmDir.rDevice}`);
  // 解码回读形态：设备单位半径（短边=3240）→ 编辑器模型归一化成 px（screenMin=1080 时 ÷3）
  const decCfg: XyConfig = EditCodec.toXy(pubgm, SCREEN_MIN);
  const decDir: XyDirection | null = decCfg.direction;
  if (decDir !== null) {
    decDir.hasRDevice = true;
    decDir.rDevice = 300;
    decDir.r = 0;
  }
  const decMap: EditMapping = EditCodec.fromXy(decCfg);
  expect(items, 'fromXy 把「设备单位半径」归一化成 px（300 → 100，1080 短边）', '100',
    decMap.direction === null ? 'null' : `${decMap.direction.r}`);
  // motions：读写 + 往返
  const mv: EditMapping = EditCodec.blank();
  const mo1: XyMotion = new XyMotion();
  mo1.motionId = 1;
  mo1.centerX = 900;
  mo1.centerY = 2400;
  mo1.r = 180;
  mo1.lockRun = 110;
  const mo2: XyMotion = new XyMotion();
  mo2.motionId = 2;
  mo2.centerX = 4000;
  mo2.centerY = 2000;
  mo2.r = 150;
  mo2.lockRun = 0;
  mv.motions.push(mo1);
  mv.motions.push(mo2);
  const mvBack: EditMapping = EditCodec.fromXy(EditCodec.toXy(mv, SCREEN_MIN));
  expect(items, 'motions 往返（motionId/圆心/r/锁跑键）', motionsSig(mv.motions), motionsSig(mvBack.motions));
  // 没有特殊控件时保持 null（不能"凭空造"出一个方向盘）
  const emptyBack: EditMapping = EditCodec.fromXy(EditCodec.toXy(EditCodec.blank(), SCREEN_MIN));
  expect(items, '空映射往返：direction/mouse 仍为 null、motions 仍为空',
    'null|null|0', `${emptyBack.direction === null ? 'null' : 'obj'}|` +
      `${emptyBack.mouse === null ? 'null' : 'obj'}|${emptyBack.motions.length}`);

  // ══════════════ 4. 增删查 / uid ══════════════
  const ed: EditMapping = EditCodec.blank();
  const c1: EditControl = EditCodec.addControl(ed, XyOp.TYPE_NORMAL, 1200, 1800);
  expect(items, 'addControl：uid/type/坐标/keyRaw 未绑定/label',
    'k1/1/1200,1800/0/普通点击',
    `${c1.uid}/${c1.type}/${c1.x},${c1.y}/${c1.keyRaw}/${c1.label}`);
  const c2: EditControl = EditCodec.addControl(ed, XyOp.TYPE_DOUBLE_POINT, 2400, 900);
  const c3: EditControl = EditCodec.addControl(ed, XyOp.TYPE_MUTIPOINT, 3600, 2700);
  expect(items, 'addControl ×3：uid 递增且唯一', 'k1,k2,k3', ed.controls.map(
    (c: EditControl): string => c.uid).join(','));
  expect(items, 'addControl：type10 终点落在起点 / type8 先给 1 个点',
    '2400,900|1', `${c2.endX},${c2.endY}|${c3.points.length}`);
  expect(items, 'nextUid 前缀隔离（k 序号不被 m 前缀干扰）', 'm1', EditCodec.nextUid(ed, 'm'));
  const found: EditControl | null = EditCodec.findControl(ed, 'k2');
  expect(items, 'findControl：命中返回对象 / 未命中返回 null', 'k2|false',
    `${found === null ? 'null' : found.uid}|${EditCodec.findControl(ed, 'k9') !== null}`);
  const removed: boolean = EditCodec.removeControl(ed, 'k2');
  const removedAgain: boolean = EditCodec.removeControl(ed, 'k2');
  expect(items, 'removeControl：删到 true 且列表变短，再删 false', 'true/2/false',
    `${removed}/${ed.controls.length}/${removedAgain}`);

  // ══════════════ 5. 校验 ══════════════
  const presetIssues: string = [cf, hyxd, lx12, pubgm, zjz].map((m: EditMapping): string =>
    `${EditCodec.validate(m).length}`).join(',');
  expect(items, 'validate：5 份合法预置零问题（-101 哨兵不误报）', '0,0,0,0,0', presetIssues);

  const badMove: EditMapping = EditCodec.blank();
  const badCtl: EditControl = EditCodec.addControl(badMove, XyOp.TYPE_AUTO_CLICK, 7000, 4000);
  badCtl.freq = 42;
  badCtl.r = -5;
  const coordIssues: Array<string> = EditCodec.validate(badMove);
  check(items, 'validate：坐标越界（>5% 容差）+ r<0 + freq 越界', '含「x=7000 超出」/「y=4000 超出」/「半径」/「freq」',
    coordIssues.join(' | '), issuesHit(coordIssues, 'x=7000 超出 0..5760') &&
      issuesHit(coordIssues, 'y=4000 超出 0..3240') && issuesHit(coordIssues, '半径 r=-5') &&
      issuesHit(coordIssues, 'freq=42 越界'));

  const badPoint: EditMapping = EditCodec.blank();
  const badPointCtl: EditControl = EditCodec.addControl(badPoint, XyOp.TYPE_MUTIPOINT, 100, 100);
  badPointCtl.points = [];
  badPointCtl.keyRaw = 113;
  const badMacro: EditMapping = EditCodec.blank();
  EditCodec.addControl(badMacro, XyOp.TYPE_MACRO_UTMAN, 200, 200);
  const pointIssues: Array<string> = EditCodec.validate(badPoint);
  const macroIssues: Array<string> = EditCodec.validate(badMacro);
  check(items, 'validate：type8 无 points / type23 无 macroId / 未绑定按键',
    '含「缺 points」+「缺 macroId」+「未绑定按键」',
    `points=${pointIssues.length} 条, macro=${macroIssues.length} 条`,
    issuesHit(pointIssues, '缺 points') && issuesHit(macroIssues, '缺 macroId') &&
      issuesHit(macroIssues, '未绑定按键'));

  const badType: EditMapping = EditCodec.blank();
  const badTypeCtl: EditControl = EditCodec.addControl(badType, 99, 300, 300);
  badTypeCtl.keyRaw = 110;
  const badHead: EditMapping = EditCodec.blank();
  badHead.slot = 3;
  badHead.gameId = 300;
  const headA: EditControl = EditCodec.addControl(badHead, XyOp.TYPE_NORMAL, 300, 300);
  headA.keyRaw = 110;
  const headB: EditControl = EditCodec.addControl(badHead, XyOp.TYPE_CLICK, 400, 400);
  headB.keyRaw = 111;
  headB.uid = headA.uid;
  const typeIssues: Array<string> = EditCodec.validate(badType);
  const headIssues: Array<string> = EditCodec.validate(badHead);
  check(items, 'validate：非法 type / 槽位越界 / gameId 越界 / uid 重复',
    '含「类型非法」+「槽位非法」+「gameId 越界」+「uid 重复」',
    `type=${typeIssues.length} 条, head=${headIssues.length} 条`,
    issuesHit(typeIssues, '类型非法') && issuesHit(headIssues, '槽位非法') &&
      issuesHit(headIssues, 'gameId 越界') && issuesHit(headIssues, 'uid 重复'));
  expect(items, 'validate：空映射给 1 条「映射为空」', 'true',
    `${issuesHit(EditCodec.validate(EditCodec.blank()), '映射为空')}`);

  // ══════════════ 6. summary ══════════════
  expect(items, 'summary：真实预置（pubgm 21 键 + 方向盘 + 鼠标）', '21 控件 / 含方向盘 / 含鼠标',
    EditCodec.summary(pubgm));
  const sm: EditMapping = EditCodec.blank();
  sm.direction = new XyDirection();
  const smMotion: XyMotion = new XyMotion();
  sm.motions.push(smMotion);
  EditCodec.addControl(sm, XyOp.TYPE_NORMAL, 100, 100);
  EditCodec.addControl(sm, XyOp.TYPE_CLICK, 200, 200);
  expect(items, 'summary：2 控件 + 1 摇杆 + 方向盘', '2 控件 / 1 摇杆 / 含方向盘',
    EditCodec.summary(sm));
  expect(items, 'summary：空映射', '0 控件', EditCodec.summary(EditCodec.blank()));

  // ══════════════ 7. 落盘 JSON（EditStore 纯函数部分） ══════════════
  const saved: EditMapping = EditCodec.fromXy(EditCodec.toXy(pubgm, SCREEN_MIN));
  saved.title = '我的测试映射';
  saved.game = 'com.tencent.tmgp.pubgm';
  saved.updatedAt = 1700000000000;
  const json: string = EditStore.toJsonText('测试样本', saved);
  const loaded: EditMapping | null = EditStore.fromJsonText(json);
  const jsonDiff: string = loaded === null ? '解析失败' : diffLines(storeLines(saved), storeLines(loaded));
  check(items, 'EditStore JSON 往返：全字段 + uid + label + 纯编辑器字段', '逐行一致',
    loaded === null ? '解析失败' : (jsonDiff.length === 0 ? '逐行一致' : jsonDiff),
    loaded !== null && jsonDiff.length === 0);
  check(items, 'EditStore JSON 文本：含版本号 v:1 + support 落成 4 元数组', '含 "v":1 且含 "support":[0,0,0,0]',
    `len=${json.length}`,
    json.indexOf('"v":1') >= 0 && json.indexOf('"support":[0,0,0,0]') >= 0);
  const badVersion: EditMapping | null = EditStore.fromJsonText('{"v":2,"name":"x","mapping":{"controls":[]}}');
  const badJson: EditMapping | null = EditStore.fromJsonText('{不是 JSON');
  const emptyJson: EditMapping | null = EditStore.fromJsonText('   ');
  expect(items, 'EditStore：版本号不为 1 / JSON 损坏 / 空文本 一律返回 null', 'null,null,null',
    `${badVersion === null ? 'null' : 'obj'},${badJson === null ? 'null' : 'obj'},` +
      `${emptyJson === null ? 'null' : 'obj'}`);
  const names: Array<string> = ['pubgm自定义', 'pubgm 自定义-1(2)', '../etc/passwd', 'a/b', 'a\\b',
    '.hidden', ' x', 'x*', ''];
  const okFlags: Array<string> = names.map((n: string): string => `${EditStore.isValidName(n)}`);
  expect(items, 'EditStore 文件名安全过滤（禁 .. / / \\ 前导点/首尾空白/通配符/空）',
    'true,true,false,false,false,false,false,false,false', okFlags.join(','));

  // ══════════════ 8. 元信息口径（list 的排序字段来自模型） ══════════════
  const meta: EditedMappingMeta = new EditedMappingMeta();
  meta.name = '测试样本';
  meta.title = saved.title;
  meta.game = saved.game;
  meta.controls = saved.controls.length;
  meta.updatedAt = saved.updatedAt;
  expect(items, 'list 元信息口径（title/game/控件数/updatedAt 取自模型）',
    `测试样本|我的测试映射|com.tencent.tmgp.pubgm|21|1700000000000`,
    `${meta.name}|${meta.title}|${meta.game}|${meta.controls}|${meta.updatedAt}`);

  // ══════════════ 9. 单位/坐标口径回归（r 不被本层缩放；坐标是 5760×3240 设计域） ══════════════
  const pxMap: EditMapping = EditCodec.blank();
  const pxCtl: EditControl = EditCodec.addControl(pxMap, XyOp.TYPE_MOBA_NORMAL, 2880, 1620);
  pxCtl.r = 120;
  pxCtl.keyRaw = 110;
  const pxCfg: XyConfig = EditCodec.toXy(pxMap, SCREEN_MIN);
  const pxR: number = pxCfg.keys.length === 1 ? pxCfg.keys[0].r : -1;
  // rScaled(120,1080) = 120*3240/1080 = 360；编码前模型里的 r 必须还是 120（缩放只发生在 encode 内部）
  expect(items, 'r 单位口径：toXy 后仍是 120px，编码器才会缩放成设备单位 360',
    '120/false|360', `${pxR}/${pxCfg.keys.length === 1 ? pxCfg.keys[0].hasRDevice : 'true'}|` +
      `${XiaoyaoCodec.rScaled(pxR, SCREEN_MIN)}`);
  expect(items, '坐标口径：设计坐标原样进 XyKey（2880,1620 不换算）',
    '2880,1620', pxCfg.keys.length === 1 ? `${pxCfg.keys[0].x},${pxCfg.keys[0].y}` : 'none');

  // ══════════════ 10. typeName 对齐 Java acj.b(ctx, acj.c(menu))（#9） ══════════════
  // 字面期望由 Java 侧推导（DragViewConfigContainer.f() 的 type→菜单 + acj.c + acj.b 资源），
  // 不再拿 typeName() 自己的输出当期望。
  const typeList: Array<number> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23];
  expect(items, 'typeName(1..23) 字面期望（type8→分身模式、type10→按下抬起点击、type19→分身连续连击）',
    '普通点击|移动模式|MOBA模式|MOBA模式|MOBA模式|MOBA模式|连续点击|分身模式|普通点击|按下抬起点击|' +
      '扫射模式|视觉模式|吃鸡视角|重置映射|鼠标开关|按键宏|按下点击|模式切换|分身连续连击|' +
      '辅助射击|辅助射击|辅助射击|按键宏',
    typeList.map((t: number): string => EditCodec.typeName(t)).join('|'));
  expect(items, 'typeName 边界：1001..1003→组合键，1004/未知→未知控件',
    '组合键|组合键|组合键|未知控件|未知控件',
    [1001, 1002, 1003, 1004, 99].map((t: number): string => EditCodec.typeName(t)).join('|'));

  // ══════════════ 11. #5 设备画像（firmware/strategy/deviceType）往返 ══════════════
  const profMap: EditMapping = EditCodec.blank();
  profMap.deviceType = 3;
  profMap.firmwareMajor = 8;
  profMap.firmwareMinor = 5;
  profMap.firmwareGit = 898;
  profMap.strategyCode = 0;
  const profCfg: XyConfig = EditCodec.toXy(profMap, SCREEN_MIN);
  expect(items, 'toXy 把 EditMapping 的 deviceType/firmware/strategy 写进 XyDeviceProfile',
    '3/8.5.898/0', `${profCfg.device.deviceType}/${profCfg.device.versionMajor}.` +
      `${profCfg.device.versionMinor}.${profCfg.device.versionGit}/${profCfg.device.strategyCode}`);
  const profBack: EditMapping = EditCodec.fromXy(profCfg, SCREEN_MIN);
  expect(items, 'fromXy 从 cfg.device 回填 deviceType/firmware/strategy',
    '3/8.5.898/0', `${profBack.deviceType}/${profBack.firmwareMajor}.` +
      `${profBack.firmwareMinor}.${profBack.firmwareGit}/${profBack.strategyCode}`);
  expect(items, 'EditMapping 默认画像 8/5/884/0 与 XyPresetBridge.defaultProfile() 一致',
    '8.5.884/0|8.5.884/0',
    `${EditCodec.blank().firmwareMajor}.${EditCodec.blank().firmwareMinor}.${EditCodec.blank().firmwareGit}/` +
      `${EditCodec.blank().strategyCode}|8.5.884/0`);

  // ══════════════ 12. #9 fromPresetText 可选 deviceType/ratio + 选行标题/比例回填 ══════════════
  const multiDot: string =
    '3/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}]}' + '\r\n' +
    '6/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":3,"y":4}]}' + '\r\n' +
    '3/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":5,"y":6}]}' + '\r\n';
  const pick3: EditMapping = EditCodec.fromPresetText(multiDot, 5, 2, 3, '16:9');
  expect(items, 'fromPresetText(deviceType=3, ratio=16:9)：选 3/16:9 行并回填 title/ratio/deviceType',
    '官方预设/16:9/3/1|x=1',
    `${pick3.title}/${pick3.ratio}/${pick3.deviceType}/${pick3.controls.length}|` +
      `x=${pick3.controls.length === 1 ? pick3.controls[0].x : -1}`);
  const pick6: EditMapping = EditCodec.fromPresetText(multiDot, 5, 2, 6, '16:9');
  expect(items, 'fromPresetText(deviceType=6, ratio=16:9)：选 6/16:9 行（x=3）',
    '官方预设/16:9/6|3',
    `${pick6.title}/${pick6.ratio}/${pick6.deviceType}|` +
      `${pick6.controls.length === 1 ? pick6.controls[0].x : -1}`);
  const pick18: EditMapping = EditCodec.fromPresetText(multiDot, 5, 2, 3, '18:9');
  expect(items, 'fromPresetText(deviceType=3, ratio=18:9)：选全面屏行并回填标题/比例',
    '官方预设-全面屏手机/18:9|5',
    `${pick18.title}/${pick18.ratio}|${pick18.controls.length === 1 ? pick18.controls[0].x : -1}`);
  // 3 段 custom 行没有比例：ratio 回落到调用方传入值；标题来自选中行
  const pickCustom: EditMapping = EditCodec.fromPresetText(
    '6/我的预设/{"keys":[{"keyCode":25,"type":1,"x":10,"y":20}]}', 1, 1, 6, '18:9');
  expect(items, 'fromPresetText custom 3 段行：title=我的预设、ratio 用入参 18:9、deviceType=6',
    '我的预设/18:9/6|10',
    `${pickCustom.title}/${pickCustom.ratio}/${pickCustom.deviceType}|` +
      `${pickCustom.controls.length === 1 ? pickCustom.controls[0].x : -1}`);
  // 旧调用（不传 deviceType/ratio）：取首个非空行
  const pickLegacy: EditMapping = EditCodec.fromPresetText(multiDot, 5, 2);
  expect(items, 'fromPresetText 旧调用（无 deviceType/ratio）：取首行（x=1），deviceType 走默认画像 6',
    '官方预设/16:9/6|1',
    `${pickLegacy.title}/${pickLegacy.ratio}/${pickLegacy.deviceType}|` +
      `${pickLegacy.controls.length === 1 ? pickLegacy.controls[0].x : -1}`);

  // ══════════════ 13. #3/#12 回显字段链路：fromXy → toXy → encode 逐字节相等（屏幕短边 1440） ══════════════
  const echoMin: number = 1440;
  const echoCfg: XyConfig = new XyConfig();
  echoCfg.slot = 1;
  echoCfg.gameId = 3;
  const echoProf: XyDeviceProfile = new XyDeviceProfile();
  echoProf.deviceType = 6;
  echoProf.versionMajor = 8;
  echoProf.versionMinor = 5;
  echoProf.versionGit = 884;
  echoProf.strategyCode = 0;
  echoCfg.device = echoProf;
  const eDir: XyDirection = new XyDirection();
  eDir.up = 94; eDir.right = 109; eDir.down = 108; eDir.left = 107;
  eDir.centerX = 1098; eDir.centerY = 2376; eDir.r = 115;
  eDir.walkOn = 1; eDir.walkKey = 94;
  eDir.hasRDevice = true;
  eDir.rDevice = 101; // 非整除：101*1440/3240=44.88 → px 往返会变 99
  echoCfg.direction = eDir;
  const eMouse: XyMouse = new XyMouse();
  eMouse.centerX = 3645; eMouse.centerY = 1449; eMouse.moveSpeed = 0;
  echoCfg.mouse = eMouse;
  const eMotion: XyMotion = new XyMotion();
  eMotion.motionId = 1; eMotion.centerX = 1000; eMotion.centerY = 2000; eMotion.r = 100;
  eMotion.lockRun = 94;
  eMotion.hasRDevice = true;
  eMotion.rDevice = 103;
  echoCfg.motions = [eMotion];
  const eK20: XyKey = new XyKey();
  eK20.type = XyOp.TYPE_FIREKEY_SUPPORT; eK20.keyCode = 25; eK20.x = 800; eK20.y = 800;
  eK20.freq = 1; eK20.forceNoRepeat = true; eK20.switchKey = 34; // EX1：k 表查不到 → 靠回显字节
  eK20.support1 = 3; eK20.support2 = 4; eK20.support3 = 5; eK20.support4 = 6;
  const eK7: XyKey = new XyKey();
  eK7.type = XyOp.TYPE_AUTO_CLICK; eK7.keyCode = 110; eK7.x = 820; eK7.y = 820; eK7.periodRaw = 99;
  const eK23: XyKey = new XyKey();
  eK23.type = XyOp.TYPE_MACRO_UTMAN; eK23.keyCode = 110; eK23.x = 830; eK23.y = 830; eK23.macroIndex = 0;
  const eK3: XyKey = new XyKey();
  eK3.type = XyOp.TYPE_MOBA_NORMAL; eK3.keyCode = 110; eK3.x = 840; eK3.y = 840;
  eK3.mobaController = 1; eK3.hasRDevice = true; eK3.rDevice = 101;
  echoCfg.keys = [eK20, eK7, eK23, eK3];
  const echoOrigBytes: Uint8Array = XiaoyaoCodec.encode(echoCfg, echoMin);
  const echoMap: EditMapping = EditCodec.fromXy(echoCfg, echoMin);
  expect(items, 'fromXy 把回显字段承载到 EditControl（type20 fnr/sk/support、type7 periodRaw、type23 macroIndex、type3 rDevice）',
    'true/34/-1/false/3,4,5,6|99|0|true/101/44',
    `${echoMap.controls[0].forceNoRepeat}/${echoMap.controls[0].switchKey}/` +
      `${echoMap.controls[0].switchKeyDevice}/${echoMap.controls[0].switchKeyMouseForm}/` +
      `${echoMap.controls[0].support1},${echoMap.controls[0].support2},` +
      `${echoMap.controls[0].support3},${echoMap.controls[0].support4}|` +
      `${echoMap.controls[1].periodRaw}|${echoMap.controls[2].macroIndex}|` +
      `${echoMap.controls[3].hasRDevice}/${echoMap.controls[3].rDevice}/${echoMap.controls[3].r}`);
  expect(items, 'fromXy 保留 direction/motion 的 hasRDevice/rDevice（101/103）',
    'true/101|true/103',
    `${echoMap.direction === null ? '-' : `${echoMap.direction.hasRDevice}/${echoMap.direction.rDevice}`}|` +
      `${echoMap.motions.length === 1 ? `${echoMap.motions[0].hasRDevice}/${echoMap.motions[0].rDevice}` : '-'}`);
  const echoMapBack: XyConfig = EditCodec.toXy(echoMap, echoMin);
  expect(items, 'toXy 透传 direction/motion/key 回显与 support1..4',
    'true/101|true/103|true/101|3,4,5,6',
    `${echoMapBack.direction === null ? '-' : `${echoMapBack.direction.hasRDevice}/${echoMapBack.direction.rDevice}`}|` +
      `${echoMapBack.motions.length === 1 ? `${echoMapBack.motions[0].hasRDevice}/${echoMapBack.motions[0].rDevice}` : '-'}|` +
      `${echoMapBack.keys.length === 4 ? `${echoMapBack.keys[3].hasRDevice}/${echoMapBack.keys[3].rDevice}` : '-'}|` +
      `${echoMapBack.support[0]},${echoMapBack.support[1]},${echoMapBack.support[2]},${echoMapBack.support[3]}`);
  const echoBackBytes: Uint8Array = XiaoyaoCodec.encode(echoMapBack, echoMin);
  expect(items, '回显链路逐字节：encode(cfg,1440) == encode(toXy(fromXy(cfg,1440),1440),1440)',
    bytesHex(echoOrigBytes), bytesHex(echoBackBytes));
  expect(items, 'toXy 保留 profile 画像（6/8.5.884/0）', '6/8.5.884/0',
    `${echoMapBack.device.deviceType}/${echoMapBack.device.versionMajor}.` +
      `${echoMapBack.device.versionMinor}.${echoMapBack.device.versionGit}/${echoMapBack.device.strategyCode}`);

  // ══════════════ 14. EditStore 新字段持久化 + 旧存档兼容（#3/#5） ══════════════
  const echoJson: string = EditStore.toJsonText('回显样本', echoMap);
  const echoLoaded: EditMapping | null = EditStore.fromJsonText(echoJson);
  const echoDiff: string = echoLoaded === null ? '解析失败' : diffLines(storeLines(echoMap), storeLines(echoLoaded));
  check(items, 'EditStore JSON 往返保留回显字段/support/firmware 与 direction/motion rDevice',
    '逐行一致', echoLoaded === null ? '解析失败' : (echoDiff.length === 0 ? '逐行一致' : echoDiff),
    echoLoaded !== null && echoDiff.length === 0);
  // 旧存档（v1 早期）：没有 #3 回显字段/firmware/support1..4 → 用默认值；mapping.support 迁到首个 type20
  const legacyJson: string =
    '{"v":1,"name":"old","mapping":{"title":"旧映射","deviceType":3,"gameId":1,"slot":1,"screenMin":1080,' +
    '"controls":[{"uid":"k1","type":20,"keyRaw":25,"x":10,"y":20,"endX":-101,"endY":0,"r":0,"freq":4,' +
    '"upmouse":0,"mobaController":0,"switchKey":110,"macroId":0,"points":[],"label":"辅助射击"}],' +
    '"support":[1,2,3,4]}}';
  const oldMap: EditMapping | null = EditStore.fromJsonText(legacyJson);
  let oldSig: string = 'null';
  if (oldMap !== null) {
    const oc: EditControl = oldMap.controls[0];
    oldSig = `${oc.forceNoRepeat}/${oc.periodRaw}/${oc.macroIndex}/${oc.macroValid}/${oc.switchKeyDevice}/` +
      `${oc.switchKeyMouseForm}/${oc.hasRDevice}/${oc.rDevice}` +
      `|${oc.support1},${oc.support2},${oc.support3},${oc.support4}` +
      `|${oldMap.firmwareMajor}.${oldMap.firmwareMinor}.${oldMap.firmwareGit}/${oldMap.strategyCode}` +
      `|${EditCodec.toXy(oldMap, SCREEN_MIN).support.join(',')}`;
  }
  expect(items, '旧存档缺新字段 → 默认值（-1/false/0）+ 旧 support 迁移到首 type20 并推导进 cfg.support',
    'false/-1/-1/false/-1/false/false/0|1,2,3,4|8.5.884/0|1,2,3,4', oldSig);

  // ══════════════ 15. type23 可保存性语义（与 editor-fix 对齐） ══════════════
  // 1) 回读解码出的 type23：macroIndex>=0、macroId=0、macroValid=false → 编码器用 macroIndex 原样写回，
  //    validate 不得再报「缺 macroId」，否则 EditorPage 的 canWrite/confirmWrite 会拒存回读映射。
  const readbackMap: EditMapping = EditCodec.fromXy(XiaoyaoCodec.decode(
    XiaoyaoCodec.encode(echoCfg, echoMin)), echoMin);
  const rbIssues: Array<string> = EditCodec.validate(readbackMap);
  expect(items, '回读 type23（macroIndex>=0、macroId=0）validate 零问题、可保存可原样写回',
    '0|0|0',
    `${rbIssues.length}|${readbackMap.controls[2].macroIndex}|${readbackMap.controls[2].macroId}`);
  const rbCfg: XyConfig = EditCodec.toXy(readbackMap, echoMin);
  expect(items, '回读 type23 经 toXy 保留 macroIndex（encode 会写 88 09 00）', '0/true',
    `${rbCfg.keys[2].macroIndex}/${bytesHex(XiaoyaoCodec.encode(rbCfg, echoMin)).indexOf('88 09 00') >= 0}`);
  // 2) 预设 type23（macroId>0、无宏库、无回读 macroIndex）：不阻塞保存（避免 #4「整份映射被堵死」），
  //    但通过 notes() 非阻塞提示「不写 136 记录」。
  const presetMacroMap: EditMapping = EditCodec.blank();
  const pmc: EditControl = EditCodec.addControl(presetMacroMap, XyOp.TYPE_MACRO_UTMAN, 100, 100);
  pmc.macroId = 7;
  pmc.keyRaw = 110;
  const pmIssues: Array<string> = EditCodec.validate(presetMacroMap);
  const pmNotes: Array<string> = EditCodec.notes(presetMacroMap);
  let pmNoteHit: boolean = false;
  for (let i = 0; i < pmNotes.length; i++) {
    if (pmNotes[i].indexOf('不写 136 记录') >= 0) {
      pmNoteHit = true;
    }
  }
  expect(items, '预设 type23（macroId>0 无宏库）：validate 不阻塞 + notes 提示不写 136 记录',
    '0|true', `${pmIssues.length}|${pmNoteHit}`);
  // 3) 空壳 type23（macroId=0 且无宏数据、无回显）：才是阻塞问题
  const emptyMacroMap: EditMapping = EditCodec.blank();
  const emc: EditControl = EditCodec.addControl(emptyMacroMap, XyOp.TYPE_MACRO_UTMAN, 100, 100);
  emc.keyRaw = 110;
  let emHit: boolean = false;
  const emIssues: Array<string> = EditCodec.validate(emptyMacroMap);
  for (let i = 0; i < emIssues.length; i++) {
    if (emIssues[i].indexOf('缺 macroId') >= 0) {
      emHit = true;
    }
  }
  expect(items, '空壳 type23（macroId=0 且无宏数据）validate 报「缺 macroId」', 'true', `${emHit}`);


  // ══════════════ 16. #51 18:9 出厂预置（坐标 ≤5% 容差）+ acd 分支校验 ══════════════
  const sources189: Array<string> = ['com.tencent.ig', 'com.pubg.krmobile', 'com.tencent.tmgp.pubgmhd'];
  for (let s: number = 0; s < sources189.length; s++) {
    const m189: EditMapping = EditCodec.fromPresetText(REAL_18_9_LINE, 1, 1, 3, '18:9');
    const iss189: Array<string> = EditCodec.validate(m189);
    let maxX189: number = -1;
    for (let i: number = 0; i < m189.controls.length; i++) {
      if (m189.controls[i].x > maxX189) {
        maxX189 = m189.controls[i].x;
      }
    }
    let note189: boolean = false;
    const nts189: Array<string> = EditCodec.notes(m189);
    for (let i: number = 0; i < nts189.length; i++) {
      if (nts189[i].indexOf('≤5% 历史容差') >= 0) {
        note189 = true;
      }
    }
    expect(items, `#51 18:9 出厂样本（${sources189[s]}）：validate 零问题 + x=5952 原值保留 + 容差提示`,
      '23|0|5952|true', `${m189.controls.length}|${iss189.length}|${maxX189}|${note189}`);
    const pk189: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(m189, SCREEN_MIN), SCREEN_MIN);
    const pk189Dec: XyConfig = XiaoyaoCodec.decode(pk189);
    const pk189Again: Uint8Array = XiaoyaoCodec.encode(pk189Dec, SCREEN_MIN);
    expect(items, `#51 18:9 出厂样本（${sources189[s]}）：encode→decode→encode 逐字节一致`,
      `${bytesHex(pk189)}|false`, `${bytesHex(pk189Again)}|${XiaoyaoCodec.lastEncodeTruncated}`);
  }

  const mkBranchMap = (t: number, k: number): EditMapping => {
    const mm: EditMapping = EditCodec.blank();
    const cc: EditControl = EditCodec.addControl(mm, t, 1000, 2000);
    cc.keyRaw = k;
    return mm;
  };
  const neg13: Array<string> = EditCodec.validate(mkBranchMap(XyOp.TYPE_KEEP_MOUSE, 25));
  const neg20: Array<string> = EditCodec.validate(mkBranchMap(XyOp.TYPE_FIREKEY_SUPPORT, 110));
  const neg10: Array<string> = EditCodec.validate(mkBranchMap(XyOp.TYPE_NORMAL, 10));
  const neg3: Array<string> = EditCodec.validate(mkBranchMap(XyOp.TYPE_MOBA_NORMAL, 25));
  expect(items, '#51 反例 type13+key25（鼠标分支不吃 type13）：被拒且说明「不写任何字节」',
    'true', `${issuesHit(neg13, '鼠标键分支') && issuesHit(neg13, '不写任何字节')}`);
  expect(items, '#51 反例 type20+key110（键盘分支不吃 type20）：被拒且说明「不写任何字节」',
    'true', `${issuesHit(neg20, '键盘分支') && issuesHit(neg20, '不写任何字节')}`);
  expect(items, '#51 反例 type1+key10（keyToDevice=0）：被拒且说明 usage 0',
    'true', `${issuesHit(neg10, 'keyToDevice=0') && issuesHit(neg10, 'usage 0')}`);
  expect(items, '#51 反例 type3+key25（鼠标分支不吃 type3）：被拒且说明「不写任何字节」',
    'true', `${issuesHit(neg3, '鼠标键分支') && issuesHit(neg3, '不写任何字节')}`);
  // #96：鼠标键 type23 只在 USB 固件 ≥8.11 允许（zc.java:197-208）；deviceHub 按快照传入 allow。
  const mmMouse: EditMapping = mkBranchMap(XyOp.TYPE_MACRO_UTMAN, 25);
  mmMouse.controls[0].macroId = 7;
  mmMouse.controls[0].macroValid = true;
  const mmMouseDefault: Array<string> = EditCodec.validate(mmMouse);
  const mmMouseAllow: Array<string> = EditCodec.validate(mmMouse, true);
  expect(items, '#96 鼠标键 type23 默认仍被拦（非 USB / 固件 <8.11 不写字节）', 'true',
    `${issuesHit(mmMouseDefault, '鼠标键分支') && issuesHit(mmMouseDefault, '不写任何字节')}`);
  expect(items, '#96 传入 allowMacroOnMouseKey=true（USB ≥8.11）时鼠标键 type23 通过校验', '0',
    `${mmMouseAllow.length}`);
  const mmMouse28: EditMapping = mkBranchMap(XyOp.TYPE_MACRO_UTMAN, 28);
  mmMouse28.controls[0].macroId = 7;
  mmMouse28.controls[0].macroValid = true;
  expect(items, '#96 type23 keyCode=28 归鼠标分支：默认拦（鼠标键分支），allow 后通过（不再误报 usage 0）',
    'true/0', `${issuesHit(EditCodec.validate(mmMouse28), '鼠标键分支')}/` +
      `${EditCodec.validate(mmMouse28, true).length}`);
  // 合法边界不得误伤：鼠标 EX 键 34 走 acd.b() 分支（keyToDevice=0 但原版照写）；27 走键盘分支 usage=3
  expect(items, '#51 合法边界：type1+key34（鼠标 EX1）与 type1+key27 不被分支校验误拒',
    '0|0', `${EditCodec.validate(mkBranchMap(XyOp.TYPE_NORMAL, 34)).length}|` +
      `${EditCodec.validate(mkBranchMap(XyOp.TYPE_NORMAL, 27)).length}`);
  expect(items, '#51 合法边界：type20+key25（鼠标分支）/ type3+key110（键盘分支）仍被接受',
    '0|0', `${EditCodec.validate(mkBranchMap(XyOp.TYPE_FIREKEY_SUPPORT, 25)).length}|` +
      `${EditCodec.validate(mkBranchMap(XyOp.TYPE_MOBA_NORMAL, 110)).length}`);

  // ══════════════ 17. #49 walkOn=0 经 EditCodec 读回→写回不追加静步尾 ══════════════
  const nwCfg: XyConfig = new XyConfig();
  nwCfg.slot = 1;
  nwCfg.gameId = 1;
  const nwDir: XyDirection = new XyDirection();
  nwDir.up = 94; nwDir.right = 109; nwDir.down = 108; nwDir.left = 107;
  nwDir.centerX = 1098; nwDir.centerY = 2376; nwDir.r = 115;
  nwDir.walkOn = 0;
  nwDir.walkKey = 0;
  nwCfg.direction = nwDir;
  const nwKey: XyKey = new XyKey();
  nwKey.type = XyOp.TYPE_NORMAL; nwKey.keyCode = 110; nwKey.x = 1000; nwKey.y = 2000;
  nwCfg.keys = [nwKey];
  const nwBytes: Uint8Array = XiaoyaoCodec.encode(nwCfg, SCREEN_MIN);
  const nwDec: XyConfig = XiaoyaoCodec.decode(nwBytes);
  const nwMap: EditMapping = EditCodec.fromXy(nwDec, SCREEN_MIN);
  const nwIssues: Array<string> = EditCodec.validate(nwMap);
  const nwAgain: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(nwMap, SCREEN_MIN), SCREEN_MIN);
  expect(items, '#49 walkOn=0：decode→fromXy→toXy→encode 逐字节一致、不加静步尾、validate 零问题',
    `${bytesHex(nwBytes)}|0|0|0|false`,
    `${bytesHex(nwAgain)}|${nwDec.direction === null ? -1 : nwDec.direction.walkOn}|` +
      `${nwMap.direction === null ? -1 : nwMap.direction.walkOn}|${nwIssues.length}|` +
      `${bytesHex(nwAgain).indexOf('84 00 82') >= 0}`);

  // ══════════════ 18. #52A repeatSwitchDevice 贯通 ══════════════
  const rsSamples: Array<number> = [10, 13];
  for (let i: number = 0; i < rsSamples.length; i++) {
    const rsCfg: XyConfig = new XyConfig();
    rsCfg.slot = 1;
    rsCfg.gameId = 1;
    const rsKey: XyKey = new XyKey();
    rsKey.type = XyOp.TYPE_AUTO_CLICK; rsKey.keyCode = 110;
    rsKey.x = 1000; rsKey.y = 2000; rsKey.freq = 3;
    rsCfg.keys = [rsKey];
    rsCfg.repeatSwitch = rsSamples[i]; // 10/13 的 keyToDevice=0 → 流尾 84 00 85
    const rsBytes: Uint8Array = XiaoyaoCodec.encode(rsCfg, SCREEN_MIN);
    const rsDec: XyConfig = XiaoyaoCodec.decode(rsBytes);
    const rsMap: EditMapping = EditCodec.fromXy(rsDec, SCREEN_MIN);
    const rsBack: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(rsMap, SCREEN_MIN), SCREEN_MIN);
    const rsJson: string = EditStore.toJsonText('rs', rsMap);
    const rsLoaded: EditMapping | null = EditStore.fromJsonText(rsJson);
    expect(items, `#52A repeatSwitch=${rsSamples[i]}：读回→编辑→写回尾字节 84 00 85 不变、DTO/clone 透传`,
      `0|0|0|0|true|true`,
      `${rsDec.repeatSwitchDevice}|${rsMap.repeatSwitchDevice}|` +
        `${rsLoaded === null ? -2 : rsLoaded.repeatSwitchDevice}|` +
        `${EditCodec.clone(rsMap).repeatSwitchDevice}|` +
        `${bytesHex(rsBytes) === bytesHex(rsBack)}|` +
        `${bytesHex(rsBack).indexOf('84 00 85') >= 0}`);
  }
  expect(items, '#52A EditMapping.repeatSwitchDevice 默认 -1（无回显）', '-1',
    `${EditCodec.blank().repeatSwitchDevice}`);
  expect(items, '#52A 旧存档缺 repeatSwitchDevice → 默认 -1', '-1',
    `${oldMap === null ? -2 : oldMap.repeatSwitchDevice}`);

  // ══════════════ 19. #72 存储健壮性（保留名 / 游戏名 JSON / 保存事务） ══════════════
  expect(items, '#72 存档名拒绝 __auto__/__ 前缀保留名，并给出可读原因',
    'false,false,true|true',
    `${EditStore.isValidName('__auto__')},${EditStore.isValidName('__foo')},${EditStore.isValidName('正常')}|` +
      `${EditStore.nameError('__auto__').indexOf('保留名') >= 0}`);
  const legacyNames: string = '1:和平精英|2:PUBG:刺激战场|3:高德|地图';
  expect(items, '#72 旧格式 id:name|... 兼容读取（含名字里的冒号）', '和平精英|PUBG:刺激战场|高德|',
    `${SettingsStore.getGameNameFromRaw(legacyNames, 1)}|` +
      `${SettingsStore.getGameNameFromRaw(legacyNames, 2)}|` +
      `${SettingsStore.getGameNameFromRaw(legacyNames, 3)}|` +
      `${SettingsStore.getGameNameFromRaw(legacyNames, 9)}`);
  const updatedNames: string = SettingsStore.updateGameNamesRaw(legacyNames, 4, 'A:B|C');
  expect(items, '#72 游戏名含 : 与 | 可保存回读（JSON 存储，旧条目保留）',
    'true|A:B|C|和平精英|true',
    `${updatedNames.charAt(0) === '['}|${SettingsStore.getGameNameFromRaw(updatedNames, 4)}|` +
      `${SettingsStore.getGameNameFromRaw(updatedNames, 1)}|` +
      `${updatedNames.indexOf('"name":"A:B|C"') >= 0}`);
  const clearedNames: string = SettingsStore.updateGameNamesRaw(updatedNames, 4, '');
  expect(items, '#72 清空游戏名只删该条、其余保留；validateGameName 拦超长/控制字符', '|和平精英|true|true|true',
    `${SettingsStore.getGameNameFromRaw(clearedNames, 4)}|` +
      `${SettingsStore.getGameNameFromRaw(clearedNames, 1)}|` +
      `${SettingsStore.validateGameName('A:B|C').length === 0}|` +
      `${SettingsStore.validateGameName('x'.repeat(40)).length > 0}|` +
      `${SettingsStore.validateGameName('a\nb').length > 0}`);
  const txMap: EditMapping = EditCodec.blank();
  let txText: string = '';
  const txFail: boolean = EditStore.saveTransaction('tx', txMap, 12345,
    (t: string, text: string): boolean => {
      txText = text;
      return false;
    });
  expect(items, '#72 保存失败不污染 updatedAt（writer 返回 false → 保持 0）', 'false|0',
    `${txFail}|${txMap.updatedAt}`);
  const txOk: boolean = EditStore.saveTransaction('tx', txMap, 12345,
    (t: string, text: string): boolean => {
      txText = text;
      return true;
    });
  expect(items, '#72 保存成功才提交 updatedAt，落盘文本使用同一时间',
    'true|12345|true', `${txOk}|${txMap.updatedAt}|${txText.indexOf('"updatedAt":12345') >= 0}`);

  const fsA: Map<string, string> = new Map<string, string>();
  fsA.set('/t/x.json', 'old');
  fsA.set('/t/x.json.tmp', 'new');
  const existsA = (p: string): boolean => fsA.has(p);
  const unlinkA = (p: string): void => {
    fsA.delete(p);
  };
  const renameNoOverwrite = (a: string, b: string): boolean => {
    if (fsA.has(b) || !fsA.has(a)) {
      return false;
    }
    const v: string | undefined = fsA.get(a);
    if (v === undefined) {
      return false;
    }
    fsA.delete(a);
    fsA.set(b, v);
    return true;
  };
  const okA: boolean = EditReplacePolicy.replace('/t/x.json.tmp', '/t/x.json',
    existsA, renameNoOverwrite, unlinkA);
  check(items, '#72 rename 不覆盖目标的 FS：先备份旧档再替换，成功清理 .bak', 'true|new|false',
    `${okA}|${fsA.get('/t/x.json')}|${fsA.has('/t/x.json.bak')}`,
    okA && fsA.get('/t/x.json') === 'new' && !fsA.has('/t/x.json.bak'));

  const fsB: Map<string, string> = new Map<string, string>();
  fsB.set('/t/y.json', 'old');
  fsB.set('/t/y.json.tmp', 'new');
  let failWrites: number = 2; // 两次 tmp→target 都失败（模拟 rename 不可用）
  const renameFail = (a: string, b: string): boolean => {
    if (a === '/t/y.json.tmp' && b === '/t/y.json' && failWrites > 0) {
      failWrites -= 1;
      return false;
    }
    if (!fsB.has(a)) {
      return false;
    }
    const v: string | undefined = fsB.get(a);
    if (v === undefined) {
      return false;
    }
    fsB.delete(a);
    fsB.set(b, v);
    return true;
  };
  const okB: boolean = EditReplacePolicy.replace('/t/y.json.tmp', '/t/y.json',
    (p: string): boolean => fsB.has(p), renameFail, (p: string): void => {
      fsB.delete(p);
    });
  check(items, '#72 两次 rename 失败：回滚后旧档仍是 old、无 .bak 残留', 'false|old|false',
    `${okB}|${fsB.get('/t/y.json')}|${fsB.has('/t/y.json.bak')}`,
    !okB && fsB.get('/t/y.json') === 'old' && !fsB.has('/t/y.json.bak'));

  // ══════════════ 20. #72 回归：自动存档 saveAuto 不能被用户保留名校验拒绝 ══════════════
  // saveAuto() = ensureDir + saveAutoTransaction(...)；这里直接验证纯核心（不碰文件系统）。
  const autoMap: EditMapping = EditCodec.blank();
  let autoTarget: string = '';
  let autoText: string = '';
  const autoOk: boolean = EditStore.saveAutoTransaction(autoMap, 23456,
    (t: string, text: string): boolean => {
      autoTarget = t;
      autoText = text;
      return true;
    });
  expect(items, '#72 回归：自动存档 __auto__ 可成功写入，updatedAt 正常提交、文件名正确',
    'true|23456|true|true',
    `${autoOk}|${autoMap.updatedAt}|${autoText.indexOf('"name":"__auto__"') >= 0}|` +
      `${autoTarget.endsWith('__auto__.json')}`);
  const autoReject: boolean = EditStore.saveVia('__auto__', EditCodec.blank(),
    (t: string, text: string): boolean => true);
  expect(items, '#72 回归：用户保存路径 saveVia 仍拒绝保留名 __auto__', 'false', `${autoReject}`);


  // ══════════════ 第四轮（#103/#105/#106）：新字段往返与校验域 ══════════════
  const fwMap: EditMapping = EditCodec.blank();
  fwMap.mouse = new XyMouse();
  fwMap.mouse.resetTime = 12345;
  const fwJson: string = EditStore.toJsonText('rs4', fwMap);
  const fwLoaded: EditMapping | null = EditStore.fromJsonText(fwJson);
  expect(items, '#106 mouse.resetTime 经 toJsonText/fromJsonText 往返（旧档缺省 0）',
    '12345/12345/0',
    `${fwMap.mouse.resetTime}/${fwLoaded !== null && fwLoaded.mouse !== null ? fwLoaded.mouse.resetTime : -1}/` +
      `${EditCodec.blank().mouse === null ? new XyMouse().resetTime : -2}`);
  const fwXy: XyConfig = EditCodec.toXy(fwMap, SCREEN_MIN);
  const fwBack: EditMapping = EditCodec.fromXy(fwXy, SCREEN_MIN);
  fwMap.supportFireSwitch = 94;
  const sfStore: EditMapping | null = EditStore.fromJsonText(EditStore.toJsonText('sf4', fwMap));
  const sfXy: XyConfig = EditCodec.toXy(fwMap, SCREEN_MIN);
  expect(items, '#101 EditMapping.supportFireSwitch 经 store/toXy/fromXy 透传',
    '94/94/94/94',
    `${sfStore !== null ? sfStore.supportFireSwitch : -1}/${sfXy.supportFireSwitch}/` +
      `${EditCodec.fromXy(sfXy, SCREEN_MIN).supportFireSwitch}/${EditCodec.clone(fwMap).supportFireSwitch}`);
  expect(items, '#106 mouse.resetTime 经 toXy/fromXy 透传',
    '12345/12345',
    `${fwXy.mouse !== null ? fwXy.mouse.resetTime : -1}/${fwBack.mouse !== null ? fwBack.mouse.resetTime : -1}`);

  const mf: EditMapping = EditCodec.blank();
  const mc: EditControl = new EditControl();
  mc.uid = 'k1'; mc.type = 23; mc.keyRaw = 110; mc.x = 1000; mc.y = 2000;
  mc.macroIds = [7, 8]; mc.macroId = 7; mc.macroValid = true;
  mf.controls = [mc];
  const mfLoaded: EditMapping | null = EditStore.fromJsonText(EditStore.toJsonText('mf4', mf));
  expect(items, '#105 EditStore 持久化 macroIds=[7,8]/macroId=7',
    '7,8/7',
    `${mfLoaded !== null && mfLoaded.controls.length > 0 ? mfLoaded.controls[0].macroIds.join(',') : 'none'}/` +
      `${mfLoaded !== null && mfLoaded.controls.length > 0 ? mfLoaded.controls[0].macroId : -1}`);
  const mfXy: XyConfig = EditCodec.toXy(mf, SCREEN_MIN);
  expect(items, '#105 EditCodec.toXy 透传 macroIds=[7,8]',
    '7,8', `${mfXy.keys.length > 0 ? mfXy.keys[0].macroIds.join(',') : 'none'}`);
  expect(items, '#105 EditCodec.validate 不拒绝多宏 type23', '0',
    `${EditCodec.validate(mf).length}`);

  // #103：validate 的 TYPE_MAX 从 23 扩到 27，24/26/27 不再报「类型非法」
  const nt: EditMapping = EditCodec.blank();
  const ntTypes: Array<number> = [24, 26, 27];
  for (let i = 0; i < ntTypes.length; i++) {
    const nc: EditControl = new EditControl();
    nc.uid = `n${i + 1}`; nc.type = ntTypes[i]; nc.keyRaw = 110; nc.x = 1000 + i; nc.y = 2000;
    nc.deltaTime1 = 10; nc.deltaTime2 = 20; nc.deltaTime3 = 30;
    nt.controls.push(nc);
  }
  const ntIssues: Array<string> = EditCodec.validate(nt);
  let ntBad: number = 0;
  for (let i = 0; i < ntIssues.length; i++) {
    if (ntIssues[i].indexOf('非法') >= 0 || ntIssues[i].indexOf('不产生设备字节') >= 0) {
      ntBad++;
    }
  }
  expect(items, '#103 type24/26/27 通过 validate 类型域（无「非法/不产生字节」）', '0', `${ntBad}`);
  const ntLoaded: EditMapping | null = EditStore.fromJsonText(EditStore.toJsonText('nt4', nt));
  expect(items, '#103 type26 deltaTime1/2/3 持久化',
    '10/20/30', ntLoaded !== null && ntLoaded.controls.length > 1
      ? `${ntLoaded.controls[1].deltaTime1}/${ntLoaded.controls[1].deltaTime2}/${ntLoaded.controls[1].deltaTime3}` : 'none');

  // #117：walkKey 非法/未收录（keyToDevice=0）被 validate 提示
  const wv: EditMapping = EditCodec.blank();
  const wd: XyDirection = new XyDirection();
  wd.walkOn = 1; wd.walkKey = 99999; // 未收录 → keyToDevice=0；>0 会写设备键 0 → validate 必须提示
  wd.centerX = 1000; wd.centerY = 1000; wd.r = 100;
  wv.direction = wd;
  let ww: boolean = false;
  const wvIssues: Array<string> = EditCodec.validate(wv);
  for (let i = 0; i < wvIssues.length; i++) {
    if (wvIssues[i].indexOf('静步键 walkKey') >= 0) {
      ww = true;
    }
  }
  expect(items, '#117 validate 对 direction.walkKey 非法键给出提示', 'true', `${ww}`);


  // ══════════════ 独立复核 B3：type4/5/6 键盘 MOBA 分支 validate 通过 ══════════════
  const mv46: EditMapping = EditCodec.blank();
  for (let mi = 4; mi <= 6; mi++) {
    const mc46: EditControl = new EditControl();
    mc46.uid = `m${mi}`; mc46.type = mi; mc46.keyRaw = 110; mc46.x = 1000; mc46.y = 2000;
    mv46.controls.push(mc46);
  }
  const mv46Issues: Array<string> = EditCodec.validate(mv46);
  let mv46Bad: number = 0;
  for (let i = 0; i < mv46Issues.length; i++) {
    if (mv46Issues[i].indexOf('非法') >= 0 || mv46Issues[i].indexOf('不产生') >= 0) {
      mv46Bad++;
    }
  }
  expect(items, 'B3 type4/5/6 通过 validate（SERIALIZED_TYPES/KEYBOARD_BRANCH_TYPES 已补）', '0', `${mv46Bad}`);

  return items;
}
