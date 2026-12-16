/**
 * 编辑器画布子触点（#17 拆分；#33/#39 稳定身份）：分身模式（type8）的分身点 + 一键两击（type10）的蓝色松开点。
 * 纯数据收集，不依赖 UI；调用方在 touch() 后调用 SubPointCollector.collect() 刷新描述。
 *
 * ═══════════ 稳定身份（#33/#39）═══════════
 * 旧实现 collectSubPoints(controls, tick) 每次生成 `p-<ctrlUid>-<idx>` / `e-<ctrlUid>` 并在 ForEach key
 * 里拼坐标 + renderTick；删掉中间分身会让后续 uid 下标整体前移，ForEach 键全部变化 → 节点重建。
 * 现在由 SubPointCollector 维护「底层对象引用 → 稳定 uid」：
 * - 分身点：Map<XyPoint, uid>。`removeSubPointByState`/`setPointCount`/`initDividePoints` 都只 slice/concat
 *   并保留剩余 XyPoint 对象引用，所以删除中间分身时其它分身的 uid 不变（ForEach 不重建）。
 * - 蓝色松开点：Map<EditControl, uid>（每个控件最多一个；type10 恒有，含 endX=0 的最左缘位置）。
 *   注意不能再用 `endX>0` 判存在：设计坐标 x=0 是合法位置（#63）；-101 哨兵只出现在非 type10。
 *   控件对象引用在编辑期不变。
 * - 载入/预置/回读会整体替换 mapping（新 XyPoint/新 EditControl），重算时分配新 uid 并重建节点，语义正确；
 *   已不存在的触点会在下一次 collect 时从 Map 中剔除，不会无限增长。
 * 注意：每次 collect 仍返回新的 SubPoint 描述对象（供父页同步到 @Observed 状态），但 `uid` 对同一底层
 * 对象保持稳定；ForEach 的数据源是父页的 @Observed 状态数组，不是这里的临时描述对象。
 */
import { EditControl } from '../protocol/EditModel';
import { XyPoint } from '../protocol/XiaoyaoModel';

/** 画布上的子触点：分身模式的分身点 / 一键两击的「松开点」（蓝） */
export class SubPoint {
  /** 稳定实例 id（父页 ForEach key，如 'sp-3'）；同一底层触点对象跨 tick 不变 */
  uid: string = '';
  /** 母键 uid */
  ctrlUid: string = '';
  /** true = 蓝色「松开点」；false = 分身点 */
  blue: boolean = false;
  /** 当前在母键 points 里的下标（分身用；蓝点为 -1），写回时定位，不解析 uid */
  pointIndex: number = -1;
  /** 5760×3240 设计坐标 */
  x: number = 0;
  y: number = 0;

  constructor(uid: string, ctrlUid: string, blue: boolean, pointIndex: number, x: number, y: number) {
    this.uid = uid;
    this.ctrlUid = ctrlUid;
    this.blue = blue;
    this.pointIndex = pointIndex;
    this.x = x;
    this.y = y;
  }
}

/**
 * 子触点收集器：跨 tick 保持「底层对象引用 → 稳定 uid」映射。
 * 一个实例挂在 EditorPage 上（生命周期同页面）；mapping 替换后旧映射在下次 collect 自动清理。
 */
export class SubPointCollector {
  /** 分身点对象 → 稳定 uid */
  private pointIds: Map<XyPoint, string> = new Map<XyPoint, string>();
  /** 控件对象（其蓝色松开点）→ 稳定 uid */
  private endIds: Map<EditControl, string> = new Map<EditControl, string>();
  /** 单调递增序号：uid 永不复用，避免已删节点与新节点撞 key */
  private seq: number = 0;

  private nextUid(): string {
    this.seq++;
    return 'sp-' + this.seq;
  }

  /**
   * 扁平收集当前映射的子触点（顺序同旧实现：按 controls 顺序，每个 type8 控件的 points 顺序，
   * 每个 type10 控件其后）。
   * 返回新的描述对象；`uid` 对同一底层对象保持稳定。
   */
  collect(controls: Array<EditControl>): Array<SubPoint> {
    const out: Array<SubPoint> = [];
    const nextPointIds: Map<XyPoint, string> = new Map<XyPoint, string>();
    const nextEndIds: Map<EditControl, string> = new Map<EditControl, string>();
    for (let i = 0; i < controls.length; i++) {
      const c: EditControl = controls[i];
      if (c.type === 8) {
        for (let j = 0; j < c.points.length; j++) {
          const p: XyPoint = c.points[j];
          let uid: string | undefined = this.pointIds.get(p);
          if (uid === undefined) {
            uid = this.nextUid();
          }
          nextPointIds.set(p, uid);
          out.push(new SubPoint(uid, c.uid, false, j, p.x, p.y));
        }
      } else if (c.type === 10 && c.endX >= 0) {
        let uid: string | undefined = this.endIds.get(c);
        if (uid === undefined) {
          uid = this.nextUid();
        }
        nextEndIds.set(c, uid);
        out.push(new SubPoint(uid, c.uid, true, -1, c.endX, c.endY));
      }
    }
    // 只保留本次仍在画布上的对象映射，避免已删除触点长期占用 Map
    this.pointIds = nextPointIds;
    this.endIds = nextEndIds;
    return out;
  }
}
