/**
 * 编辑器画布子触点（#17 拆分）：分身模式（type8）的分身点 + 一键两击（type10）的蓝色松开点。
 * 纯数据收集，不依赖 UI；调用方传入 renderTick 作为刷新凭据（嵌套字段不被 ArkUI 观察）。
 */
import { EditControl } from '../protocol/EditModel';

/** 画布上的子触点：分身模式的分身点 / 一键两击的「松开点」（蓝） */
export class SubPoint {
  uid: string = '';
  ctrlUid: string = '';
  blue: boolean = false;
  idx: number = 0;
  x: number = 0;
  y: number = 0;

  constructor(uid: string, ctrlUid: string, blue: boolean, idx: number, x: number, y: number) {
    this.uid = uid;
    this.ctrlUid = ctrlUid;
    this.blue = blue;
    this.idx = idx;
    this.x = x;
    this.y = y;
  }
}

/** 扁平收集当前映射的子触点；读 tick 让调用方在 touch() 后重算 */
export function collectSubPoints(controls: Array<EditControl>, tick: number): Array<SubPoint> {
  const out: Array<SubPoint> = [];
  if (tick < 0) {
    return out;
  }
  for (let i = 0; i < controls.length; i++) {
    const c: EditControl = controls[i];
    if (c.type === 8) {
      for (let j = 0; j < c.points.length; j++) {
        out.push(new SubPoint('p-' + c.uid + '-' + j, c.uid, false, j + 1, c.points[j].x, c.points[j].y));
      }
    } else if (c.type === 10 && c.endX > 0) {
      out.push(new SubPoint('e-' + c.uid, c.uid, true, 2, c.endX, c.endY));
    }
  }
  return out;
}
