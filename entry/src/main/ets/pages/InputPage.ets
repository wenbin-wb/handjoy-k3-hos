/**
 * 输入测试页：键盘按键可视化 + 鼠标按键/位移 + 摇杆/触摸板数值 + 事件流。
 * 用途：无映射注入能力时，仍能证明外设链路正常，并为真机校准提供原始数据。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ConnSnapshot, InputRow } from '../ble/HjSession';
import { YouyanSnapshot } from '../ble/YouyanSession';
import { ActiveDeviceSnapshot, DeviceHub, DeviceListener } from '../common/DeviceHub';
import { HjDeviceFamily } from '../common/DeviceCapability';
import { AppLog } from '../common/AppLog';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { K, HjKeyCode } from '../protocol/HjKeyEvent';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, KeyCap, StatusChip, EmptyTip, AxisItem } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { compactDeviceName, deviceModelImage, rssiImage, rssiLabel, familyLabel } from '../view/DeviceArt';
import { showToast } from '../view/Toast';
import { AppConst } from '../common/AppConst';

/** 键位定义 */
class KeyDef {
  label: string = '';
  code: number = 0;
  wide: boolean = false;

  constructor(label: string, code: number, wide: boolean) {
    this.label = label;
    this.code = code;
    this.wide = wide;
  }
}

class KeyRow {
  keys: Array<KeyDef> = [];
}

/** 轨迹点（画布内坐标，vp）。id 单调递增，用作 ForEach 的稳定键：
 *  历史点是 slice()+shift() 滚动窗口，若键里带坐标/index，每次采样都会让全部键变化、
 *  整片 Circle 被销毁重建（复核 D14）。 */
class TrailPt {
  id: number = 0;
  x: number = 0;
  y: number = 0;

  constructor(id: number, x: number, y: number) {
    this.id = id;
    this.x = x;
    this.y = y;
  }
}

@Component
export struct InputPage {
  @State tier: number = ScreenTier.COMPACT;
  /** 统一“当前设备”快照：按键测试只读 DeviceHub（同时兼容 BLE 与 USB 的 1,1 输入事件） */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  @State snap: ConnSnapshot = new ConnSnapshot();
  /** USB 幽眼连接快照（D4=AOA 259）：按键测试同时认 BLE 与 USB 两条会话 */
  @State youyan: YouyanSnapshot = new YouyanSnapshot();
  @State pressed: Array<number> = [];
  @State mouseText: string = '无';
  @State wheelText: string = '0';
  /** 摇杆数值按 motionId 区分左右（#6/#16）：L(x, y) / R(x, y) */
  @State joyLeftText: string = 'L(0, 0)';
  @State joyRightText: string = 'R(0, 0)';
  @State padText: string = '-';
  /** 鼠标轨迹（对应原版 MouseTestFragment 的 TrajectoryRelativeLayout）：光标位置 + 历史点 */
  @State mouseCursor: TrailPt = new TrailPt(0, 0, 0);
  @State mouseTrail: Array<TrailPt> = [];
  /** 左摇杆轨迹（motionId=1；V2/HY 摇杆帧也归左摇杆） */
  @State joyLeftCursor: TrailPt = new TrailPt(0, 0, 0);
  @State joyLeftTrail: Array<TrailPt> = [];
  /** 右摇杆轨迹（motionId=2，新版 130 帧左右各一路） */
  @State joyRightCursor: TrailPt = new TrailPt(0, 0, 0);
  @State joyRightTrail: Array<TrailPt> = [];
  /** 触摸板轨迹（原版同 Fragment 的第二个 StickTraceView：rocker_or_touch_layout） */
  @State padTrail: Array<TrailPt> = [];
  @State rows: Array<InputRow> = [];
  @State rawVisible: boolean = false;
  @State eventCount: number = 0;
  /** #16 信息分层：操作记录/事件流/原始帧默认收起，按需展开（专业模式自动展开） */
  @State eventOpen: boolean = false;
  /** #74：CONFIG/HID 切换失败时的可见提示（正常为空） */
  @State configHint: string = '';

  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  /** #94：配置模式持有令牌（与 Editor 的令牌一起引用计数） */
  private configModeOwner: string = '';
  private pending: Array<InputRow> = [];
  private flushTimer: number = -1;
  private pressedCodes: Set<number> = new Set<number>();
  /**
   * #146：滚轮没有「按住」语义（每次滚动都是一次性增量事件），要在键位网格里给「滚轮上/下」
   * 做实时高亮只能人为维持一段短暂的高亮窗口；这里记录每个合成键码（`K.KEY_M_WHEEL_UP/DOWN`）
   * 对应的 setTimeout 句柄，到时自动从 `pressedCodes` 移除，连续滚动会不断顺延而不是常亮。
   */
  private wheelFlashTimers: Map<number, number> = new Map<number, number>();
  /** 轨迹采样节流时间戳 */
  private mouseTrailAt: number = 0;
  private joyLeftTrailAt: number = 0;
  private joyRightTrailAt: number = 0;
  /** 轨迹点自增 id（ForEach 稳定键） */
  private trailSeq: number = 0;
  /**
   * #65：高频事件的批处理暂存。输入回调只写普通字段，120ms 的 flush 才写 @State，
   * 避免 100Hz+ 鼠标/摇杆每个事件都触发整页重算；50ms 轨迹采样保持不变。
   */
  private pendingMouseText: string = '';
  private pendingWheelText: string = '';
  private pendingJoyLeftText: string = '';
  private pendingJoyRightText: string = '';
  private pendingPadText: string = '';
  private pendingEventCount: number = 0;
  /** 实时光标坐标的普通字段（每事件累积；到 50ms 采样点才写 @State cursor） */
  private mouseCurX: number = 0;
  private mouseCurY: number = 0;
  private joyLeftCurX: number = 0;
  private joyLeftCurY: number = 0;
  private joyRightCurX: number = 0;
  private joyRightCurY: number = 0;
  /** 触摸板轨迹采样节流时间戳 */
  private padTrailAt: number = 0;
  /** 右摇杆事件是否已出现过（首次出现时写一条日志，便于从 hilog 确认右摇杆链路） */
  private rightJoySeen: boolean = false;
  /** 专业模式是否已自动展开过（避免每次状态回调都强行展开、覆盖用户手动收起） */
  private devAutoExpanded: boolean = false;
  private static readonly LAYOUT: Array<KeyRow> = InputPage.buildLayout();
  /** 键帽 38vp + 下间距 5vp 再留 5vp 余量，避免横向 Scroll 在纵向布局里抢占高度。 */
  private static readonly KEY_ROW_HEIGHT_VP: number = 48;
  /** 轨迹最多保留的点数（原版轨迹层同样是有限的短期历史） */
  private static readonly TRAIL_MAX: number = 80;
  /**
   * 鼠标测试区尺寸（vp）：矩形轨迹区。
   * 宽度取 280 而非 300：紧凑屏（360vp）下卡片内容宽 = 360 − 16×2 页边距 − 16×2 卡片内边距
   * = 296vp，300 会溢出卡片（复核 D11）；280 在 320vp 机型上也不溢出。
   */
  private static readonly MOUSE_W: number = 280;
  private static readonly MOUSE_H: number = 140;
  /** 摇杆测试区半径（vp）：圆形轨迹区 */
  private static readonly JOY_R: number = 70;
  /**
   * 摇杆输入量程：±127。原注释写 ±100 与两侧事实都不符：
   * 解析侧 V2 是 s8（±128）、HY 是 (u16-512)/4（≈±128）；安卓 StickTraceView 的满量程
   * `o = HjKeyEvent.KMC_LIFT_ANGLE_BRACKES = 127`（StickTraceView.java:70、HjKeyEvent.java:137）。
   * 用 100 做分母会把 100~127 段全部钉在外圈、丢失满量程区分度（复核 D12）。
   */
  private static readonly JOY_RANGE: number = 127;
  /**
   * 轨迹采样间隔（毫秒）。鼠标/摇杆事件可达 100Hz+，逐事件重建 ForEach 会明显掉帧；
   * 按 50ms（20Hz）采样足够看清轨迹走向，又不卡。#65：实时点（cursor）也并入同一采样帧
   * （每事件仍累积普通字段坐标，只是不再逐事件写 @State），比逐事件写状态更省。
   */
  private static readonly TRAIL_SAMPLE_MS: number = 50;
  /**
   * #146：「滚轮上/下」高亮块的瞬时点亮时长（毫秒）。滚轮没有持续按住的物理状态，
   * 180ms 足够玩家肉眼确认「滚了一下」，又不会因为连续滚动而看起来像常亮。
   */
  private static readonly WHEEL_FLASH_MS: number = 180;

  async aboutToAppear(): Promise<void> {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.hub.init();
    this.configModeOwner = this.hub.newConfigModeOwner('input');
    this.hubSnap = this.hub.snapshot();
    this.snap = this.hubSnap.ble;
    this.youyan = this.hubSnap.usb;
    const recent: Array<InputRow> = this.hub.recentInputs();
    this.rows = recent.slice(-200).reverse();
    this.eventCount = recent.length;
    this.listener.onState = (s: ActiveDeviceSnapshot): void => {
      // #116：只有引用变化才写 @State（避免状态广播整页重算）；输入帧已不再触发 emitState
      if (s !== this.hubSnap) {
        this.hubSnap = s;
      }
      if (s.ble !== this.snap) {
        this.snap = s.ble;
      }
      if (s.usb !== this.youyan) {
        this.youyan = s.usb;
      }
      this.applyDeveloperMode(s.ble);
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      this.onInputEvent(ev);
    };
    this.listener.onInputRow = (row: InputRow): void => {
      this.pending.push(row);
      this.pendingEventCount++;
      this.scheduleFlush();
    };
    this.hub.addListener(this.listener);
    this.applyDeveloperMode(this.hubSnap.ble);
    // #129①：无设备时也能用演示数据验证解析链路 → 默认展开事件卡（演示按钮在其中）
    if (!this.hubSnap.connected) {
      this.eventOpen = true;
    }
    // 设备测试要切配置模式：BLE → connectType=1；USB → ReportMode(1)。
    // #74：先注册监听再 await 返回值，避免等待回调期间漏收事件；失败给出可见提示而不打成功日志。
    if (this.hubSnap.connected) {
      const ok: boolean = await this.hub.acquireConfigMode(this.configModeOwner);
      if (ok) {
        AppLog.info('xy', '进入设备测试：当前设备切换为配置模式（临时，不覆盖偏好）');
      } else {
        this.configHint = '切换失败：设备可能仍在普通模式，按键可能收不到；请回首页重新连接后重试';
        AppLog.warn('xy', '进入设备测试：设备切换为配置模式失败');
        showToast(this.getUIContext(), this.configHint, AppConst.TOAST_DEFAULT_MS);
      }
    }
  }

  async aboutToDisappear(): Promise<void> {
    this.hub.removeListener(this.listener);
    if (this.flushTimer !== -1) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    // #146：清掉滚轮高亮的残留定时器，避免页面销毁后 setTimeout 回调仍去写已销毁组件的 @State。
    this.wheelFlashTimers.forEach((timer: number): void => {
      clearTimeout(timer);
    });
    this.wheelFlashTimers.clear();
    // #14/#94：释放本页的配置模式令牌（引用计数归零才恢复 HID / ReportMode(0)）。
    // EditorPage 在栈里仍持有令牌时，这里不会下发 HID(0) 把编辑器里的外设切回普通模式。
    const wasConnected: boolean = this.hubSnap.connected;
    // #44：临时恢复，persist=false，不覆盖用户持久化偏好
    const ok: boolean = await this.hub.releaseConfigMode(this.configModeOwner);
    if (wasConnected) {
      if (ok) {
        if (this.hub.configModeStillRequired()) {
          AppLog.info('xy', '退出设备测试：上层页面仍持有配置模式令牌，保持配置模式（不下发 HID）');
        } else {
          AppLog.info('xy', '退出设备测试：设备恢复普通模式（临时，不覆盖偏好）');
        }
      } else {
        AppLog.warn('xy', '退出设备测试：设备恢复普通模式失败');
        try {
          showToast(this.getUIContext(), '恢复普通模式失败：请回首页重新连接设备，避免游戏里键鼠无响应', AppConst.TOAST_DEFAULT_MS);
        } catch (e) {
          AppLog.warn('ui', '退出设备测试：HID 恢复失败提示无法显示', e);
        }
      }
    }
  }

  /** #65：120ms 批处理统一入口（事件行 + 文本 + 计数），高频事件不直接写 @State */
  private scheduleFlush(): void {
    if (this.flushTimer === -1) {
      this.flushTimer = setTimeout(() => {
        this.flush();
      }, 120);
    }
  }

  /**
   * 专业模式（#16）：开启后自动展开「操作记录/事件流/原始帧」并显示原始帧；
   * 普通模式保持默认收起（用户手动展开后即使切回普通模式也不再强行收起）。
   */
  private applyDeveloperMode(s: ConnSnapshot): void {
    if (s.developerMode) {
      if (!this.devAutoExpanded) {
        this.devAutoExpanded = true;
        this.eventOpen = true;
        this.rawVisible = true;
      }
    } else {
      this.devAutoExpanded = false;
    }
  }

  private flush(): void {
    this.flushTimer = -1;
    if (this.pending.length > 0) {
      const merged: Array<InputRow> = this.pending.slice().reverse().concat(this.rows);
      this.rows = merged.length > 200 ? merged.slice(0, 200) : merged;
      this.pending = [];
    }
    if (this.pendingEventCount > 0) {
      this.eventCount += this.pendingEventCount;
      this.pendingEventCount = 0;
    }
    // 只在值真的变化时才写 @State（连续相同数值不触发重算）
    if (this.pendingMouseText.length > 0 && this.pendingMouseText !== this.mouseText) {
      this.mouseText = this.pendingMouseText;
      this.pendingMouseText = '';
    }
    if (this.pendingWheelText.length > 0 && this.pendingWheelText !== this.wheelText) {
      this.wheelText = this.pendingWheelText;
      this.pendingWheelText = '';
    }
    if (this.pendingJoyLeftText.length > 0 && this.pendingJoyLeftText !== this.joyLeftText) {
      this.joyLeftText = this.pendingJoyLeftText;
      this.pendingJoyLeftText = '';
    }
    if (this.pendingJoyRightText.length > 0 && this.pendingJoyRightText !== this.joyRightText) {
      this.joyRightText = this.pendingJoyRightText;
      this.pendingJoyRightText = '';
    }
    if (this.pendingPadText.length > 0 && this.pendingPadText !== this.padText) {
      this.padText = this.pendingPadText;
      this.pendingPadText = '';
    }
  }

  /** 处理输入事件（用于按键高亮与数值展示） */
  private onInputEvent(ev: HjInputEvent): void {
    // 数值/计数只暂存，120ms 后统一写 @State（#65）
    this.scheduleFlush();
    if (ev.kind === HjEventKind.KEY) {
      if (ev.action === 1) {
        this.pressedCodes.add(ev.code);
        if (ev.code === K.KEY_M_LEFT || ev.code === K.KEY_M_RIGHT || ev.code === K.KEY_M_MIDDLE) {
          this.pendingMouseText = this.mouseSummary();
        }
      } else {
        this.pressedCodes.delete(ev.code);
      }
      // 按键高亮要即时反馈，但只在按下集合真的变化时写 @State（重复事件不触发整页重算）
      this.setPressedChanged(Array.from(this.pressedCodes));
    } else if (ev.kind === HjEventKind.MOUSE_MOVE) {
      this.pendingMouseText = `dx=${ev.x} dy=${ev.y}`;
      this.pushMouseTrail(ev.x, ev.y);
    } else if (ev.kind === HjEventKind.MOUSE_WHEEL) {
      this.pendingWheelText = `${ev.wheel}`;
      // #146：滚轮没有「按下/松开」两态，借用按键高亮网格做瞬时闪烁，方便确认映射触发。
      if (ev.wheel > 0) {
        this.flashCode(K.KEY_M_WHEEL_UP);
      } else if (ev.wheel < 0) {
        this.flashCode(K.KEY_M_WHEEL_DOWN);
      }
    } else if (ev.kind === HjEventKind.JOYSTICK) {
      // #6：新版固件 130 帧左右摇杆各发一路（motionId 1=左 2=右）；V2/HY 摇杆帧恒为左（motionId=1）。
      // 旧事件缺字段（motionId=0）按左处理，保持兼容。
      if (ev.motionId === 2) {
        this.pendingJoyRightText = `R(${ev.x}, ${ev.y})`;
        this.pushJoyTrail(ev.x, ev.y, true);
        if (!this.rightJoySeen) {
          this.rightJoySeen = true;
          AppLog.info('input', `收到右摇杆事件（motionId=2）：R(${ev.x}, ${ev.y})`);
        }
      } else {
        this.pendingJoyLeftText = `L(${ev.x}, ${ev.y})`;
        this.pushJoyTrail(ev.x, ev.y, false);
      }
    } else if (ev.kind === HjEventKind.PAD_ABS) {
      this.pendingPadText = `${ev.x.toFixed(2)}, ${ev.y.toFixed(2)}`;
      // 触摸板是归一化坐标（约 -1..1），映射到与摇杆同样的圆内
      this.pushPadTrail(ev.x * InputPage.JOY_RANGE, ev.y * InputPage.JOY_RANGE);
    }
  }

  /** 仅按下集合变化时替换 @State 数组（避免每事件整页重算） */
  private setPressedChanged(next: Array<number>): void {
    if (next.length === this.pressed.length) {
      let same: boolean = true;
      for (let i = 0; i < next.length; i++) {
        if (next[i] !== this.pressed[i]) {
          same = false;
          break;
        }
      }
      if (same) {
        return;
      }
    }
    this.pressed = next;
  }

  /**
   * #146：把一个合成键码（目前只用于 `K.KEY_M_WHEEL_UP` / `K.KEY_M_WHEEL_DOWN`）短暂加入
   * `pressedCodes` 再自动移除，复用同一套按键高亮渲染路径。连续滚动会不断顺延已有定时器，
   * 不会叠加出多个定时器各自把它删早。
   */
  private flashCode(code: number): void {
    this.pressedCodes.add(code);
    this.setPressedChanged(Array.from(this.pressedCodes));
    const existing: number | undefined = this.wheelFlashTimers.get(code);
    if (existing !== undefined) {
      clearTimeout(existing);
    }
    const timer: number = setTimeout(() => {
      this.pressedCodes.delete(code);
      this.setPressedChanged(Array.from(this.pressedCodes));
      this.wheelFlashTimers.delete(code);
    }, InputPage.WHEEL_FLASH_MS);
    this.wheelFlashTimers.set(code, timer);
  }

  /** 触摸板轨迹（原版 RockerAndTouchTestFragment 第二个 StickTraceView，走 b()） */
  private pushPadTrail(x: number, y: number): void {
    const scale: number = InputPage.JOY_R / InputPage.JOY_RANGE;
    const nx: number = Math.max(-InputPage.JOY_R, Math.min(InputPage.JOY_R, x * scale));
    const ny: number = Math.max(-InputPage.JOY_R, Math.min(InputPage.JOY_R, y * scale));
    const now: number = Date.now();
    if (now - this.padTrailAt < InputPage.TRAIL_SAMPLE_MS) {
      return;
    }
    this.padTrailAt = now;
    const next: Array<TrailPt> = this.padTrail.slice();
    next.push(new TrailPt(++this.trailSeq, nx, ny));
    while (next.length > InputPage.TRAIL_MAX) {
      next.shift();
    }
    this.padTrail = next;
  }

  /** 是否鼠标轨迹的最后一个点（按 id 比较，避免依赖 index） */
  private isLastMouse(pt: TrailPt): boolean {
    const n: number = this.mouseTrail.length;
    return n > 0 && this.mouseTrail[n - 1].id === pt.id;
  }

  /** 是否左摇杆轨迹的最后一个点 */
  private isLastJoyLeft(pt: TrailPt): boolean {
    const n: number = this.joyLeftTrail.length;
    return n > 0 && this.joyLeftTrail[n - 1].id === pt.id;
  }

  /** 是否右摇杆轨迹的最后一个点 */
  private isLastJoyRight(pt: TrailPt): boolean {
    const n: number = this.joyRightTrail.length;
    return n > 0 && this.joyRightTrail[n - 1].id === pt.id;
  }

  /** 鼠标轨迹：把相对位移累积成区域内的绝对光标位置（对应原版 MouseTestFragment 的光标移动） */
  private pushMouseTrail(dx: number, dy: number): void {
    // 收到「半宽 − 半径」以内：否则满量程时高亮点（8vp）会被 .clip 裁掉一半（复核 D11）
    const halfW: number = InputPage.MOUSE_W / 2 - 4;
    const halfH: number = InputPage.MOUSE_H / 2 - 4;
    const nx: number = Math.max(-halfW, Math.min(halfW, this.mouseCurX + dx));
    const ny: number = Math.max(-halfH, Math.min(halfH, this.mouseCurY + dy));
    this.mouseCurX = nx;
    this.mouseCurY = ny;
    const now: number = Date.now();
    if (now - this.mouseTrailAt < InputPage.TRAIL_SAMPLE_MS) {
      return;
    }
    this.mouseTrailAt = now;
    // #65：实时点并入 50ms 采样帧，不再每个事件新建 TrailPt/写 @State
    const pt: TrailPt = new TrailPt(++this.trailSeq, nx, ny);
    this.mouseCursor = pt;
    const next: Array<TrailPt> = this.mouseTrail.slice();
    next.push(pt);
    while (next.length > InputPage.TRAIL_MAX) {
      next.shift();
    }
    this.mouseTrail = next;
  }

  /**
   * 摇杆轨迹：把 ±JOY_RANGE 的轴值映射到圆形区域内（对应原版 StickTraceView）。
   * @param right true=右摇杆（motionId=2），false=左摇杆（motionId=1 / 缺省）
   */
  private pushJoyTrail(x: number, y: number, right: boolean): void {
    const scale: number = InputPage.JOY_R / InputPage.JOY_RANGE;
    const nx: number = Math.max(-InputPage.JOY_R, Math.min(InputPage.JOY_R, x * scale));
    const ny: number = Math.max(-InputPage.JOY_R, Math.min(InputPage.JOY_R, y * scale));
    const now: number = Date.now();
    if (right) {
      this.joyRightCurX = nx;
      this.joyRightCurY = ny;
      if (now - this.joyRightTrailAt < InputPage.TRAIL_SAMPLE_MS) {
        return;
      }
      this.joyRightTrailAt = now;
      const ptR: TrailPt = new TrailPt(++this.trailSeq, nx, ny);
      this.joyRightCursor = ptR;
      const nextRight: Array<TrailPt> = this.joyRightTrail.slice();
      nextRight.push(ptR);
      while (nextRight.length > InputPage.TRAIL_MAX) {
        nextRight.shift();
      }
      this.joyRightTrail = nextRight;
      return;
    }
    this.joyLeftCurX = nx;
    this.joyLeftCurY = ny;
    if (now - this.joyLeftTrailAt < InputPage.TRAIL_SAMPLE_MS) {
      return;
    }
    this.joyLeftTrailAt = now;
    const ptL: TrailPt = new TrailPt(++this.trailSeq, nx, ny);
    this.joyLeftCursor = ptL;
    const nextLeft: Array<TrailPt> = this.joyLeftTrail.slice();
    nextLeft.push(ptL);
    while (nextLeft.length > InputPage.TRAIL_MAX) {
      nextLeft.shift();
    }
    this.joyLeftTrail = nextLeft;
  }

  private mouseSummary(): string {
    const list: Array<string> = [];
    if (this.pressedCodes.has(K.KEY_M_LEFT)) {
      list.push('左');
    }
    if (this.pressedCodes.has(K.KEY_M_RIGHT)) {
      list.push('右');
    }
    if (this.pressedCodes.has(K.KEY_M_MIDDLE)) {
      list.push('中');
    }
    return list.length === 0 ? '无' : list.join('+');
  }

  /** USB 幽眼当前是否已连接（D4 等）：按键测试同时认 BLE 与 USB 两条会话。 */
  private usbActive(): boolean {
    return this.hubSnap.isUsb();
  }

  private isConnected(): boolean {
    return this.hubSnap.connected;
  }

  private activeName(): string {
    return this.hubSnap.connected ? this.hubSnap.name : '';
  }

  private activeType(): number {
    return this.hubSnap.type;
  }

  private supportsPad(): boolean {
    return this.hubSnap.capability.supportsPad;
  }

  /** 原版设备测试按型号选 Fragment：2/4/8 走手柄+摇杆布局，其余按 K3 键鼠布局；D4(259) 走键鼠。 */
  private isGamepadLayout(): boolean {
    return HjDeviceFamily.isGamepad(this.hubSnap.type);
  }

  private isKeyboardLayout(): boolean {
    return !this.isGamepadLayout();
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.deviceHeader()
        this.statusBar()
        if (this.isGamepadLayout()) {
          this.gamepadKeyCard()
        } else {
          this.keyboardCard()
        }
        this.axisCard()
        this.trailCard()
        this.eventCard()
      }
    }
    .title($r('app.string.nav_input'))
    .backgroundColor($r('app.color.bg_page'))
    .onShown(() => {
      // #94（复核 P4）：首页轮询在子页面暂停 → 每次显示补一次 USB 配件检测
      this.hub.refreshUsbAccessory();
      this.hubSnap = this.hub.snapshot();
      this.snap = this.hubSnap.ble;
      this.youyan = this.hubSnap.usb;
      this.applyDeveloperMode(this.snap);
      // #14/#94：每次显示幂等 acquire 令牌（返回本页/回前台时由 HjSession 按标记恢复 CONFIG）
      this.hub.acquireConfigMode(this.configModeOwner);
    })
  }

  /** 设备页头：用原版产品图区分当前型号，同时写明本页按哪套测试布局显示。 */
  @Builder
  deviceHeader(): void {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Image(deviceModelImage(this.activeType(),
          this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : this.hubSnap.name))
          .width(66)
          .height(44)
          .objectFit(ImageFit.Contain)
          .draggable(false)
      }
      .width(82)
      .height(56)
      .backgroundColor($r('app.color.device_plate'))
      .borderRadius(12)
      .clip(true)

      Column({ space: 3 }) {
        Text(this.activeName().length > 0 ? compactDeviceName(this.activeName()) : '未连接设备')
          .fontSize($r('app.float.font_card_title'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.hubSnap.isUsb()
          ? `USB 直连 · ${this.isGamepadLayout() ? '手柄测试布局 · 按键 + 摇杆 / 触摸板' : '键鼠测试布局 · 键盘 + 鼠标'}`
          : (this.hubSnap.ble.capability.recognized
            ? `${familyLabel(this.hubSnap.type)}测试布局 · ${this.isGamepadLayout() ? '按键 + 摇杆 / 触摸板' : '键盘 + 鼠标'}`
            : '未识别型号，默认按 K3 键鼠布局显示'))
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.hubSnap.isBle() && this.hubSnap.rssi !== 0) {
        Image(rssiImage(this.hubSnap.rssi))
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .accessibilityText(rssiLabel(this.hubSnap.rssi))
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 2, right: 2, bottom: 2 })
  }

  @Builder
  statusBar(): void {
    Row({ space: 8 }) {
      StatusChip({ text: this.isConnected() ? '已连接' : '未连接', kind: this.isConnected() ? 1 : 3 })
      Text(this.configHint.length > 0
        ? this.configHint
        : (this.isConnected()
          ? (this.isGamepadLayout() ? '按下手柄按键或移动摇杆，下面会更新' : '按一下键盘或移动鼠标，下面会更新')
          : '请先回首页连接设备'))
        .fontSize($r('app.float.font_caption'))
        .fontColor(this.configHint.length > 0 ? $r('app.color.warning') : $r('app.color.text_tertiary'))
        .layoutWeight(1)
      Text(`事件 ${this.eventCount}`)
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
  }

  @Builder
  keyboardCard(): void {
    SectionCard({ title: '键盘', subtitle: `${this.pressed.length} 键按下` }) {
      Column({ space: 6 }) {
        ForEach(InputPage.LAYOUT, (row: KeyRow, ri: number) => {
          Scroll() {
            Row() {
              ForEach(row.keys, (k: KeyDef) => {
                Column() {
                  KeyCap(k.label, this.pressed.indexOf(k.code) >= 0, k.wide)
                }
                .margin({ right: 5, bottom: 5 })
                // 键函数带按下状态：否则 @Builder 按值传参不刷新，按键按下不会亮
              }, (k: KeyDef) => `${ri}-${k.code}-${k.label}-${this.pressed.indexOf(k.code) >= 0}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .height(InputPage.KEY_ROW_HEIGHT_VP)
          .width('100%')
        }, (row: KeyRow, ri: number) => `row-${ri}`)

        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize($r('app.float.font_card_title'))
            .fontColor([$r('app.color.text_tertiary')])
          Text('左右滑动看完整键盘。按键不亮，说明键盘处于「普通蓝牙键盘」模式，收不到按键数据。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ top: 4 })
      }
      .width('100%')
    }
  }

  @Builder
  gamepadKeyCard(): void {
    SectionCard({ title: '按键', subtitle: `${this.pressed.length} 个按下` }) {
      Column({ space: 10 }) {
        if (this.pressed.length === 0) {
          Text('按下手柄上的按键，这里会显示键名。')
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .padding({ left: 14, right: 14, top: 14, bottom: 14 })
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
        } else {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.pressed, (code: number) => {
              Text(HjKeyCode.nameOf(code))
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .margin({ right: 8, bottom: 8 })
                .backgroundColor($r('app.color.brand'))
                .borderRadius($r('app.float.radius_chip'))
            }, (code: number) => `gp-${code}`)
          }
          .width('100%')
        }
        Text(this.snap.developerMode
          ? '对应原版 HjDevKeyTestFragment：手柄按键触发 key 事件，按下/松开会更新这里。'
          : '长按或同时按多个键，会显示当前仍按下的键。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  axisCard(): void {
    SectionCard({
      title: this.isGamepadLayout() ? '摇杆 / 触摸板'
        : (this.supportsPad() ? '鼠标 / 触摸板' : '鼠标')
    }) {
      Column({ space: 8 }) {
        if (this.isGamepadLayout()) {
          Row({ space: 8 }) {
            AxisItem({ label: '左摇杆（L）', value: this.joyLeftText })
            AxisItem({ label: '右摇杆（R）', value: this.joyRightText })
          }
          .width('100%')
          Row({ space: 8 }) {
            AxisItem({ label: '触摸板', value: this.padText })
          }
          .width('100%')
        } else {
          Row({ space: 8 }) {
            AxisItem({ label: '鼠标按键', value: this.mouseText })
            AxisItem({ label: '滚轮', value: this.wheelText })
          }
          .width('100%')
          if (this.supportsPad()) {
            Row({ space: 8 }) {
              AxisItem({ label: '触摸板', value: this.padText })
            }
            .width('100%')
          }
        }
        if (this.snap.developerMode) {
          Text(this.isGamepadLayout()
            ? '摇杆按事件 motionId 区分左右（1=左，2=右）；V2/HY 摇杆帧固定为左摇杆。'
            : '鼠标按键、滚轮与触摸板来自设备上报的鼠标/触摸板事件。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .width('100%')
        } else {
          Text(this.isGamepadLayout()
            ? '移动左 / 右摇杆或触摸板，看数值和轨迹有没有变化。'
            : '移动鼠标或滚轮，看数值和轨迹有没有变化。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  /**
   * 轨迹可视化（对应原版两个测试 Fragment）：
   *   鼠标 → MouseTestFragment（TrajectoryRelativeLayout，光标移动留下轨迹）
   *   摇杆 → RockerAndTouchTestFragment（StickTraceView，轴值轨迹 + clear_rocker_data 清除）
   * 数值只能看瞬时值，轨迹才能看出连续移动是否顺滑、方向是否正确。
   */
  @Builder
  trailCard(): void {
    SectionCard({
      title: this.isGamepadLayout() ? '摇杆与触摸板' : '鼠标轨迹',
      subtitle: this.isGamepadLayout() ? '移动摇杆或触摸板' : '移动鼠标看轨迹'
    }) {
      Column({ space: 10 }) {
        if (this.isKeyboardLayout()) {
        // ---- 鼠标轨迹区 ----
        Column({ space: 4 }) {
          Row() {
            Text('鼠标')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text('清除')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.mouseTrail = [];
                this.mouseCursor = new TrailPt(++this.trailSeq, 0, 0);
                this.mouseTrailAt = 0;
                this.mouseCurX = 0;
                this.mouseCurY = 0;
              })
              .accessibilityText('清除鼠标轨迹')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          // 轨迹层：ForEach 画历史点（读 @State 数组，变化即重绘）
          Stack({ alignContent: Alignment.Center }) {
            ForEach(this.mouseTrail, (pt: TrailPt) => {
              Circle()
                .width(this.isLastMouse(pt) ? 8 : 4)
                .height(this.isLastMouse(pt) ? 8 : 4)
                .fill(this.isLastMouse(pt) ? $r('app.color.brand') : $r('app.color.text_tertiary'))
                .opacity(this.isLastMouse(pt) ? 1 : 0.35)
                .position({
                  x: InputPage.MOUSE_W / 2 + pt.x - (this.isLastMouse(pt) ? 4 : 2),
                  y: InputPage.MOUSE_H / 2 + pt.y - (this.isLastMouse(pt) ? 4 : 2)
                })
            }, (pt: TrailPt) => `m-${pt.id}`)
            // 跟手当前点：mouseCursor 与轨迹末点同一对象（#65：并入 50ms 采样帧，最多滞后一帧）
            Circle()
              .width(10)
              .height(10)
              .fill($r('app.color.brand'))
              .opacity(0.9)
              .position({
                x: InputPage.MOUSE_W / 2 + this.mouseCursor.x - 5,
                y: InputPage.MOUSE_H / 2 + this.mouseCursor.y - 5
              })
            // 十字准线（便于判断方向）
            Column()
              .width(1)
              .height(InputPage.MOUSE_H)
              .backgroundColor($r('app.color.divider'))
            Row()
              .height(1)
              .width(InputPage.MOUSE_W)
              .backgroundColor($r('app.color.divider'))
          }
          .width(InputPage.MOUSE_W)
          .height(InputPage.MOUSE_H)
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_chip'))
          .clip(true)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        }

        if (this.isGamepadLayout()) {
        // ---- 左摇杆轨迹区（motionId=1；V2/HY 摇杆帧也归左摇杆）----
        Column({ space: 4 }) {
          Row() {
            Text('左摇杆（L）')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text('清除')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.joyLeftTrail = [];
                this.joyLeftCursor = new TrailPt(++this.trailSeq, 0, 0);
                this.joyLeftTrailAt = 0;
                this.joyLeftCurX = 0;
                this.joyLeftCurY = 0;
              })
              .accessibilityText('清除左摇杆轨迹')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          Stack({ alignContent: Alignment.Center }) {
            // 外圈 + 十字
            Circle()
              .width(InputPage.JOY_R * 2)
              .height(InputPage.JOY_R * 2)
              .fill($r('app.color.bg_card_alt'))
              .stroke($r('app.color.divider'))
              .strokeWidth(1)
            Column()
              .width(1)
              .height(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            Row()
              .height(1)
              .width(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            // 跟手当前点（同上：#65 并入 50ms 采样帧）
            Circle()
              .width(12)
              .height(12)
              .fill($r('app.color.brand'))
              .opacity(0.9)
              .position({
                x: InputPage.JOY_R + this.joyLeftCursor.x - 6,
                y: InputPage.JOY_R + this.joyLeftCursor.y - 6
              })
            // 轨迹点
            ForEach(this.joyLeftTrail, (pt: TrailPt) => {
              Circle()
                .width(this.isLastJoyLeft(pt) ? 12 : 4)
                .height(this.isLastJoyLeft(pt) ? 12 : 4)
                .fill(this.isLastJoyLeft(pt) ? $r('app.color.brand') : $r('app.color.text_tertiary'))
                .opacity(this.isLastJoyLeft(pt) ? 1 : 0.35)
                .position({
                  x: InputPage.JOY_R + pt.x - (this.isLastJoyLeft(pt) ? 6 : 2),
                  y: InputPage.JOY_R + pt.y - (this.isLastJoyLeft(pt) ? 6 : 2)
                })
            }, (pt: TrailPt) => `jl-${pt.id}`)
          }
          .width(InputPage.JOY_R * 2)
          .height(InputPage.JOY_R * 2)
          .clip(true)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ---- 右摇杆轨迹区（motionId=2，新版 130 帧右摇杆一路）----
        Column({ space: 4 }) {
          Row() {
            Text('右摇杆（R）')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text('清除')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.joyRightTrail = [];
                this.joyRightCursor = new TrailPt(++this.trailSeq, 0, 0);
                this.joyRightTrailAt = 0;
                this.joyRightCurX = 0;
                this.joyRightCurY = 0;
              })
              .accessibilityText('清除右摇杆轨迹')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          Stack({ alignContent: Alignment.Center }) {
            Circle()
              .width(InputPage.JOY_R * 2)
              .height(InputPage.JOY_R * 2)
              .fill($r('app.color.bg_card_alt'))
              .stroke($r('app.color.divider'))
              .strokeWidth(1)
            Column()
              .width(1)
              .height(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            Row()
              .height(1)
              .width(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            Circle()
              .width(12)
              .height(12)
              .fill($r('app.color.brand'))
              .opacity(0.9)
              .position({
                x: InputPage.JOY_R + this.joyRightCursor.x - 6,
                y: InputPage.JOY_R + this.joyRightCursor.y - 6
              })
            ForEach(this.joyRightTrail, (pt: TrailPt) => {
              Circle()
                .width(this.isLastJoyRight(pt) ? 12 : 4)
                .height(this.isLastJoyRight(pt) ? 12 : 4)
                .fill(this.isLastJoyRight(pt) ? $r('app.color.brand') : $r('app.color.text_tertiary'))
                .opacity(this.isLastJoyRight(pt) ? 1 : 0.35)
                .position({
                  x: InputPage.JOY_R + pt.x - (this.isLastJoyRight(pt) ? 6 : 2),
                  y: InputPage.JOY_R + pt.y - (this.isLastJoyRight(pt) ? 6 : 2)
                })
            }, (pt: TrailPt) => `jr-${pt.id}`)
          }
          .width(InputPage.JOY_R * 2)
          .height(InputPage.JOY_R * 2)
          .clip(true)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // ---- 触摸板轨迹区（原版 RockerAndTouchTestFragment 的第二个 StickTraceView）----
        Column({ space: 4 }) {
          Row() {
            Text('触摸板')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text('清除')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.padTrail = [];
                this.padTrailAt = 0;
              })
              .accessibilityText('清除触摸板轨迹')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          Stack({ alignContent: Alignment.Center }) {
            Circle()
              .width(InputPage.JOY_R * 2)
              .height(InputPage.JOY_R * 2)
              .fill($r('app.color.bg_card_alt'))
              .stroke($r('app.color.divider'))
              .strokeWidth(1)
            Column()
              .width(1)
              .height(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            Row()
              .height(1)
              .width(InputPage.JOY_R * 2)
              .backgroundColor($r('app.color.divider'))
            ForEach(this.padTrail, (pt: TrailPt) => {
              Circle()
                .width(this.isLastPad(pt) ? 12 : 4)
                .height(this.isLastPad(pt) ? 12 : 4)
                .fill(this.isLastPad(pt) ? $r('app.color.brand') : $r('app.color.text_tertiary'))
                .opacity(this.isLastPad(pt) ? 1 : 0.35)
                .position({
                  x: InputPage.JOY_R + pt.x - (this.isLastPad(pt) ? 6 : 2),
                  y: InputPage.JOY_R + pt.y - (this.isLastPad(pt) ? 6 : 2)
                })
            }, (pt: TrailPt) => `p-${pt.id}`)
          }
          .width(InputPage.JOY_R * 2)
          .height(InputPage.JOY_R * 2)
          .clip(true)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
    }
  }

  /** 是否触摸板轨迹的最后一个点 */
  private isLastPad(pt: TrailPt): boolean {
    const n: number = this.padTrail.length;
    return n > 0 && this.padTrail[n - 1].id === pt.id;
  }

  /**
   * 信息分层（#16）：默认只展示键盘高亮 + 鼠标/摇杆/触摸板数值与轨迹；
   * 「操作记录 / 事件流 / 原始帧」收进折叠区（默认收起）。
   * 展开后「显示原始数据 / 复制 / 演示数据 / 清空」全部可用；专业模式首次进入自动展开并显示原始帧。
   */
  @Builder
  eventCard(): void {
    SectionCard({
      title: this.snap.developerMode ? '操作记录 / 事件流 / 原始帧' : '操作记录（排查用）',
      subtitle: `${this.eventCount} 条`
    }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(this.eventOpen ? '收起' : '展开')
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
            .focusable(true)
            .tabIndex(0)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .accessibilityText(this.eventOpen ? '收起操作记录与原始帧' : '展开操作记录与原始帧')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick(() => {
              this.eventOpen = !this.eventOpen;
            })
          Text(this.eventOpen
            ? (this.snap.developerMode ? '专业模式：原始帧已自动展开' : '最近 200 条；原始帧可按需显示')
            : '默认收起；排查按键/摇杆/原始帧时再展开')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .layoutWeight(1)
        }
        .width('100%')

        if (this.eventOpen) {
          Row({ space: 10 }) {
            Text(this.rawVisible ? '隐藏原始数据' : '显示原始数据')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .accessibilityText(this.rawVisible ? '隐藏原始数据' : '显示原始数据')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                this.rawVisible = !this.rawVisible;
              })
            Blank()
            Text('复制')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .accessibilityText('复制事件流到剪贴板')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                this.copyEvents();
              })
            Text('演示数据')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                const n: number = this.hub.runDemo();
                if (n < 0) {
                  showToast(this.getUIContext(), '演示数据回放失败：没有可用的演示帧', AppConst.TOAST_DEFAULT_MS);
                } else if (this.hubSnap.isUsb()) {
                  showToast(this.getUIContext(), `已回放 ${n} 个蓝牙键盘演示帧（仅演示解析，不会发送到 USB 设备）`,
                    AppConst.TOAST_DEFAULT_MS);
                } else if (!this.hubSnap.connected) {
                  showToast(this.getUIContext(), `已回放 ${n} 个演示帧（未连接设备，仅演示解析链路）`,
                    AppConst.TOAST_DEFAULT_MS);
                } else {
                  showToast(this.getUIContext(), `已回放 ${n} 个演示帧（无需硬件）`, AppConst.TOAST_DEFAULT_MS);
                }
              })
              .accessibilityText('回放演示数据')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
            Text('清空')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .padding({ left: 8, right: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .accessibilityText('清空事件流')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                this.rows = [];
                this.pending = [];
                this.pendingEventCount = 0;
                this.eventCount = 0;
                this.hub.clearInputs();
              })
          }
          .width('100%')

          if (this.rows.length === 0) {
            EmptyTip('还没有记录；连上键盘后按一下就会出现在这里')
          } else {
            List({ space: 2 }) {
              ForEach(this.visibleRows(), (row: InputRow) => {
                ListItem() {
                  Row({ space: 8 }) {
                    Text(InputPage.timeText(row.ts))
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.text_tertiary'))
                      .fontFamily('monospace')
                    Text(row.text)
                      .fontSize($r('app.float.font_caption'))
                      .fontColor(this.rowColor(row.kind))
                      .layoutWeight(1)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .width('100%')
                  .padding({ top: 3, bottom: 3 })
                }
              }, (row: InputRow) => row.id > 0 ? `${row.id}` : `${row.ts}-${row.text}`)
            }
            .height(260)
            .scrollBar(BarState.Auto)
          }
        }
      }
      .width('100%')
    }
  }

  private visibleRows(): Array<InputRow> {
    if (this.rawVisible) {
      return this.rows;
    }
    const out: Array<InputRow> = [];
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].kind === 1 || this.rows[i].kind === 3) {
        out.push(this.rows[i]);
      }
    }
    return out;
  }

  private rowColor(kind: number): ResourceColor {
    if (kind === 1) {
      return $r('app.color.text_primary');
    }
    if (kind === 3) {
      return $r('app.color.danger');
    }
    return $r('app.color.text_tertiary');
  }

  static timeText(ts: number): string {
    const d: Date = new Date(ts);
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mm: string = d.getMinutes().toString().padStart(2, '0');
    const ss: string = d.getSeconds().toString().padStart(2, '0');
    const ms: string = d.getMilliseconds().toString().padStart(3, '0');
    return `${hh}:${mm}:${ss}.${ms}`;
  }

  private async copyEvents(): Promise<void> {
    const lines: Array<string> = [];
    lines.push('# HandJoy 输入测试日志');
    for (let i = this.rows.length - 1; i >= 0; i--) {
      lines.push(`${InputPage.timeText(this.rows[i].ts)} ${this.rows[i].text}`);
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, lines.join('\n'));
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '已复制到剪贴板', AppConst.TOAST_DEFAULT_MS);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', '复制事件流到剪贴板失败', e);
      showToast(this.getUIContext(), `复制失败：${err.code}`, AppConst.TOAST_DEFAULT_MS);
    }
  }

  /** 构建键盘布局（内部键码） */
  private static buildLayout(): Array<KeyRow> {
    const rows: Array<KeyRow> = [];
    const r0: KeyRow = new KeyRow();
    r0.keys = [
      new KeyDef('Esc', K.KMC_ESC, false),
      new KeyDef('1', K.KMC_1, false), new KeyDef('2', K.KMC_2, false), new KeyDef('3', K.KMC_3, false),
      new KeyDef('4', K.KMC_4, false), new KeyDef('5', K.KMC_5, false), new KeyDef('6', K.KMC_6, false),
      new KeyDef('7', K.KMC_7, false), new KeyDef('8', K.KMC_8, false), new KeyDef('9', K.KMC_9, false),
      new KeyDef('0', K.KMC_0, false), new KeyDef('⌫', K.KMC_BACK, true)
    ];
    rows.push(r0);

    const r1: KeyRow = new KeyRow();
    r1.keys = [
      new KeyDef('Tab', K.KMC_TAB, true),
      new KeyDef('Q', K.KMC_Q, false), new KeyDef('W', K.KMC_W, false), new KeyDef('E', K.KMC_E, false),
      new KeyDef('R', K.KMC_R, false), new KeyDef('T', K.KMC_T, false), new KeyDef('Y', K.KMC_Y, false),
      new KeyDef('U', K.KMC_U, false), new KeyDef('I', K.KMC_I, false), new KeyDef('O', K.KMC_O, false),
      new KeyDef('P', K.KMC_P, false)
    ];
    rows.push(r1);

    const r2: KeyRow = new KeyRow();
    r2.keys = [
      new KeyDef('Caps', K.KMC_CAPS_LOCK, true),
      new KeyDef('A', K.KMC_A, false), new KeyDef('S', K.KMC_S, false), new KeyDef('D', K.KMC_D, false),
      new KeyDef('F', K.KMC_F, false), new KeyDef('G', K.KMC_G, false), new KeyDef('H', K.KMC_H, false),
      new KeyDef('J', K.KMC_J, false), new KeyDef('K', K.KMC_K, false), new KeyDef('L', K.KMC_L, false),
      new KeyDef('Enter', K.KMC_ENTER, true)
    ];
    rows.push(r2);

    const r3: KeyRow = new KeyRow();
    r3.keys = [
      new KeyDef('Shift', K.KMC_LIFT_SHIFT, true),
      new KeyDef('Z', K.KMC_Z, false), new KeyDef('X', K.KMC_X, false), new KeyDef('C', K.KMC_C, false),
      new KeyDef('V', K.KMC_V, false), new KeyDef('B', K.KMC_B, false), new KeyDef('N', K.KMC_N, false),
      new KeyDef('M', K.KMC_M, false), new KeyDef('↑', K.KMC_UP, false), new KeyDef('↓', K.KMC_DOWN, false)
    ];
    rows.push(r3);

    const r4: KeyRow = new KeyRow();
    r4.keys = [
      new KeyDef('Ctrl', K.KMC_LEFT_CTRL, true),
      new KeyDef('Win', K.KMC_LIFT_WIN, true),
      new KeyDef('Alt', K.KMC_LEFT_ALT, true),
      new KeyDef('Space', K.KMC_SPACE, true),
      new KeyDef('←', K.KMC_LEFT, false),
      new KeyDef('→', K.KMC_RIGHT, false),
      new KeyDef('鼠标左', K.KEY_M_LEFT, true),
      new KeyDef('鼠标右', K.KEY_M_RIGHT, true)
    ];
    rows.push(r4);

    // #146：鼠标中键 / 滚轮上下 / 侧键 EX1-EX5 实时高亮——此前网格只有鼠标左右两键，
    // 验证映射是否触发时看不到这些按键是否被正确上报。
    const r5: KeyRow = new KeyRow();
    r5.keys = [
      new KeyDef('鼠标中', K.KEY_M_MIDDLE, true),
      new KeyDef('滚轮上', K.KEY_M_WHEEL_UP, true),
      new KeyDef('滚轮下', K.KEY_M_WHEEL_DOWN, true),
      new KeyDef('EX1', K.HJMOUSE_EX1, false),
      new KeyDef('EX2', K.HJMOUSE_EX2, false),
      new KeyDef('EX3', K.HJMOUSE_EX3, false),
      new KeyDef('EX4', K.HJMOUSE_EX4, false),
      new KeyDef('EX5', K.HJMOUSE_EX5, false)
    ];
    rows.push(r5);
    return rows;
  }
}
