/**
 * AppLog.sanitize 自检（纯逻辑，无 IO/无 hilog 依赖）。
 *
 * 新审计 #150：BLE 设备名来自广播/已配对设备，是外部输入，可含 `"`/`…`。原先三条脱敏规则
 * 用「到分隔符为止」+ 懒惰匹配，设备名里一旦出现同样的分隔符，分隔符之后的原始内容会被当成
 * 「正常日志」透传出去（脱敏绕过）。本自检：
 * - 覆盖绕过修复后的「取最后一次分隔符」行为（恶意设备名含 `"`/`…`/` 协议=` 时不再残留原文）；
 * - 覆盖既有规则未回归（MAC 只留后 4 位、长 hex、长数字折叠，以及正常设备名场景）。
 */
import { AppLog } from './AppLog';

export class AppLogTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

function equal(items: Array<AppLogTestItem>, name: string, expected: string, actual: string): void {
  const it: AppLogTestItem = new AppLogTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

/** 断言输出不包含任意一个「不应再泄露」的子串（绕过场景用：只要原文残留即判失败） */
function notLeaked(items: Array<AppLogTestItem>, name: string, sanitized: string, forbidden: Array<string>): void {
  const it: AppLogTestItem = new AppLogTestItem();
  it.name = name;
  it.expected = `不含：${forbidden.join(' / ')}`;
  let leakedOne: string = '';
  for (let i = 0; i < forbidden.length; i++) {
    if (sanitized.indexOf(forbidden[i]) >= 0) {
      leakedOne = forbidden[i];
      break;
    }
  }
  it.actual = leakedOne.length > 0 ? `残留「${leakedOne}」：${sanitized}` : sanitized;
  it.pass = leakedOne.length === 0;
  items.push(it);
}

export function runAppLogSelfTest(): Array<AppLogTestItem> {
  const items: Array<AppLogTestItem> = [];

  // ---------- #150 绕过修复：恶意设备名含分隔符本身 ----------

  // 证据 1：正在连接 Evil…SECRET-TOKEN-ABCDEF…（原实现会残留 SECRET-TOKEN-ABCDEF）
  const eyIn: string = '正在连接 Evil…SECRET-TOKEN-ABCDEF…';
  const eyOut: string = AppLog.sanitize(eyIn);
  equal(items, '#150 正在连接：设备名含「…」→ 整体折叠', '正在连接 <设备>…', eyOut);
  notLeaked(items, '#150 正在连接：不残留注入的 SECRET-TOKEN', eyOut, ['SECRET-TOKEN-ABCDEF', 'Evil']);

  // 证据 2：名称="Evil"REAL-MAC-AA-BB"（原实现会残留 REAL-MAC-AA-BB"）
  const nameIn: string = '已配对设备：id-1 名称="Evil"REAL-MAC-AA-BB"';
  const nameOut: string = AppLog.sanitize(nameIn);
  equal(items, '#150 名称=：设备名含 `"` → 整体折叠', '已配对设备：id-1 名称="<已脱敏>"', nameOut);
  notLeaked(items, '#150 名称=：不残留注入的 REAL-MAC', nameOut, ['REAL-MAC-AA-BB', 'Evil']);

  // 证据 3（同类绕过，#150 一并加固）：已连接：Evil 协议=FAKE 协议=V2 型号=K3
  const connIn: string = '已连接：Evil 协议=FAKE 协议=V2 型号=K3';
  const connOut: string = AppLog.sanitize(connIn);
  equal(items, '#150 已连接：设备名含「 协议=」→ 整体折叠（真实协议/型号保留）',
    '已连接：<设备> 协议=V2 型号=K3', connOut);
  notLeaked(items, '#150 已连接：不残留注入的 Evil/FAKE', connOut, ['Evil', 'FAKE']);

  // ---------- 既有规则不回归 ----------

  equal(items, '既有：正常设备名「正在连接 …」仍折叠', '正在连接 <设备>…',
    AppLog.sanitize('正在连接 HandJoy K3…'));
  equal(items, '既有：正常设备名「名称="…"」仍折叠', '名称="<已脱敏>"',
    AppLog.sanitize('名称="HandJoy K3"'));
  equal(items, '既有：正常「已连接：… 协议=」仍折叠', '已连接：<设备> 协议=V2 型号=K3',
    AppLog.sanitize('已连接：HandJoy K3 协议=V2 型号=K3'));
  equal(items, '既有：BLE MAC 只留后 4 位', '**:**:**:**:AA:BB',
    AppLog.sanitize('11:22:33:44:AA:BB'));
  equal(items, '既有：长 0x hex 折叠', '帧=<hex>', AppLog.sanitize('帧=0x0102030405060708'));
  equal(items, '既有：≥24 连续 hex 折叠', '<hex>',
    AppLog.sanitize('0102030405060708090a0b0c0102030405060708'));
  equal(items, '既有：空格分隔的 8 字节以上 hex 折叠', '帧：<hex>',
    AppLog.sanitize('帧：01 02 03 04 05 06 07 08'));
  equal(items, '既有：≥14 位长数字折叠', 'SN=<num>', AppLog.sanitize('SN=12345678901234'));
  equal(items, '既有：短数字不折叠（<14 位不触发）', 'SN=1234567890123',
    AppLog.sanitize('SN=1234567890123'));
  equal(items, '既有：空字符串原样返回', '', AppLog.sanitize(''));
  equal(items, '既有：无敏感内容的普通文本原样返回', '普通日志文本，无敏感字段',
    AppLog.sanitize('普通日志文本，无敏感字段'));

  // 多行文本（exportText 场景）：每行独立脱敏，不跨行合并
  const multi: string = AppLog.sanitize('正在连接 Evil…SECRET…\n名称="X"');
  equal(items, '#150 多行文本：逐行脱敏且互不污染', '正在连接 <设备>…\n名称="<已脱敏>"', multi);

  return items;
}
