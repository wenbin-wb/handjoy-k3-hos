#!/usr/bin/env node
/**
 * 无头自检入口（#139B）：把 entry/src/main/ets 下 {protocol,mapping,common,ble,service,editor}
 * 的 ArkTS 源复制到临时目录，`.ets → .ts`，给 `@kit.*` 生成空桩，补相对 import 的 `.ts`
 * 扩展名，然后用 Node 的类型剥离运行纯逻辑自检（不依赖 DevEco / 真机 / 模拟器）。
 *
 * 用法：
 *   node tools/run-selftest.mjs            # 跑全部组，逐组打印 通过/总数；有失败 → 退出码 1
 *   node tools/run-selftest.mjs --list     # 只列出组名，不执行
 *   node tools/run-selftest.mjs --keep     # 保留临时目录并打印路径（排错用）
 *   node tools/run-selftest.mjs --group=Edit,Macro   # 只跑指定组
 *
 * 退出码：0 全部通过；1 有失败/导入异常；2 当前 Node 不支持（<22.7，缺 --experimental-transform-types）。
 * 说明：这是「纯逻辑」自检——不含需要 ResourceManager/真机 BLE 的自检（如 runPresetLibrarySelfTest）。
 * 它不替代 devecocli build / check lint；check.sh / check.ps1 会把它作为前置步骤调用（缺失则明确跳过）。
 */
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';

const __filename = fileURLToPath(import.meta.url);
const TOOLS_DIR = dirname(__filename);
const REPO = resolve(TOOLS_DIR, '..');
const ETS_ROOT = join(REPO, 'entry', 'src', 'main', 'ets');
const COPY_DIRS = ['protocol', 'mapping', 'common', 'ble', 'service', 'editor'];
/** Node 22.7+ 支持 --experimental-transform-types；低于该版本直接判「不支持」退出码 2。 */
const MIN_NODE_MAJOR = 22;
const MIN_NODE_MINOR = 7;

/**
 * 自检组：模块相对 COPY_DIRS 根目录的 .ets 路径 + 导出函数 + 可选参数。
 * 需要 deviceType 的 HjSelfTest（不同型号的按键表不同）各跑一遍 3 / 6 / 8 三种典型型号。
 */
const GROUPS = [
  { name: 'Xiaoyao', file: 'protocol/XiaoyaoSelfTest.ets', fn: 'runXiaoyaoSelfTest' },
  { name: 'Macro', file: 'protocol/MacroSelfTest.ets', fn: 'runMacroSelfTest' },
  { name: 'Youyan', file: 'protocol/YouyanSelfTest.ets', fn: 'runYouyanSelfTest' },
  { name: 'Edit', file: 'protocol/EditSelfTest.ets', fn: 'runEditSelfTest' },
  { name: 'EditorConfigTable', file: 'editor/EditorConfigTableSelfTest.ets', fn: 'runEditorConfigTableSelfTest' },
  { name: 'XyPresetBridge', file: 'protocol/XyPresetBridgeTest.ets', fn: 'runXyBridgeTest' },
  { name: 'Preset', file: 'mapping/PresetSelfTest.ets', fn: 'runPresetSelfTest' },
  { name: 'Catalog', file: 'mapping/PresetSelfTest.ets', fn: 'runCatalogSelfTest' },
  { name: 'CatalogUrlSafety', file: 'mapping/CatalogSelfTest.ets', fn: 'runCatalogUrlSafetySelfTest' },
  { name: 'DeviceHub', file: 'common/DeviceHubSelfTest.ets', fn: 'runDeviceHubSelfTest' },
  { name: 'DeviceHubReconcile', file: 'common/DeviceHubSelfTest.ets', fn: 'runDeviceHubReconcileRaceSelfTestWrapped' },
  { name: 'AppLog', file: 'common/AppLogSelfTest.ets', fn: 'runAppLogSelfTest' },
  { name: 'Hj(deviceType=3)', file: 'protocol/HjSelfTest.ets', fn: 'runHjSelfTest', arg: 3 },
];

/** 已知 @kit 模块的最小桩：静态方法给出安全空实现，避免「在 import 期/调用期 undefined」直接崩。 */
const BASE_STUBS = {
  'PerformanceAnalysisKit': 'export const hilog: any = { info(){}, warn(){}, error(){}, debug(){}, fatal(){} };',
  'BasicServicesKit': 'export class BusinessError extends Error { code: number = 0; }\nexport const usbManager: any = {};',
  'LocalizationKit': 'export const resourceManager: any = {};',
  'CoreFileKit': 'export const fileIo: any = {};',
  'NetworkKit': 'export const http: any = {};',
  'ConnectivityKit': 'export const ble: any = { ScanDuty: { SCAN_MODE_LOW_POWER: 0, SCAN_MODE_BALANCED: 1, SCAN_MODE_LOW_LATENCY: 2 }, MatchMode: { MATCH_MODE_AGGRESSIVE: 1, MATCH_MODE_FIRST: 0 }, GattWriteType: { WRITE: 1, WRITE_NO_RESPONSE: 2 } };\n' +
    'export const constant: any = {}; export const access: any = {}; export const connection: any = {};',
  'ArkUI': 'export class UIContext {}\nexport const window: any = {}; export const display: any = {}; export const image: any = {}; export const promptAction: any = {};',
  'ArkTS': 'export const util: any = {};',
  'ArkData': 'export const preferences: any = {};',
  'AbilityKit': 'export class WantAgent {}\nexport const wantAgent: any = {}; export const common: any = {}; export const abilityAccessCtrl: any = {}; export const Permissions: any = {}; export const bundleManager: any = {};',
  'BackgroundTasksKit': 'export const backgroundTaskManager: any = {};',
};

function nodeSupportsTransformTypes() {
  const [major, minor] = process.versions.node.split('.').map((s) => parseInt(s, 10));
  return major > MIN_NODE_MAJOR || (major === MIN_NODE_MAJOR && minor >= MIN_NODE_MINOR);
}

/** 解析 import 声明：取出「导入子句」和「模块说明符」。支持多行、type 前缀、as 别名、默认导入。 */
function parseImports(source) {
  const out = [];
  // import type { A, B } from '...'  /  import { A, B as C } from '...'  /  import X from '...'  /  import '...'
  const re = /import\s+(?:type\s+)?(?:([\s\S]*?)\s+from\s+)?['"]([^'"]+)['"]\s*;?/g;
  let m;
  while ((m = re.exec(source)) !== null) {
    out.push({ clause: m[1] || '', spec: m[2], full: m[0] });
  }
  return out;
}

/** 从导入子句里取具名成员（去掉 type 修饰、as 别名取左侧原名）。 */
function importedNames(clause) {
  const names = [];
  const brace = clause.match(/\{([\s\S]*?)\}/);
  if (brace) {
    for (const raw of brace[1].split(',')) {
      const part = raw.trim();
      if (!part || part.startsWith('type ')) {
        continue;
      }
      const name = part.split(/\s+as\s+/)[0].trim();
      if (name && /^[A-Za-z_$][\w$]*$/.test(name)) {
        names.push(name);
      }
    }
  }
  let rest = clause.replace(/\{[\s\S]*?\}/, '').replace(',', '').trim();
  // 默认导入 `import Foo from '...'`：Foo 也可能在具名里出现
  const def = rest.split(/\s+as\s+/)[0].trim();
  if (def && /^[A-Za-z_$][\w$]*$/.test(def)) {
    names.push(def);
  }
  return names;
}

function stubExportName(existing, name) {
  // 已有 export const / class / function / enum 同名即视为已导出
  const re = new RegExp('export\\s+(?:const|let|var|class|function|enum)\\s+' + name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\b');
  return re.test(existing);
}

/** 把一个 @kit.* 模块的桩补齐到临时目录：已有 BASE_STUBS 种子 + 从 import 子句补出缺失的导出名。 */
function writeStub(stubsDir, spec, names) {
  const kitName = spec.slice('@kit.'.length);
  const file = join(stubsDir, kitName + '.ts');
  let body = existsSync(file) ? readFileSync(file, 'utf8') : (BASE_STUBS[kitName] || '');
  for (const name of names) {
    if (stubExportName(body, name)) {
      continue;
    }
    // 值导出即可（类型注解在剥离阶段会被擦除；运行期只要求标识符存在）
    body += '\nexport const ' + name + ': any = {};\n';
  }
  writeFileSync(file, body, 'utf8');
}

/** 复制目录树里的 .ets → .ts（保留目录结构）。返回复制的 .ets 相对路径列表。 */
function copySources(tmpRoot) {
  const copied = [];
  for (const dir of COPY_DIRS) {
    const src = join(ETS_ROOT, dir);
    if (!existsSync(src)) {
      continue;
    }
    cpSync(src, join(tmpRoot, dir), {
      recursive: true,
      filter: (f) => statSync(f).isDirectory() || f.endsWith('.ets'),
    });
    // cpSync 带 filter 后目录里的 .ets 按原名复制，这里统一改名为 .ts
    const walk = (d) => {
      for (const ent of readdirSync(d, { withFileTypes: true })) {
        const p = join(d, ent.name);
        if (ent.isDirectory()) {
          walk(p);
        } else if (ent.name.endsWith('.ets')) {
          const rel = relative(tmpRoot, p);
          writeFileSync(join(d, ent.name.slice(0, -'.ets'.length) + '.ts'), readFileSync(p, 'utf8'));
          rmSync(p);
          copied.push(rel.slice(0, -'.ets'.length) + '.ts');
        }
      }
    };
    walk(join(tmpRoot, dir));
  }
  return copied;
}

/** 改写所有 .ts 的 import：@kit.* → 本地桩；相对路径补 .ts 扩展名。 */
function rewriteImports(tmpRoot, files) {
  const stubsDir = join(tmpRoot, 'kit-stubs');
  mkdirSync(stubsDir, { recursive: true });
  for (const rel of files) {
    const p = join(tmpRoot, rel);
    let src = readFileSync(p, 'utf8');
    const imports = parseImports(src);
    for (const im of imports) {
      if (im.spec.startsWith('@kit.')) {
        writeStub(stubsDir, im.spec, importedNames(im.clause));
      }
    }
    // 统一改写 import 说明符（保留 import 子句原样）
    src = src.replace(
      /(from\s+)(['"])([^'"]+)\2/g,
      (all, pre, q, spec) => {
        if (spec.startsWith('@kit.')) {
          const target = relative(dirname(p), join(stubsDir, spec.slice('@kit.'.length) + '.ts'))
            .split('\\').join('/');
          return pre + q + (target.startsWith('.') ? target : './' + target) + q;
        }
        if (spec.startsWith('.') && !spec.endsWith('.ts')) {
          return pre + q + spec + '.ts' + q;
        }
        return all;
      },
    );
    writeFileSync(p, src, 'utf8');
  }
}

function buildWorkdir() {
  const base = mkdtempSync(join(tmpdir(), 'hj-selftest-'));
  const files = copySources(base);
  rewriteImports(base, files);
  return base;
}

function fmtItem(it) {
  return `  FAIL: ${it.name} | expected: ${it.expected} | actual: ${it.actual}`;
}

async function main() {
  const argv = process.argv.slice(2);
  if (argv.includes('--list')) {
    for (const g of GROUPS) {
      console.log(g.name);
    }
    return 0;
  }
  const nodeOk = nodeSupportsTransformTypes();
  const alreadyTransformed = process.execArgv.includes('--experimental-transform-types') ||
    process.execArgv.includes('--experimental-strip-types');
  if (!nodeOk && !alreadyTransformed) {
    console.error(`[selftest] 当前 Node ${process.versions.node} 不支持 --experimental-transform-types（需 >= ${MIN_NODE_MAJOR}.${MIN_NODE_MINOR}）。`);
    console.error('[selftest] 请升级 Node，或设置 ALLOW_SELFTEST_SKIP=1 在本地显式跳过（CI 不应跳过）。');
    return 2;
  }
  if (!alreadyTransformed) {
    // 用所需的实验开关重新执行自身（避免调用方忘记加 flag）
    const child = spawnSync(process.execPath, ['--experimental-transform-types', __filename, ...argv], {
      stdio: 'inherit',
      env: process.env,
    });
    return child.status === null ? 1 : child.status;
  }

  const keep = argv.includes('--keep');
  const groupArg = argv.find((a) => a.startsWith('--group='));
  const wanted = groupArg ? new Set(groupArg.slice('--group='.length).split(',').map((s) => s.trim()).filter(Boolean)) : null;

  const workdir = buildWorkdir();
  console.log(`[selftest] 工作目录: ${workdir}${keep ? '' : '（结束自动清理）'}`);
  let total = 0;
  let passed = 0;
  let failed = 0;
  let errored = 0;

  for (const g of GROUPS) {
    if (wanted && !wanted.has(g.name)) {
      continue;
    }
    let items;
    try {
      const modUrl = pathToFileURL(join(workdir, g.file.replace(/\.ets$/, '.ts'))).href;
      const mod = await import(modUrl);
      if (g.fn === 'runHjSelfTest') {
        // HjSelfTest.run(deviceType) 返回 SelfTestReport；这里包一层转成 items 数组
        const SelfTest = await import(pathToFileURL(join(workdir, 'protocol/HjSelfTest.ts')).href);
        const report = SelfTest.HjSelfTest.run(g.arg);
        items = report.items;
      } else {
        const fn = mod[g.fn];
        if (typeof fn !== 'function') {
          throw new Error(`模块未导出函数 ${g.fn}`);
        }
        items = await fn();
      }
      if (!Array.isArray(items)) {
        throw new Error(`${g.fn} 未返回数组`);
      }
    } catch (e) {
      errored++;
      console.log(`[FAIL] ${g.name}: 导入/执行异常`);
      console.log('  ' + ((e && e.stack) ? String(e.stack).split('\n').slice(0, 8).join('\n  ') : String(e)));
      continue;
    }
    const bad = items.filter((it) => !it.pass);
    total += items.length;
    passed += items.length - bad.length;
    failed += bad.length;
    const status = bad.length === 0 ? 'PASS' : 'FAIL';
    console.log(`[${status}] ${g.name}: ${items.length - bad.length}/${items.length} 通过` + (bad.length ? `，${bad.length} 失败` : ''));
    for (const it of bad.slice(0, 20)) {
      console.log(fmtItem(it));
    }
    if (bad.length > 20) {
      console.log(`  ... 其余 ${bad.length - 20} 条失败省略`);
    }
  }

  console.log(`[selftest] 汇总: 通过 ${passed}/${total}，失败 ${failed}，异常组 ${errored}`);
  if (keep) {
    console.log(`[selftest] 保留工作目录: ${workdir}`);
  } else {
    rmSync(workdir, { recursive: true, force: true });
  }
  return (failed > 0 || errored > 0) ? 1 : 0;
}

process.exitCode = await main();
