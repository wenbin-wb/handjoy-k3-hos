/**
 * CatalogSync 自定义源安全校验自检（纯逻辑，不联网）。
 *
 * 新审计 #151：`isSafeHttpsUrl`/`isLoopbackOrPrivateHost`/`hostOf` 原先只做字符串前缀黑名单，
 * 未规范化 host 就比对，可被等价编码绕过（IPv4-映射 IPv6、十进制/十六进制主机、百分号编码点号、
 * 尾随点 FQDN、IPv6 ULA/链路本地未覆盖整段）。本自检：
 * - 逐条覆盖审计证据列出的绕过向量（修复后必须全部判为不安全）；
 * - 覆盖 #137A 原有规则不回归（合法公网 https 域名仍放行、userinfo 仍拒绝、IPv4 私网前缀仍拒绝）。
 *
 * 与 `mapping/PresetSelfTest.ets` 里既有的 `runCatalogSelfTest()`（games/presets 模型校验）是
 * 两个独立自检组：本文件只聚焦 #151 的 URL 安全校验，不重复/不改动既有组。
 */
import { CatalogSync } from './CatalogSync';

export class CatalogSelfTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

function equal(items: Array<CatalogSelfTestItem>, name: string, expected: string, actual: string): void {
  const it: CatalogSelfTestItem = new CatalogSelfTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

/** 断言某 URL 被判为「不安全」（isValidSourceUrl=false 且 normalizeSourceUrl 归一化为空串） */
function rejected(items: Array<CatalogSelfTestItem>, name: string, url: string): void {
  const valid: boolean = CatalogSync.isValidSourceUrl(url);
  const normalized: string = CatalogSync.normalizeSourceUrl(url);
  const it: CatalogSelfTestItem = new CatalogSelfTestItem();
  it.name = name;
  it.expected = 'isValidSourceUrl=false, normalizeSourceUrl=""';
  it.actual = `isValidSourceUrl=${valid}, normalizeSourceUrl="${normalized}"`;
  it.pass = !valid && normalized.length === 0;
  items.push(it);
}

/** 断言某 URL 被判为「安全」（isValidSourceUrl=true 且 normalizeSourceUrl 原样保留，仅去尾斜杠） */
function accepted(items: Array<CatalogSelfTestItem>, name: string, url: string, expectedNormalized: string): void {
  const valid: boolean = CatalogSync.isValidSourceUrl(url);
  const normalized: string = CatalogSync.normalizeSourceUrl(url);
  const it: CatalogSelfTestItem = new CatalogSelfTestItem();
  it.name = name;
  it.expected = `isValidSourceUrl=true, normalizeSourceUrl="${expectedNormalized}"`;
  it.actual = `isValidSourceUrl=${valid}, normalizeSourceUrl="${normalized}"`;
  it.pass = valid && normalized === expectedNormalized;
  items.push(it);
}

export function runCatalogUrlSafetySelfTest(): Array<CatalogSelfTestItem> {
  const items: Array<CatalogSelfTestItem> = [];

  // ---------- #151 绕过修复：审计证据逐条验证（均应被拒绝） ----------
  rejected(items, '#151 IPv4-映射 IPv6（点分）：[::ffff:127.0.0.1]', 'https://[::ffff:127.0.0.1]/catalog');
  rejected(items, '#151 IPv4-映射 IPv6（点分，10.x）：[::ffff:10.0.0.1]', 'https://[::ffff:10.0.0.1]/catalog');
  rejected(items, '#151 IPv4-映射 IPv6（十六进制组）：[::ffff:7f00:1]', 'https://[::ffff:7f00:1]/catalog');
  rejected(items, '#151 十进制主机：2130706433（=127.0.0.1）', 'https://2130706433/catalog');
  rejected(items, '#151 0x 十六进制主机：0x7f000001（=127.0.0.1）', 'https://0x7f000001/catalog');
  rejected(items, '#151 百分号编码点号：127%2E0%2E0%2E1', 'https://127%2E0%2E0%2E1/catalog');
  rejected(items, '#151 尾随点 FQDN：localhost.', 'https://localhost./catalog');
  rejected(items, '#151 IPv6 ULA：[fc00::1]', 'https://[fc00::1]/');
  rejected(items, '#151 IPv6 ULA：[fd12::1]', 'https://[fd12::1]/');
  // 链路本地整段覆盖（不止 fe80 这一个前缀）：fe80::/10 还包含 fe90/fea0/febf 等
  rejected(items, '#151 IPv6 链路本地整段：[fe90::1]', 'https://[fe90::1]/');
  rejected(items, '#151 IPv6 链路本地整段：[febf::1]', 'https://[febf::1]/');
  // 畸形百分号编码：解码失败按不安全处理
  rejected(items, '#151 畸形百分号编码主机：100%', 'https://100%/catalog');

  // ---------- 复核 B1 补充：非规范 IPv6 写法 / IPv4 数值分段（WHATWG 等价归一） ----------
  rejected(items, '#151 B1 IPv6 全展开环回：[0:0:0:0:0:0:0:1]', 'https://[0:0:0:0:0:0:0:1]/catalog');
  rejected(items, '#151 B1 IPv6 全展开映射（十六进制）：[0:0:0:0:0:ffff:7f00:1]',
    'https://[0:0:0:0:0:ffff:7f00:1]/catalog');
  rejected(items, '#151 B1 IPv6 全展开映射（点分）：[0:0:0:0:0:ffff:127.0.0.1]',
    'https://[0:0:0:0:0:ffff:127.0.0.1]/catalog');
  rejected(items, '#151 B1 IPv4 十六进制分段：0x7f.0.0.1', 'https://0x7f.0.0.1/catalog');
  rejected(items, '#151 B1 IPv4 八进制分段：0177.0.0.1', 'https://0177.0.0.1/catalog');
  rejected(items, '#151 B1 IPv4 简写：127.1', 'https://127.1/catalog');

  // ---------- #137A 既有规则不回归 ----------
  accepted(items, '既有：合法公网 https 域名放行', 'https://example.com/catalog/', 'https://example.com/catalog');
  accepted(items, '既有：内置源 Pages 域名放行',
    'https://wenbin-wb.github.io/handjoy-k3-hos/catalog', 'https://wenbin-wb.github.io/handjoy-k3-hos/catalog');
  equal(items, '既有：userinfo 仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('https://user:pass@example.com/')}`);
  equal(items, '既有：非 https 协议仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('http://example.com/')}`);
  equal(items, '既有：127. 私网前缀仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('https://127.0.0.1/')}`);
  equal(items, '既有：10. 私网前缀仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('https://10.1.2.3/')}`);
  equal(items, '既有：192.168. 私网前缀仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('https://192.168.1.1/')}`);
  equal(items, '既有：172.16-31. 私网前缀仍拒绝（172.20 命中）', 'false',
    `${CatalogSync.isValidSourceUrl('https://172.20.0.1/')}`);
  equal(items, '既有：172. 非私网段仍放行（172.32 不在 16-31）', 'true',
    `${CatalogSync.isValidSourceUrl('https://172.32.0.1/')}`);
  equal(items, '既有：169.254. 链路本地前缀仍拒绝', 'false', `${CatalogSync.isValidSourceUrl('https://169.254.1.1/')}`);
  equal(items, '既有：::1 / :: 仍拒绝', 'false|false',
    `${CatalogSync.isValidSourceUrl('https://[::1]/')}|${CatalogSync.isValidSourceUrl('https://[::]/')}`);
  equal(items, '既有：带端口的合法 IPv6 字面量放行（非私网段）', 'true',
    `${CatalogSync.isValidSourceUrl('https://[2001:db8::1]:8443/catalog')}`);

  return items;
}
