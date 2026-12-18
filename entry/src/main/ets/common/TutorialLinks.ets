/**
 * 设置教程链接（纯逻辑，无 UI）。
 * 一手基准：Android v1.30.3.3326 `com/handjoy/utman/hjdevice/b.java`
 *   - 域名 `http://bbs.hand-joy.com`（带连字符）；
 *   - id 2 Tmax / 8 Xmax / 9 Nano → tid 1208；id 4 K3 / 7 D3 → 1177；id 10 D4 → 1227；
 *   - 其它已识别型号返回空（UI 提示「该设备暂无设置教程」）；未连接/未知型号由 UI 弹教程设备选择；
 *   - K3 激活引导（GuideActOrConnFragment.java:164）的三条链接：775 / 777 / 755。
 * 原实现沿用旧包 tid 976/979/978 和旧域名 bbs.handjoy.com，全部已失效。
 */
export class TutorialLinks {
  static readonly BBS_ORIGIN: string = 'http://bbs.hand-joy.com';

  /** 旧/新机型广播名 → 教程 tid；0 = 原版无对应教程。 */
  static tidForDeviceName(name: string): number {
    const n: string = name.trim().toUpperCase().replace(/\s+/g, '');
    if (n.length === 0) {
      return 0;
    }
    if (n.startsWith('HJK3') || n.startsWith('HJD3')) {
      return 1177;
    }
    if (n.startsWith('HJTMAX') || n.startsWith('HJXMAX') || n.startsWith('HJNANO') ||
      n.startsWith('HANDJOY-X')) {
      return 1208;
    }
    if (n === 'D4') {
      return 1227;
    }
    return 0;
  }

  /** 教程帖子链接（`extra` 参数与原版 b.java 的 d() 一致）。 */
  static urlForTid(tid: number): string {
    if (tid <= 0) {
      return '';
    }
    return `${TutorialLinks.BBS_ORIGIN}/forum.php?mod=viewthread&tid=${tid}&extra=`;
  }

  static urlForDeviceName(name: string): string {
    return TutorialLinks.urlForTid(TutorialLinks.tidForDeviceName(name));
  }

  /** K3 激活引导的三条帖子链接（GuideActOrConnFragment.java:164）；0 为基础步骤。 */
  static k3ActivationGuideUrl(index: number): string {
    if (index === 1) {
      return `${TutorialLinks.BBS_ORIGIN}/forum.php?mod=viewthread&tid=777&page=1&extra=#pid1388`;
    }
    if (index === 2) {
      return `${TutorialLinks.BBS_ORIGIN}/forum.php?mod=viewthread&tid=755&extra=page%3D1`;
    }
    return `${TutorialLinks.BBS_ORIGIN}/forum.php?mod=viewthread&tid=775&extra=`;
  }

  /** 官方社区论坛版块（原「知识库」入口统一为完整域名）。 */
  static forumUrl(): string {
    return `${TutorialLinks.BBS_ORIGIN}/forum.php?mod=forumdisplay&fid=40`;
  }

  /** 可查看教程的设备选项（原版 DeviceSelectActivity 的教程设备项；只列原版 b.java 有 tid 的型号）。 */
  static deviceOptions(): Array<TutorialDeviceOption> {
    return [
      new TutorialDeviceOption('K3', 1177),
      new TutorialDeviceOption('D3', 1177),
      new TutorialDeviceOption('D4', 1227),
      new TutorialDeviceOption('Tmax', 1208),
      new TutorialDeviceOption('Xmax', 1208),
      new TutorialDeviceOption('Nano', 1208)
    ];
  }
}

export class TutorialDeviceOption {
  label: string = '';
  tid: number = 0;

  constructor(label: string, tid: number) {
    this.label = label;
    this.tid = tid;
  }
}
