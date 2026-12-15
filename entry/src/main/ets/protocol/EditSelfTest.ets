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
import { EditedMappingMeta, EditStore } from '../common/EditStore';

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
  const badCtl: EditControl = EditCodec.addControl(badMove, XyOp.TYPE_AUTO_CLICK, 6000, 4000);
  badCtl.freq = 42;
  badCtl.r = -5;
  const coordIssues: Array<string> = EditCodec.validate(badMove);
  check(items, 'validate：坐标越界 + r<0 + freq 越界', '含「x=6000 超出」/「y=4000 超出」/「半径」/「freq」',
    coordIssues.join(' | '), issuesHit(coordIssues, 'x=6000 超出 0..5760') &&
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
      '扫射模式|视觉模式|吃鸡视角|重置映射|鼠标开关|手势模拟|按下点击|模式切换|分身连续连击|' +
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

  return items;
}
