/**
 * `XyPresetBridge` 自检：用 5 份真实出厂样本（`re/android/apk/assets/touchdata/*\/default.d` **首行**，逐字内嵌）
 * + 合成样本验证「原版预设 → XyConfig → 设备包」的字段映射与容错。
 *
 * 断言值来源（不是"跑一遍看输出"）：
 * - 5 份样本的 keys 数、抽样键的 x/y/endX/endY/keyCode/type、direction/mouse 各字段：直接读源 JSON 抄过来；
 * - 包长/记录数：按 `docs/11-xiaoyao-protocol.md` §3-§5 的字节表手算（41 固定头 + 鼠标段 + 方向盘段 + 各键），
 *   与 `XiaoyaoCodec` 的输出交叉验证；
 * - 字段映射依据见 `XyPresetBridge.ets` 文件头的映射总表（实体类 + `z1/acd|aca|ace|acf|abw` 行号）。
 *
 * 覆盖：5 样本解析、抽样键、direction/mouse/motions、9 种 KeyBean.type（1/3/7/8/10/13/17/20/23）、
 *       support 4 字节、repeatClickSwitch、缺字段容错、非法比例/型号、空 JSON、纯 `.d` 前缀（JSON 内带 `/`）、
 *       多行 `.d`、紧凑写法、入参 gameId/slot、默认设备画像、编码后包长/记录数上限 291。
 *
 * 本轮新增（#8/#9/#3）：
 * - 缺 type/x/y 与 PresetCodec 一致拒收（缺 endX/endY 按 Gson 默认 0）；
 * - 多行 `.d` 按 `aky.java:106-153` 选行：`fromDotTextAt` + `ratioOfScreen`（比例过滤/回退、device 选行、
 *   custom.d 三段行优先、无匹配 device 降级首行）；3 段与 4 段自动判别；
 * - `bridge → encode → decode → encode` 逐字节相等（不再只验键数守恒）；
 * - type23 macroValid=false（无宏库不写 136 记录）、support1..4 填到键上。
 */
import { XyConfig, XyDeviceProfile, XyDirection, XyKey, XyPoint } from './XiaoyaoModel';
import { XiaoyaoCodec } from './XiaoyaoCodec';
import { XyBridgeResult, XyPresetBridge } from './XyPresetBridge';

/** 单条自检结果（契约类型） */
export class XyBridgeTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 屏幕短边：测试固定 1080（1920×1080，与 `XiaoyaoSelfTest` 一致） */
const SCREEN_MIN: number = 1080;

/** 传输层单包上限（`adl.java:171-174`：长度 > 291 返回 -3） */
const PACKET_LIMIT: number = 291;

/** 5 份真实样本的首行前缀都是 `3/16:9/官方预设/`（device=3，ratio=16:9） */
const PREFIX_3_16_9: string = '3/16:9/官方预设/';

// ═══════════════════════════════════════════════════════════════ 夹具
class XyBridgeFixture {
  // ── 真实出厂样本首行 JSON（逐字内嵌，去掉 `型号/比例/标题/` 前缀）────────────────────────────
  // 只改换行：每份 JSON 按 1000 字符切成多行字符串字面量用 `+` 连接，内容一个字节都没动
  // （生成后已用脚本逐字节比对源文件，3077/3597/1721/3939/3767 字节全部一致）。
  // ── FIXTURES-BEGIN ──
  /** `com.tencent.tmgp.cf/default.d` 第 1 行 `3/16:9/官方预设/` 之后的 JSON（逐字，3077 字节） */
  static readonly CF_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":1242,"centerY":2394,"maxSpeed":0,"radius":100,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":0},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5004,"y":189},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4977,"y":2493},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":297,"y":1854},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":216,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":711,"y":3015},"onUp":{"end' +
    'X":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2880,"y":2385},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4536,"y":288},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":1665},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4995,"y":441},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5616,"y":135},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":5,"type":1,"x":2871,"' +
    'y":108},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4491,"y":3087},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":432},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5553,"y":1233},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3852,"y":3069},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":2880,"endY":1188,"type":10,"x":882,"y":72},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78}],"mouse":{"attribute":{"centerX":4257,"center' +
    'Y":1881,"radius":-1,"speed":0,"type":1},"devType":0,"entity":"mouse","id":0}}';

  /** `com.netease.hyxd/default.d` 第 1 行 `3/16:9/官方预设/` 之后的 JSON（逐字，3597 字节） */
  static readonly HYXD_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":963,"centerY":2385,"maxSpeed":0,"radius":90,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":153},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2943,"y":2907},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4923,"y":2457},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5544,"y":1809},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5499,"y":2934},"onUp":{"end' +
    'X":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4986,"y":1296},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4365,"y":1062},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4986,"y":2997},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4023,"y":1260},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5553,"y":2412},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":' +
    '2367,"y":2898},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3672,"y":2898},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":243,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5580,"y":1278},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":873,"y":1197},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1800,"y":2979},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":-101,"en' +
    'dY":0,"type":1,"x":1260,"y":1197},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4311,"y":3033},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":4149,"endY":2349,"type":10,"x":4032,"y":927},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3276,"centerY":1737,"radius":-2,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';

  /** `com.netease.lx12/default.d` 第 1 行 `3/16:9/官方预设/` 之后的 JSON（逐字，1721 字节） */
  static readonly LX12_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":1098,"centerY":2376,"maxSpeed":0,"radius":115,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4266,"y":2817},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4878,"y":1863},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5004,"y":2835},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5400,"y":2268},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4509,"y":2295},"onUp":{' +
    '"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5625,"y":3024},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3888,"y":2304},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3537,"y":2835},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96}],"mouse":{"attribute":{"centerX":3645,"centerY":1449,"radius":-1,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';

  /** `com.tencent.tmgp.pubgm/default.d` 第 1 行 `3/16:9/官方预设/` 之后的 JSON（逐字，3939 字节） */
  static readonly PUBGM_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":918,"centerY":2376,"maxSpeed":0,"radius":100,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":405,"y":1665},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":1728},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":2547},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4230,"y":900},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3960,"y":1647},"onUp":{"' +
    'endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":2241},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1269,"y":3033},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":279,"y":2403},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1611,"y":2385},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4401,"y":3006},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":564' +
    '3,"y":162},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2619,"y":2907},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5355,"y":2961},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4869,"y":3024},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4113,"y":1944},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":123},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":2223,"y":2880},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":-101,"e' +
    'ndY":0,"type":1,"x":3276,"y":2853},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3285,"y":2574},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5607,"y":1251},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1791,"y":3051},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":3613,"endY":2200,"type":10,"x":3978,"y":1188},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3240,"centerY":1341,"radius":-1,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';

  /** `com.netease.zjz/default.d` 第 1 行 `3/16:9/官方预设/` 之后的 JSON（逐字，3767 字节） */
  static readonly ZJZ_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":976,"centerY":2394,"maxSpeed":0,"radius":85,"type":3},"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,"viewKeyCode":10006,"walk_on":1},"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4815,"y":2502},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5220,"y":1692},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4392,"y":1116},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":133},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3897,"y":1548},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":111},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5526,"y":2169},"onUp":{' +
    '"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":134},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1449,"y":3015},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":92},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":963,"y":1440},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":93},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":1404,"y":1458},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":95},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4194,"y":2997},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":96},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":567,"y":531},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4977,' +
    '"y":432},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":79},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4599,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":120},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5544,"y":2565},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":122},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5580,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":123},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":4959,"y":729},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":80},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5607,"y":396},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":81},{"attribute":{"onDown":{"endX":-101,"endY":' +
    '0,"type":1,"x":1998,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":82},{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":3816,"y":3042},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":83},{"attribute":{"onDown":{"endX":4518,"endY":666,"type":10,"x":4536,"y":369},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":124},{"attribute":{"onDown":{"endX":3946,"endY":2254,"type":10,"x":3897,"y":1260},"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":110}],"mouse":{"attribute":{"centerX":3267,"centerY":1278,"radius":-2,"speed":2,"type":1},"devType":0,"entity":"mouse","id":0}}';
  // ── FIXTURES-END ──

  /** 9 种会被 `acd` 序列化的 `KeyBean.type` 各一个（合成样本，字段取值只为可区分） */
  static readonly ALL_TYPES_JSON: string =
    '{"keys":[' +
      '{"keyCode":110,"attribute":{"onDown":{"type":1,"x":1000,"y":2000,"endX":-101,"endY":0},"upmouse":1}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":3,"x":1100,"y":2100},"mobaController":1,"r":100}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":7,"x":1200,"y":2200},"freq":5}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":8,"x":1300,"y":2300},' +
        '"points":[{"x":300,"y":400},{"x":500,"y":600}]}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":10,"x":1400,"y":2400,"endX":1500,"endY":2500}}},' +
      '{"keyCode":133,"attribute":{"onDown":{"type":13,"x":1500,"y":2500}}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":17,"x":1600,"y":2600},"upmouse":1}},' +
      '{"keyCode":25,"attribute":{"onDown":{"type":20,"x":1700,"y":2700},"freq":4,' +
        '"support":{"support1":1,"support2":2,"support3":3,"support4":4,"switchKey":110}}},' +
      '{"keyCode":110,"attribute":{"onDown":{"type":23,"x":1800,"y":2800},' +
        '"macroAttribute":{"runMode":2,"macroId":7}}}' +
      '],"globalConfigBean":{"repeatClickSwitch":25}}';

  /** 缺字段：`onDown` 只给 type，没有 x/y，键对象没有 keyCode */
  static readonly MISSING_FIELDS_JSON: string =
    '{"keys":[{"attribute":{"onDown":{"type":1}}}]}';

  /** 空对象：一个可写控件都没有 */
  static readonly EMPTY_OBJECT_JSON: string = '{}';

  /** JSON 段内含 `/`（macroFile 路径）：验证 `split('/', 4)` 不截断 JSON */
  static readonly SLASH_IN_JSON: string =
    '{"keys":[{"keyCode":25,"attribute":{"onDown":{"type":1,"x":10,"y":20},' +
      '"macroFile":"macro/1/macro_touch.d"}}]}';

  /** 紧凑写法（内置 `resources/rawfile/presets/*.json` 形态） */
  static readonly COMPACT_JSON: string =
    '{"keys":[{"id":1,"keyCode":134,"type":1,"x":4266,"y":2817,"endX":-101,"endY":0}]}';

  /** 多行 default.d 合成样本：每行用不同的 x 区分选中行（3/16:9→1，6/16:9→3，3/18:9→5，6/18:9→7） */
  static readonly MULTI_DOT: string =
    '3/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}]}' + '\r\n' +
    '6/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":3,"y":4}]}' + '\r\n' +
    '3/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":5,"y":6}]}' + '\r\n' +
    '6/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":7,"y":8}]}' + '\r\n';

  /** custom.d 三段行（device/title/{json}，无比例段） */
  static readonly CUSTOM_3SEG_LINE: string =
    '6/我的预设/{"keys":[{"keyCode":25,"type":1,"x":10,"y":20}]}';

  /** custom 行 + default 行混合（custom 优先；custom 只有 device=6） */
  static readonly MULTI_DOT_WITH_CUSTOM: string =
    '6/我的预设/{"keys":[{"keyCode":25,"type":1,"x":9,"y":9}]}' + '\r\n' +
    '3/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}]}' + '\r\n' +
    '6/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":3,"y":4}]}' + '\r\n' +
    '3/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":5,"y":6}]}' + '\r\n' +
    '6/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":7,"y":8}]}' + '\r\n';
}

// ═══════════════════════════════════════════════════════════════ 断言原语
function equal(items: Array<XyBridgeTestItem>, name: string, expected: string, actual: string): void {
  equalCheck(items, name, expected, actual, expected === actual);
}

function equalCheck(items: Array<XyBridgeTestItem>, name: string, expected: string, actual: string,
  pass: boolean): void {
  const item: XyBridgeTestItem = new XyBridgeTestItem();
  item.name = name;
  item.expected = expected;
  item.actual = actual;
  item.pass = pass;
  items.push(item);
}

/** 断言 ok=false 且错误信息含指定子串 */
function errorCheck(items: Array<XyBridgeTestItem>, name: string, needle: string,
  res: XyBridgeResult): void {
  const item: XyBridgeTestItem = new XyBridgeTestItem();
  item.name = name;
  item.expected = `ok=false，错误含「${needle}」`;
  item.actual = `ok=${res.ok}，错误=「${res.error}」`;
  item.pass = !res.ok && res.error.indexOf(needle) >= 0;
  items.push(item);
}

/** 单键签名：x/y/endX/endY/keyCode/type */
function keySig(k: XyKey): string {
  return `${k.x}/${k.y}/${k.endX}/${k.endY}/${k.keyCode}/${k.type}`;
}

/** 单键位置签名：x/y/keyCode/type */
function keyPosSig(k: XyKey): string {
  return `${k.x}/${k.y}/${k.keyCode}/${k.type}`;
}

/** 方向盘签名：r/centerX/centerY/up/right/down/left/walkOn/walkKey */
function dirSig(cfg: XyConfig): string {
  if (cfg.direction === null) {
    return 'null';
  }
  const d: XyDirection = cfg.direction;
  return `${d.r}/${d.centerX}/${d.centerY}/${d.up}/${d.right}/${d.down}/${d.left}/${d.walkOn}/${d.walkKey}`;
}

/** 鼠标签名：centerX/centerY/moveSpeed */
function mouseSig(cfg: XyConfig): string {
  if (cfg.mouse === null) {
    return 'null';
  }
  return `${cfg.mouse.centerX}/${cfg.mouse.centerY}/${cfg.mouse.moveSpeed}`;
}

/** 文本替换（不用 String.replaceAll，兼容性更稳） */
function replaceAll(text: string, from: string, to: string): string {
  return text.split(from).join(to);
}

/** 逐字节比较两个字节数组（长度 + 内容） */
function bytesEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

// ═══════════════════════════════════════════════════════════════ 自检主体
/**
 * 运行自检，返回逐条结果（UI 侧可直接渲染；`pass` 全 true 才算通过）。
 */
export function runXyBridgeTest(): Array<XyBridgeTestItem> {
  const items: Array<XyBridgeTestItem> = [];

  // ── 1. 5 份真实样本：`.d` 首行解析成功 + keys 数量与源文件一致 ──
  const cf: XyBridgeResult = XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.CF_JSON, 1, 1);
  const hyxd: XyBridgeResult = XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.HYXD_JSON, 1, 1);
  const lx12: XyBridgeResult = XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.LX12_JSON, 1, 1);
  const pubgm: XyBridgeResult = XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.PUBGM_JSON, 1, 1);
  const zjz: XyBridgeResult = XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.ZJZ_JSON, 1, 1);
  equalCheck(items, '样本 com.tencent.tmgp.cf：解析 + keys 数', '16',
    `ok=${cf.ok}, keys=${cf.cfg.keys.length}`, cf.ok && cf.cfg.keys.length === 16);
  equalCheck(items, '样本 com.netease.hyxd：解析 + keys 数', '19',
    `ok=${hyxd.ok}, keys=${hyxd.cfg.keys.length}`, hyxd.ok && hyxd.cfg.keys.length === 19);
  equalCheck(items, '样本 com.netease.lx12：解析 + keys 数', '8',
    `ok=${lx12.ok}, keys=${lx12.cfg.keys.length}`, lx12.ok && lx12.cfg.keys.length === 8);
  equalCheck(items, '样本 com.tencent.tmgp.pubgm：解析 + keys 数', '21',
    `ok=${pubgm.ok}, keys=${pubgm.cfg.keys.length}`, pubgm.ok && pubgm.cfg.keys.length === 21);
  equalCheck(items, '样本 com.netease.zjz：解析 + keys 数', '20',
    `ok=${zjz.ok}, keys=${zjz.cfg.keys.length}`, zjz.ok && zjz.cfg.keys.length === 20);

  // ── 2. 抽样键：x/y/keyCode/type 与源 JSON 一致（含 type10 的第二点）──
  if (pubgm.cfg.keys.length === 21) {
    // 源 JSON keys[0] = {"onDown":{"endX":-101,"endY":0,"type":1,"x":405,"y":1665},"keyCode":25}
    equal(items, 'pubgm keys[0] x/y/keyCode/type（鼠标左键）', '405/1665/25/1',
      keyPosSig(pubgm.cfg.keys[0]));
    // 源 JSON keys[20] = {"onDown":{"endX":3613,"endY":2200,"type":10,"x":3978,"y":1188},"keyCode":110}
    equal(items, 'pubgm keys[20] x/y/endX/endY/keyCode/type（type10 两点）',
      '3978/1188/3613/2200/110/10', keySig(pubgm.cfg.keys[20]));
  } else {
    equalCheck(items, 'pubgm 抽样键', '21 个键', `只有 ${pubgm.cfg.keys.length} 个键`, false);
  }
  if (hyxd.cfg.keys.length === 19) {
    // 源 JSON keys[6] = {"onDown":{"endX":-101,"endY":0,"type":13,"x":4365,"y":1062},"keyCode":133}
    equal(items, 'hyxd keys[6] x/y/keyCode/type（type13 吃鸡视角）', '4365/1062/133/13',
      keyPosSig(hyxd.cfg.keys[6]));
  } else {
    equalCheck(items, 'hyxd 抽样键', '19 个键', `只有 ${hyxd.cfg.keys.length} 个键`, false);
  }
  if (zjz.cfg.keys.length === 20) {
    // 源 JSON keys[18] = type10：endX 4518 / endY 666 / x 4536 / y 369 / keyCode 124
    equal(items, 'zjz keys[18] x/y/endX/endY/keyCode/type', '4536/369/4518/666/124/10',
      keySig(zjz.cfg.keys[18]));
  } else {
    equalCheck(items, 'zjz 抽样键', '20 个键', `只有 ${zjz.cfg.keys.length} 个键`, false);
  }
  if (lx12.cfg.keys.length === 8) {
    // 源 JSON keys[0] = {"onDown":{"endX":-101,"endY":0,"type":1,"x":4266,"y":2817},"keyCode":134}
    equal(items, 'lx12 keys[0] x/y/keyCode/type', '4266/2817/134/1', keyPosSig(lx12.cfg.keys[0]));
  } else {
    equalCheck(items, 'lx12 抽样键', '8 个键', `只有 ${lx12.cfg.keys.length} 个键`, false);
  }

  // ── 3. direction：属性字段全量一致（5 样本 r/center/四方向/walk_on/keycode_walk）──
  equal(items, 'direction 字段（r/centerX/centerY/上右下左/walk_on/keycode_walk）',
    '100/1242/2394/94/109/108/107/0/0|90/963/2385/94/109/108/107/1/0|' +
      '115/1098/2376/94/109/108/107/1/0|100/918/2376/94/109/108/107/1/0|' +
      '85/976/2394/94/109/108/107/1/0', [
        dirSig(cf.cfg), dirSig(hyxd.cfg), dirSig(lx12.cfg), dirSig(pubgm.cfg), dirSig(zjz.cfg)
      ].join('|'));

  // ── 4. mouse：moveSpeed 必须取 attribute.moveSpeed（0），不是 attribute.speed（样本恒为 2/0）──
  equal(items, 'mouse 字段（centerX/centerY/moveSpeed，speed 字段不参与）',
    '4257/1881/0|3276/1737/0|3645/1449/0|3240/1341/0|3267/1278/0', [
      mouseSig(cf.cfg), mouseSig(hyxd.cfg), mouseSig(lx12.cfg), mouseSig(pubgm.cfg), mouseSig(zjz.cfg)
    ].join('|'));

  // ── 5. motions：出厂样本都不含 motions（源 JSON 无该字段 → 空数组 → 不写摇杆段）──
  equal(items, 'motions 数量（出厂样本均无 motions 字段）', '0,0,0,0,0', [
    `${cf.cfg.motions.length}`, `${hyxd.cfg.motions.length}`, `${lx12.cfg.motions.length}`,
    `${pubgm.cfg.motions.length}`, `${zjz.cfg.motions.length}`
  ].join(','));

  // ── 6. 9 种 KeyBean.type 全覆盖（1/3/7/8/10/13/17/20/23）──
  const all: XyBridgeResult = XyPresetBridge.fromJsonText(XyBridgeFixture.ALL_TYPES_JSON, 1, 1);
  const typeSeq: Array<string> = [];
  for (let i = 0; i < all.cfg.keys.length; i++) {
    typeSeq.push(`${all.cfg.keys[i].type}`);
  }
  equalCheck(items, '9 种 type 全覆盖：keys 数 + 类型序列', '1,3,7,8,10,13,17,20,23',
    typeSeq.join(','), all.ok && typeSeq.join(',') === '1,3,7,8,10,13,17,20,23');
  if (all.ok && all.cfg.keys.length === 9) {
    const k3: XyKey = all.cfg.keys[1];
    equal(items, 'type3：mobaController/r', '1/100', `${k3.mobaController}/${k3.r}`);
    equal(items, 'type7：freq', '5', `${all.cfg.keys[2].freq}`);
    const k8: XyKey = all.cfg.keys[3];
    const pts: Array<string> = [];
    for (let i = 0; i < k8.points.length; i++) {
      const p: XyPoint = k8.points[i];
      pts.push(`${p.x},${p.y}`);
    }
    equal(items, 'type8：points 个数与坐标', '2|300,400|500,600',
      `${k8.points.length}|${pts.join('|')}`);
    equal(items, 'type10：endX/endY（第二点）', '1500/2500',
      `${all.cfg.keys[4].endX}/${all.cfg.keys[4].endY}`);
    equal(items, 'type13/type17：upmouse', '0/1',
      `${all.cfg.keys[5].upmouse}/${all.cfg.keys[6].upmouse}`);
    const k20: XyKey = all.cfg.keys[7];
    equal(items, 'type20：freq/switchKey', '4/110', `${k20.freq}/${k20.switchKey}`);
    // #8 abw.e()：support1..4 要如实落到按键上（编码器据此推导 cfg.support）
    equal(items, 'type20 → 按键 support1..4', '1,2,3,4',
      `${k20.support1},${k20.support2},${k20.support3},${k20.support4}`);
    // abw.e()：cfg.support = 第一个 type20 按键的 support1..4
    equal(items, 'type20 → cfg.support 4 字节', '1,2,3,4', [
      `${all.cfg.support[0]}`, `${all.cfg.support[1]}`, `${all.cfg.support[2]}`, `${all.cfg.support[3]}`
    ].join(','));
    const k23: XyKey = all.cfg.keys[8];
    equal(items, 'type23：macroId 如实填 + macroIndex=-1 + macroValid=false（无宏库）', '7/-1/false',
      `${k23.macroId}/${k23.macroIndex}/${k23.macroValid}`);
    equal(items, 'globalConfigBean.repeatClickSwitch', '25', `${all.cfg.repeatSwitch}`);
  } else {
    equalCheck(items, '9 类型样本可解析', 'ok=true, 9 键', `ok=${all.ok}, ${all.cfg.keys.length} 键`, false);
  }

  // ── 7. 缺 type/x/y：与 PresetCodec 一致直接拒收（Gson 虽然会给 0，但 0 坐标/0 类型是坏数据） ──
  const miss: XyBridgeResult = XyPresetBridge.fromJsonText(XyBridgeFixture.MISSING_FIELDS_JSON, 1, 1);
  errorCheck(items, '缺字段：键位缺 x（只给 type）', 'keys[0] 缺少字段 x', miss);
  const missType: XyBridgeResult =
    XyPresetBridge.fromJsonText('{"keys":[{"attribute":{"onDown":{"x":1,"y":2}}}]}', 1, 1);
  errorCheck(items, '缺字段：键位缺 type', 'keys[0] 缺少字段 type', missType);
  // 缺 endX/endY → Gson 默认 0（不是编辑器哨兵 -101）；type10 第二点为 (0,0)
  const noEnd: XyBridgeResult =
    XyPresetBridge.fromJsonText('{"keys":[{"keyCode":110,"type":10,"x":1,"y":2}]}', 1, 1);
  equalCheck(items, '缺 endX/endY → Gson 默认 0（不报错，warning 提示）', 'ok=true, 0/0, warning≥1',
    `ok=${noEnd.ok}, ${noEnd.cfg.keys.length === 1 ? `${noEnd.cfg.keys[0].endX}/${noEnd.cfg.keys[0].endY}` : '-'}, ` +
      `warning=${noEnd.warnings.length >= 1}`,
    noEnd.ok && noEnd.cfg.keys.length === 1 && noEnd.cfg.keys[0].endX === 0 &&
      noEnd.cfg.keys[0].endY === 0 && noEnd.warnings.length >= 1);

  // ── 8. 非法比例 / 非法型号 ──
  const badRatio: XyBridgeResult =
    XyPresetBridge.fromDotText('3/21:9/非法比例/' + XyBridgeFixture.COMPACT_JSON, 1, 1);
  errorCheck(items, '非法宽高比 21:9', '宽高比非法', badRatio);
  const badDevice: XyBridgeResult =
    XyPresetBridge.fromDotText('9/16:9/非法型号/' + XyBridgeFixture.COMPACT_JSON, 1, 1);
  errorCheck(items, '非法设备型号 9', '设备型号越界', badDevice);

  // ── 9. 空 JSON：空串 / 空对象 都拒收 ──
  const emptyText: XyBridgeResult = XyPresetBridge.fromJsonText('   ', 1, 1);
  errorCheck(items, '空 JSON 文本', 'JSON 文本为空', emptyText);
  const emptyObj: XyBridgeResult =
    XyPresetBridge.fromJsonText(XyBridgeFixture.EMPTY_OBJECT_JSON, 1, 1);
  errorCheck(items, '空对象（无任何可写控件）', '不含任何可写入的控件', emptyObj);

  // ── 10. 纯 `.d` 前缀：JSON 段内含 `/` 也不能被截断（split('/',4) 语义）──
  const slash: XyBridgeResult =
    XyPresetBridge.fromDotText(PREFIX_3_16_9 + XyBridgeFixture.SLASH_IN_JSON, 1, 1);
  equalCheck(items, '纯 .d 前缀解析（JSON 内含 "/"）', 'ok=true, 1 键, 25/1',
    `ok=${slash.ok}, ${slash.cfg.keys.length} 键, ${slash.cfg.keys.length === 1 ?
      `${slash.cfg.keys[0].keyCode}/${slash.cfg.keys[0].type}` : '-'}`,
    slash.ok && slash.cfg.keys.length === 1 && slash.cfg.keys[0].keyCode === 25);

  // ── 11. 多行 `.d`：与源实现一致只取首个非空行，并给 warning ──
  const multiText: string = PREFIX_3_16_9 + XyBridgeFixture.PUBGM_JSON + '\r\n' +
    PREFIX_3_16_9 + XyBridgeFixture.LX12_JSON + '\r\n';
  const multi: XyBridgeResult = XyPresetBridge.fromDotText(multiText, 1, 1);
  let multiWarn: boolean = false;
  for (let i = 0; i < multi.warnings.length; i++) {
    if (multi.warnings[i].indexOf('仅转换首行') >= 0) {
      multiWarn = true;
    }
  }
  equalCheck(items, '多行 .d 只转首行（pubgm 21 键）+ warning', '21 键 + 含「仅转换首行」',
    `${multi.cfg.keys.length} 键, warning=${multiWarn}`, multi.ok && multi.cfg.keys.length === 21 && multiWarn);

  // ── 12. 紧凑写法（无 attribute.onDown）──
  const compact: XyBridgeResult = XyPresetBridge.fromJsonText(XyBridgeFixture.COMPACT_JSON, 1, 1);
  equalCheck(items, '紧凑写法 keys[0]', '4266/2817/-101/0/134/1',
    compact.cfg.keys.length === 1 ? keySig(compact.cfg.keys[0]) : 'no-key',
    compact.ok && compact.cfg.keys.length === 1);

  // ── 13. 入参 gameId / slot 原样落到 cfg ──
  const slotCfg: XyBridgeResult = XyPresetBridge.fromJsonText(XyBridgeFixture.COMPACT_JSON, 7, 2);
  equal(items, '入参 gameId/slot（gameId=7, slot=M=2）', '7/2',
    `${slotCfg.cfg.gameId}/${slotCfg.cfg.slot}`);

  // ── 14. 默认设备画像：K3（deviceType 6）+ 8.5.884 + Utman 策略 ──
  const prof: XyDeviceProfile = XyPresetBridge.defaultProfile();
  equal(items, '默认设备画像 deviceType/version/strategyCode',
    '6/8.5.884/0', `${prof.deviceType}/${prof.versionMajor}.${prof.versionMinor}.${prof.versionGit}` +
      `/${prof.strategyCode}`);

  // ── 15. 交给编码器：包长 / 记录数（手算，见 docs/11 §3-§5）──
  // 41 固定头 + 鼠标 13 + 方向盘 12（#117：walk_on=1 但 keycode_walk=0 → yz.java:34 不写静步尾）+ 键 137
  //   键 137 = 鼠标键 type1 ×2 ×8B + 键盘 type1 ×17 ×6B + type13 ×1 ×7B + 键盘 type10 ×1 ×12B
  // 记录数 = 鼠标 2 + 方向盘 2 + 键 21（#117：静步尾不写、不再计数；每键恒 +1）
  // 无 type7 → 不写重复点击尾；deviceType=6 无 USB 位 → 不写 USB 尾
  const packet: Uint8Array = XiaoyaoCodec.encode(pubgm.cfg, SCREEN_MIN);
  equalCheck(items, 'encode(pubgm, 1080) 包长 0 < len ≤ 291', '41~291 之间',
    `${packet.length}`, packet.length > 0 && packet.length <= PACKET_LIMIT);
  equal(items, 'encode(pubgm, 1080) 精确包长（手算 41+13+12+137，含 #117 无静步尾）', '203', `${packet.length}`);
  equal(items, 'encode(pubgm, 1080) 记录数（2+2+21）', '25',
    `${packet[XiaoyaoCodec.RECORD_COUNT_INDEX]}`);
  equal(items, '指令流总长字段 = 包长 - 41', '162', `${packet[XiaoyaoCodec.STREAM_LEN_INDEX] |
    (packet[XiaoyaoCodec.STREAM_LEN_INDEX + 1] << 8)}`);
  equal(items, '编码未发生缓冲截断', 'false', `${XiaoyaoCodec.lastEncodeTruncated}`);

  // ── 16. 9 类型样本也必须能编码，且不超传输上限 ──
  const allPacket: Uint8Array = XiaoyaoCodec.encode(all.cfg, SCREEN_MIN);
  equalCheck(items, 'encode(9 类型样本, 1080) 包长 0 < len ≤ 291', '41~291 之间',
    `${allPacket.length}`, allPacket.length > 0 && allPacket.length <= PACKET_LIMIT);

  // ── 17. 编码器可回读：bridge → encode → decode → encode 逐字节相等（#3 硬回归，不再只验键数）──
  const decoded: XyConfig = XiaoyaoCodec.decode(packet);
  decoded.device = XyPresetBridge.defaultProfile();
  const reEncoded: Uint8Array = XiaoyaoCodec.encode(decoded, SCREEN_MIN);
  equalCheck(items, 'bridge → encode → decode → encode 逐字节相等（pubgm 21 键）', '无错误, 21 键, 字节一致',
    `err=「${decoded.decodeError}」, keys=${decoded.keys.length}, equal=${bytesEqual(packet, reEncoded)}`,
    decoded.decodeError.length === 0 && decoded.keys.length === pubgm.cfg.keys.length &&
      bytesEqual(packet, reEncoded));
  // 9 类型样本（含 type20/type23/type8/type7/type3/type10）同样逐字节往返
  const allDecoded: XyConfig = XiaoyaoCodec.decode(allPacket);
  allDecoded.device = XyPresetBridge.defaultProfile();
  const allReEncoded: Uint8Array = XiaoyaoCodec.encode(allDecoded, SCREEN_MIN);
  equalCheck(items, 'bridge → encode → decode → encode 逐字节相等（9 类型样本）', '无错误, 字节一致',
    `err=「${allDecoded.decodeError}」, equal=${bytesEqual(allPacket, allReEncoded)}`,
    allDecoded.decodeError.length === 0 && allDecoded.unknownOps.length === 0 &&
      bytesEqual(allPacket, allReEncoded));

  // ── 18. #9 多行 .d 选行（aky.java:106-153）：比例过滤 → device 选行 → 回退 ──
  // 每行 x 区分：3/16:9→1, 6/16:9→3, 3/18:9→5, 6/18:9→7
  const pick169d6: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, 6, '16:9', 1, 1);
  equalCheck(items, '多行选行：16:9 + device=6 → 6/16:9 行（x=3）', 'x=3, title=官方预设',
    `x=${pick169d6.ok && pick169d6.cfg.keys.length > 0 ? pick169d6.cfg.keys[0].x : '-'}, ` +
      `title=${pick169d6.presetTitle}`,
    pick169d6.ok && pick169d6.cfg.keys.length === 1 && pick169d6.cfg.keys[0].x === 3 &&
      pick169d6.presetTitle === '官方预设' && pick169d6.presetRatio === '16:9');
  const pick189d3: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, 3, '18:9', 1, 1);
  equalCheck(items, '多行选行：18:9 + device=3 → 3/18:9 行（x=5，title=全面屏）', 'x=5, ratio=18:9',
    `x=${pick189d3.ok && pick189d3.cfg.keys.length > 0 ? pick189d3.cfg.keys[0].x : '-'}, ` +
      `ratio=${pick189d3.presetRatio}`,
    pick189d3.ok && pick189d3.cfg.keys.length === 1 && pick189d3.cfg.keys[0].x === 5 &&
      pick189d3.presetRatio === '18:9' && pick189d3.presetTitle === '官方预设-全面屏手机');
  // 19.5:9 没有对应行 → 按 aky.java:121 回退为全部 default 行，再按 device=6 取第一条 6 行（6/16:9，x=3）
  const pick195d6: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, 6, '19.5:9', 1, 1);
  equalCheck(items, '多行选行：19.5:9 无匹配行 → 回退全部 default 行再按 device=6 → 6/16:9（x=3）',
    'x=3', `x=${pick195d6.ok && pick195d6.cfg.keys.length > 0 ? pick195d6.cfg.keys[0].x : '-'}`,
    pick195d6.ok && pick195d6.cfg.keys.length === 1 && pick195d6.cfg.keys[0].x === 3);
  // device=4 无匹配行 → Java 返回空；本接口降级为首个候选（比例过滤后首行 = 3/18:9，x=5）并给 warning
  const pick189d4: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, 4, '18:9', 1, 1);
  let pickWarn: boolean = false;
  for (let i = 0; i < pick189d4.warnings.length; i++) {
    if (pick189d4.warnings[i].indexOf('没有 device=4 的行') >= 0) {
      pickWarn = true;
    }
  }
  equalCheck(items, '多行选行：device=4 无匹配 → 降级 18:9 首行（x=5）+ warning', 'x=5, warning=true',
    `x=${pick189d4.ok && pick189d4.cfg.keys.length > 0 ? pick189d4.cfg.keys[0].x : '-'}, warning=${pickWarn}`,
    pick189d4.ok && pick189d4.cfg.keys.length === 1 && pick189d4.cfg.keys[0].x === 5 && pickWarn);
  // device<0（未连接）→ 不按机型筛，按比例取候选首行
  const pick189none: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, -1, '18:9', 1, 1);
  equalCheck(items, '多行选行：device=-1 且 18:9 → 候选首行 3/18:9（x=5）', 'x=5',
    `x=${pick189none.ok && pick189none.cfg.keys.length > 0 ? pick189none.cfg.keys[0].x : '-'}`,
    pick189none.ok && pick189none.cfg.keys.length === 1 && pick189none.cfg.keys[0].x === 5);
  // ratio 非法/空 → 不按比例筛，device=6 命中 6/16:9（x=3）
  const pickNoRatio: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT, 6, '', 1, 1);
  equalCheck(items, '多行选行：ratio 空 → 不按比例筛，device=6 → 6/16:9（x=3）', 'x=3',
    `x=${pickNoRatio.ok && pickNoRatio.cfg.keys.length > 0 ? pickNoRatio.cfg.keys[0].x : '-'}`,
    pickNoRatio.ok && pickNoRatio.cfg.keys.length === 1 && pickNoRatio.cfg.keys[0].x === 3);

  // ── 19. custom.d 三段行（device/title/{json}，z=true）与 4 段自动判别 ──
  const custom3: XyBridgeResult = XyPresetBridge.fromDotText(XyBridgeFixture.CUSTOM_3SEG_LINE, 1, 1);
  equalCheck(items, 'custom.d 三段行解析：device=6, title=我的预设, ratio 空', '6/我的预设/|x=10',
    `${custom3.presetDevice}/${custom3.presetTitle}/${custom3.presetRatio}|` +
      `x=${custom3.ok && custom3.cfg.keys.length > 0 ? custom3.cfg.keys[0].x : '-'}`,
    custom3.ok && custom3.presetDevice === 6 && custom3.presetTitle === '我的预设' &&
      custom3.presetRatio === '' && custom3.cfg.keys.length === 1 && custom3.cfg.keys[0].x === 10);
  const customAt: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT_WITH_CUSTOM, 6, '16:9', 1, 1);
  equalCheck(items, '多行混合：custom 行优先（device=6 命中 custom 的 x=9）', 'x=9, title=我的预设',
    `x=${customAt.ok && customAt.cfg.keys.length > 0 ? customAt.cfg.keys[0].x : '-'}, title=${customAt.presetTitle}`,
    customAt.ok && customAt.cfg.keys.length === 1 && customAt.cfg.keys[0].x === 9 &&
      customAt.presetTitle === '我的预设');
  const customAt3: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(XyBridgeFixture.MULTI_DOT_WITH_CUSTOM, 3, '18:9', 1, 1);
  equalCheck(items, '多行混合：device=3 跳过 custom（device=6）→ 3/18:9（x=5）', 'x=5',
    `x=${customAt3.ok && customAt3.cfg.keys.length > 0 ? customAt3.cfg.keys[0].x : '-'}`,
    customAt3.ok && customAt3.cfg.keys.length === 1 && customAt3.cfg.keys[0].x === 5);

  // ── 20. ratioOfScreen（aky.java:124-129）：<=1.9→16:9；1.9~2.1→18:9；>=2.1→19.5:9 ──
  equal(items, 'ratioOfScreen 边界（1.9 / 2.1 归两端）',
    '16:9|16:9|18:9|19.5:9|19.5:9|16:9|16:9|18:9', [
      XyPresetBridge.ratioOfScreen(1920, 1080), // 1.777…
      XyPresetBridge.ratioOfScreen(2052, 1080), // 1.9 整
      XyPresetBridge.ratioOfScreen(2160, 1080), // 2.0
      XyPresetBridge.ratioOfScreen(2268, 1080), // 2.1 整
      XyPresetBridge.ratioOfScreen(2340, 1080), // 2.166…
      XyPresetBridge.ratioOfScreen(1080, 1920), // 竖屏取长边/短边
      XyPresetBridge.ratioOfScreen(0, 1080), // 非法 → 默认 16:9
      XyPresetBridge.ratioOfScreen(2200, 1080) // 2.037
    ].join('|'));


  // ══════════════ 第四轮新基准：#105 macroAttributes[] / #106 mouse.resetTime / #117 walkKey ══════════════
  const newJson: string = '{"mouse":{"attribute":{"centerX":100,"centerY":200,"moveSpeed":10,"resetTime":1234}},' +
    '"keys":[{"keyCode":110,"type":23,"x":1,"y":2,"attribute":{"macroAttributes":[{"macroId":7},{"macroId":8}]}},' +
    '{"keyCode":111,"type":23,"x":3,"y":4,"attribute":{"macroAttribute":{"macroId":9}}}]}';
  const nr: XyBridgeResult = XyPresetBridge.fromJsonText(newJson, 1, 1);
  const gsJson: string = '{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}],' +
    '"globalConfigBean":{"repeatClickSwitch":0,"supportFireSwitch":94}}';
  const gsr: XyBridgeResult = XyPresetBridge.fromJsonText(gsJson, 1, 1);
  equal(items, '#101 globalConfigBean.supportFireSwitch 解析为 94 / repeatClickSwitch 默认 0',
    'true/94/0',
    `${gsr.ok}/${gsr.cfg.supportFireSwitch}/${gsr.cfg.repeatSwitch}`);
  equal(items, '#106 mouse.attribute.resetTime 解析并保留（1234）', 'true/1234',
    `${nr.ok}/${nr.cfg.mouse !== null ? nr.cfg.mouse.resetTime : -1}`);
  equal(items, '#105 macroAttributes[] 解析为 macroIds=[7,8]（优先于旧单数）', 'true/7,8/7',
    `${nr.ok}/${nr.cfg.keys.length > 0 ? nr.cfg.keys[0].macroIds.join(',') : ''}/${nr.cfg.keys.length > 0 ? nr.cfg.keys[0].macroId : -1}`);
  equal(items, '#105 旧单数 macroAttribute 仍兼容（macroIds=[9]）', '9/9',
    `${nr.cfg.keys.length > 1 ? nr.cfg.keys[1].macroIds.join(',') : ''}/${nr.cfg.keys.length > 1 ? nr.cfg.keys[1].macroId : -1}`);
  const walkJson: string = '{"direction":{"walk_on":1,"keycode_walk":0,"attribute":{"centerX":1,"centerY":2,"radius":10}},"keys":[]}';
  const wr: XyBridgeResult = XyPresetBridge.fromJsonText(walkJson, 1, 1);
  let walkWarn: boolean = false;
  for (let wi = 0; wi < wr.warnings.length; wi++) {
    if (wr.warnings[wi].indexOf('walkKey>0') >= 0 || wr.warnings[wi].indexOf('keycode_walk') >= 0) {
      walkWarn = true;
    }
  }
  equal(items, '#117 walk_on=1 但 keycode_walk=0 → 告警按 walkKey>0 假设（不写静步尾）', 'true', `${walkWarn}`);
  const walkJson2: string = '{"direction":{"walk_on":0,"keycode_walk":94,"attribute":{"centerX":1,"centerY":2,"radius":10}},"keys":[]}';
  const wr2: XyBridgeResult = XyPresetBridge.fromJsonText(walkJson2, 1, 1);
  let walkWarn2: boolean = false;
  for (let wi = 0; wi < wr2.warnings.length; wi++) {
    if (wr2.warnings[wi].indexOf('仍会写静步尾') >= 0) {
      walkWarn2 = true;
    }
  }
  equal(items, '#117 walk_on=0 但 keycode_walk=94>0 → 告警仍会写静步尾', 'true', `${walkWarn2}`);


  // ══════════════ 独立复核 B4：type26 deltaTime 真实路径 attribute.support.deltaTime* ══════════════
  const dtNewJson: string = '{"keys":[{"keyCode":110,"type":26,"x":100,"y":200,' +
    '"attribute":{"support":{"deltaTime1":10,"deltaTime2":20,"deltaTime3":30}}}]}';
  const dtNew: XyBridgeResult = XyPresetBridge.fromJsonText(dtNewJson, 1, 1);
  equal(items, 'B4 type26 deltaTime 从 attribute.support.deltaTime1..3 读（10/20/30）', 'true/10/20/30',
    `${dtNew.ok}/${dtNew.cfg.keys.length > 0 ? dtNew.cfg.keys[0].deltaTime1 : -1}/` +
      `${dtNew.cfg.keys.length > 0 ? dtNew.cfg.keys[0].deltaTime2 : -1}/` +
      `${dtNew.cfg.keys.length > 0 ? dtNew.cfg.keys[0].deltaTime3 : -1}`);
  const dtOldJson: string = '{"keys":[{"keyCode":110,"type":26,"x":100,"y":200,' +
    '"attribute":{"deltaTime1":11,"deltaTime2":22,"deltaTime3":33}}]}';
  const dtOld: XyBridgeResult = XyPresetBridge.fromJsonText(dtOldJson, 1, 1);
  equal(items, 'B4 旧顶层 attribute.deltaTime* 仍兼容（11/22/33）', 'true/11/22/33',
    `${dtOld.ok}/${dtOld.cfg.keys.length > 0 ? dtOld.cfg.keys[0].deltaTime1 : -1}/` +
      `${dtOld.cfg.keys.length > 0 ? dtOld.cfg.keys[0].deltaTime2 : -1}/` +
      `${dtOld.cfg.keys.length > 0 ? dtOld.cfg.keys[0].deltaTime3 : -1}`);
  const dtPrefJson: string = '{"keys":[{"keyCode":110,"type":26,"x":100,"y":200,' +
    '"attribute":{"support":{"deltaTime1":1,"deltaTime2":2,"deltaTime3":3},' +
    '"deltaTime1":9,"deltaTime2":9,"deltaTime3":9}}]}';
  const dtPref: XyBridgeResult = XyPresetBridge.fromJsonText(dtPrefJson, 1, 1);
  equal(items, 'B4 support.deltaTime* 优先于旧顶层（1/2/3）', '1/2/3',
    `${dtPref.cfg.keys.length > 0 ? dtPref.cfg.keys[0].deltaTime1 : -1}/` +
      `${dtPref.cfg.keys.length > 0 ? dtPref.cfg.keys[0].deltaTime2 : -1}/` +
      `${dtPref.cfg.keys.length > 0 ? dtPref.cfg.keys[0].deltaTime3 : -1}`);
  const nwJson: string = '{"keys":[{"keyCode":110,"type":24,"x":1,"y":2},' +
    '{"keyCode":110,"type":26,"x":1,"y":2,"attribute":{"support":{"deltaTime1":1,"deltaTime2":2,"deltaTime3":3}}},' +
    '{"keyCode":110,"type":27,"x":1,"y":2}]}';
  const nw: XyBridgeResult = XyPresetBridge.fromJsonText(nwJson, 1, 1);
  let nwWarn: number = 0;
  for (let wi = 0; wi < nw.warnings.length; wi++) {
    if (nw.warnings[wi].indexOf('不在') >= 0) {
      nwWarn++;
    }
  }
  equal(items, 'B4 type24/26/27 不再报「不在编码分支」误告警', 'true/0',
    `${nw.ok}/${nwWarn}`);

  return items;
}


