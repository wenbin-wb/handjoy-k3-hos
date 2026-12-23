# 45 · 第九轮（用户反馈）：按键详情布局修复 + 删除微调 + 「?」待设置键

> 2026-12-23。用户反馈三件事：
> ①「按键配置页面 → 按键详情里，右边描述的滑动只保留了一行可以滑动的范围，太小了根本看不清字」；
> ②「自动上下左右放到详情里根本没法在页面上看到效果，要么干脆去掉」；
> ③「有些按键还是没法找到，比如 ~ 键 → 像安卓那样，加一个带问号的按键，按哪个键就是哪个键」。
> 基线 `081ea65`。真机未验（手机没连 hdc）。

## 1. 结论 / 改动

| 反馈 | 处理 |
|---|---|
| ① 右栏可滚动区只有一行高、看不清字 | **右栏固定头部只留「按键属性 / 标题 / 摘要」**；把「按键值·位置」卡片与 `params.doc` 说明文字一起移进 `Scroll` 内容区（随页滚动）；仅「完成」固定在底部。此前面板把 doc（可能 2–4 行）＋ 微调行（44vp）＋ 提示文字全堆在 Scroll 外面：横屏高度只有 ~393vp，Scroll 只剩几十 vp ≈ 一行。 |
| ② 详情里的四向微调（←↑↓→ 1vp 步进）看不到效果 | **整个删除**：`EditorConfigPanel` 的微调行 + 提示文案、`EditorConfigPanelHost.onNudge`、`EditorConfigPanelParams.canNudge`，以及 `EditorPage` 的 `nudgeSelected()` / `canNudgeSelection()` / `nudgeChainActive` / `nudgeChainUid` 状态与各处复位。撤销栈的 `pushUndoSnapshot` 只保留滑块合并逻辑（`sliderUndoOpen`）。 |
| ③ ~ 键找不到 | **新增安卓同款「待设置键（?）」（问号键）**：点画布空白处，或「添加 → 待设置键（?）」→ 画布出现 `?` 占位键（`keyRaw=0`）→ 按哪个键盘/鼠标键，它就把 keyRaw 换成那个键（`本键码` 由 `HjKeyCode` 解释成名字，如 78 → ～）→ 再拖到位置 → 改类型。 |

## 2. 「待设置键（?）」实现（对齐 Android `DragViewCurrent`）

依据 Android `DragViewCurrent.java`（`setText("?")`，`dragv_standby_key_oval_bg`）＋ `DragViewContainer.java:2191-2230`（G 可见时按下任意键 → 用该键 code 在原地生成 DragViewKey，G 隐藏）＋ `onTouchEvent` action_down 里 `a(true, rawX, rawY)`（点画布空白 → 显示「?」）。

实现（无协议/编码改动）：

- `EditorPage`：
  - `isStandbySelected()` / `findStandbyControl()`：当前选中的 or 画布上找 `keyRaw=0` 的占位键；
  - `addStandbyKey(designX?, designY?)`：`EditCodec.addControl(mapping, TYPE_NORMAL, x, y)`（默认落点 `nextNewControlCenter()` 从画面中间起）→ `keyRaw=0` → `label='?'` → 选中、`touch()`、状态提示；已有待设置键时不重复添加（选中已有）；
  - `onCanvasBlankTap(ev: ClickEvent)`：`canvasArea()` 的底色 Column 与截图 Image 各加 `.onClick(ev => onCanvasBlankTap(ev))`（只有空白命中才会落到它们，因为按键/摇杆/方向盘/视角等节点在上层并各自有 onClick）；坐标 `vpToDesignX/Y(ev.x/ev.y)`；已有 `?` 时把它挪到点击处（安卓同款）；`panelTab!==0` / 引导卡 / busy / help 时不处理；
  - `handleInput()`：在所有「捕获」分支之后、`panelTab===1 早退`之前加分支 —— 有 `keyRaw=0` 的待设置键时，按下的键（`action===1`）直接写进它的 `keyRaw`（先 `pushUndoSnapshot`）并 `selectedUid` 指向它；`panelTab===1` 时也生效（用户点开 `?` 看完说明直接按键也能绑定）；
  - `cfgFuncName()` → 「待设置键」、`cfgDoc()` → 「待设置键（问号键）：按键盘或鼠标任意一个键，这个「?」就会变成那个键——找不到的特殊键（比如 ～）就用它添加。放好后按一个键即可。」（`cfgUnsupportedType()` 之前判定，避免被「暂未开放」覆盖）；
  - `EditorConfigPanelParams`：`canNudge` → `standbyKey: this.isStandbySelected()`；
  - 工具栏回调 `onAddStandbyKey` → `addStandbyKey()`。
- `EditorKeyNode` / `EditorKeyState`：新增 `pending: boolean`（`syncKeyStates` 里 `c.keyRaw===0` → true）；画布节点文字为 `pending ? '?' : editorKeyName(keyRaw)`，无障碍文字改「待设置问号键」。
- `EditorConfigPanel`：标题/徽标/「按键值」在 standbyKey 时显示 `?`。
- `EditorToolbar`：「添加」菜单最前面加 `待设置键（?）—— 按哪个键就是哪个键`，新增 `onAddStandbyKey` 回调字段。
- 帮助（`EditorHelpOverlay`「编辑器小贴士」）加一条：找不到特殊键（比如 ～）→ 点画布空白或「添加 → 待设置键（?）」→ 按一下你的键。

## 3. 边界 / 风险

- **保存校验**：`keyRaw=0` 的未绑定控件会被 `EditCodec.validate` 拦「未绑定按键（keyRaw=0）…」→ 不会把 usage 0 写进设备（需先按一个键）。是按原设计（`BOUND_TYPES`）。
- **撤销**：加 `?`/绑定/再撤销 → `keyRaw` 回到 0 的控件仍会被当作待设置键（状态由 `keyRaw===0` 推导，不额外存 uid），可再按键绑定。
- **多个同键**：待设置键绑定到一个已存在的键码时不拦（与原「按未映射键新建」一致）；只是多一个同键 keyRaw。
- 点空白添加「?」属于新交互：若误触添了 `?` → 点它 → 拖到顶部设备徽标（删除区）删除；撤消键也能撤。
- 已点「?」开面板后按 `c.capturing` 类捕获键（如方向键设置）优先；`capturing` 等分支在 standby 分支之前检查。
- 没有自动化 UI 测试（仓库 selftest 只覆盖 protocol/mapping/editor 纯逻辑，不含 EditorPage）；以 `devecocli build/lint/arkts` + 独立复核验收，真机待验。
- `docs/43` 里 #192 提到「属性面板增加 1vp 四向微调提示」——本轮已把微调整块删掉，该记录仅作历史。

## 4. 验证

- `devecocli build` → BUILD SUCCESSFUL
- `devecocli check lint` → 0 Error / 14 Warning（既有 `@Component` 性能提示）
- `devecocli check arkts` → 0 error / 82 files
- `node tools/run-selftest.mjs` → 893/893（本轮未加新断言；改动是 UI 层）

## 5. 真机待验（下次连接）

1. 编辑器 → 点一个键 → 右栏：标题下面就是「按键值」卡 + 说明文字，**可滚动区域明显变大**，能滚动看到全部内容（横屏 ~393vp）。
2. 「微调」四向按钮与提示应**消失**；确认没有其它引用报错（build 已过）。
3. 点画布空白 → 中间/点击处出现「?」按键 → 按「～」物理键 → 变成「～」→ 拖到位置 → 可正常改类型/保存；
4. 「添加」菜单第一项「待设置键（?）……」→ 同样出现「?」；已有「?」时点击空白 = 把它挪到点击位置（移动）。
5. 点「?」→ 面板标题「? · 待设置键」，说明是待设置键文案 → 直接按某个键 → 完成绑定。
6. 撤销：绑定后撤销 → 回到「?」；再按别的键可重绑；再撤销 → 回到加「?」之前。
7. 没有按过任何键的「?」直接「保存到键盘」→ 应被 validate 拦住（未绑定按键）；提示可读。

## 6. 独立复核（review-round9b）

结论：**可合并**；3 项均实现。1 个必须修 + 若干次要：

- **必须修（已修）**：`onCanvasBlankTap` 移动已有「?」时漏了 `pushUndoSnapshot()` → 已补（移动可撤销）。
- 次要（未改）：`findStandbyControl()` 只匹配首个 keyRaw=0（导入可能有多个未绑定键，只第一个响应按键）；待设置键时左栏仍高亮「普通点击」（类型仍是 type1）；Scroll 内 Column 的缩进沿用旧风格（build 允许）；`panelTab===1` 时按任意键也会绑定「?」（有意：与安卓一致，用户看完说明直接按）。
- 复核确认：nudge 残留为 0；no conflict with #197/#199；Canvas onClick 不拦控件点击；validate 拦 keyRaw=0；undo/redo 边界可用。
