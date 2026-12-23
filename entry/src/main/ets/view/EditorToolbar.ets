/**
 * 编辑器顶部工具栏：拖动把手、设备徽标/删除区、添加按键、截图入口、保存/更多、截图背景开关、关闭。
 * 交互精简后把「切换数据」「按键宏」收进「保存 / 更多」菜单，把关闭改为图标按钮，避免工具栏占用画布。
 * 展示状态通过 @Prop 传入，业务动作经 EditorToolbarCallbacks 交回 EditorPage。
 */
export class EditorToolbarCallbacks {
  onAreaChange: (n: Area) => void = (n: Area): void => {
  };
  /** #200：添加待设置键（?）——放到画布后按任意键就变成那个键（安卓问号键） */
  onAddStandbyKey: () => void = (): void => {
  };
  onAddKbm: () => void = (): void => {
  };
  onAddGamepad: () => void = (): void => {
  };
  onAddMotion: () => void = (): void => {
  };
  onAddMouse: () => void = (): void => {
  };
  onSwitchData: () => void = (): void => {
  };
  onMacro: () => void = (): void => {
  };
  /** 保存到外设：slot=1（A 空间，默认）/ slot=2（M 空间）；通道恒 0x2102，只有包头槽位不同（#80） */
  onSaveExternal: (slot: number) => void = (slot: number): void => {
  };
  onRestoreDefault: () => void = (): void => {
  };
  onSaveLocal: () => void = (): void => {
  };
  /** #93：把当前修改覆盖保存回进入编辑器时的本地存档 */
  onSaveCurrentArchive: () => void = (): void => {
  };
  onRestoreAuto: () => void = (): void => {
  };
  onGameName: () => void = (): void => {
  };
  onShowPkgInfo: () => void = (): void => {
  };
  onImportBg: () => void = (): void => {
  };
  /** #122D：「保存 / 更多 → 清除对齐截图」——清除当前游戏的截图并重置显隐/透明度，回到首次引导态 */
  onClearBg: () => void = (): void => {
  };
  /** #86：「保存 / 更多 → 使用帮助」（快捷键速查 / 物理开关 / 排查流） */
  onHelp: () => void = (): void => {
  };
  onDemo: () => void = (): void => {
  };
  onToggleBg: () => void = (): void => {
  };
  onBgOpacityChange: (v: number) => void = (v: number): void => {
  };
  onClose: () => void = (): void => {
  };
  /** 拖动把手：请求把工具栏移到 draw 坐标（vp，相对初始位置）；由父页按画布边界夹紧。 */
  onToolbarOffset: (x: number, y: number) => void = (x: number, y: number): void => {
  };
  /** 轻点把手：回到顶部居中位置。 */
  onToolbarReset: () => void = (): void => {
  };
  /** #95：工具栏实测宽度（vp，每次布局变化回调）→ EditorPage 用它按安全区算拖动边界 */
  onWidthChange: (width: number) => void = (width: number): void => {
  };
  /** #147：轻量撤销/重做历史栈——撤销到上一次「拖动结束」或「增删控件」之前的状态 */
  onUndo: () => void = (): void => {
  };
  onRedo: () => void = (): void => {
  };
  /** #192：切换拖动磁吸（「保存 / 更多 → 拖动磁吸」）；开关与持久化在 EditorPage */
  onToggleMagnet: () => void = (): void => {
  };
  /** #191：顶部状态栏改为只读展示（不再整条拦截画布）→ 完整状态查看入口放在菜单里 */
  onShowStatus: () => void = (): void => {
  };
}

@Component
export struct EditorToolbar {
  @Prop deviceLabel: string = 'K3';
  @Prop dragInProgress: boolean = false;
  @Prop showBg: boolean = false;
  @Prop bgVisible: boolean = true;
  @Prop bgOpacity: number = 1;
  /** 专业模式：无障碍文本里才出现 0x2100 等技术词（默认玩家语言） */
  @Prop developerMode: boolean = false;
  /** USB 幽眼：只有一份映射（无配置 2 / 无回读）→ 菜单只留「发送到 USB 幽眼」 */
  @Prop usbMode: boolean = false;
  @Prop toolbarOffsetX: number = 0;
  @Prop toolbarOffsetY: number = 0;
  /** #93：当前来自的本地存档名（空 = 非本地存档进入，不显示「保存当前存档」菜单项） */
  @Prop currentSavedName: string = '';
  /** #121B：当前是否已有视角控件；决定「添加」菜单显示「添加视角」还是「移除视角（需确认）」 */
  @Prop hasMouse: boolean = false;
  /** #95：窄横屏时由父页自适应缩窄透明度滑杆宽度（默认 64，最小 24） */
  @Prop bgSliderWidth: number = 64;
  /** #147/#154：撤销/重做栈是否非空——为空时按钮置灰并 `.enabled(false)` 真正不可点 */
  @Prop canUndo: boolean = false;
  @Prop canRedo: boolean = false;
  /** #192：拖动磁吸当前是否开启（决定菜单文案）；点击菜单项由 onToggleMagnet 切换 */
  @Prop magnetEnabled: boolean = true;
  callbacks: EditorToolbarCallbacks = new EditorToolbarCallbacks();
  private panBaseX: number = 0;
  private panBaseY: number = 0;

  build() {
    Row({ space: 3 }) {
      // 拖动把手：按住横线拖动整个工具栏；轻点回到顶部居中。
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.line_3_horizontal'))
          .fontSize(17)
          .fontColor([$r('app.color.editor_text_soft')])
      }
      .width($r('app.float.touch_sm'))
      .height($r('app.float.touch_sm'))
      .backgroundColor($r('app.color.editor_button_alt_bg'))
      .borderRadius(9)
      .gesture(
        PanGesture({ fingers: 1 })
          .onActionStart(() => {
            this.panBaseX = this.toolbarOffsetX;
            this.panBaseY = this.toolbarOffsetY;
          })
          .onActionUpdate((event: GestureEvent) => {
            this.callbacks.onToolbarOffset(this.panBaseX + event.offsetX, this.panBaseY + event.offsetY);
          })
          .onActionCancel(() => {
            this.callbacks.onToolbarOffset(this.panBaseX, this.panBaseY);
          })
      )
      .onClick(() => {
        this.callbacks.onToolbarReset();
      })
      .accessibilityText('拖动移动工具栏；轻点回到顶部居中')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityLevel('yes')
      .focusable(true)
      .tabIndex(0)

      // 设备徽标/删除区：拖动任意控件时变成红色删除热区，松手即删除。
      if (this.dragInProgress) {
        Row({ space: 4 }) {
          Image($r('app.media.seeting_bar_icon_delete'))
            .width(22)
            .height(22)
            .objectFit(ImageFit.Contain)
            .draggable(false)
          Text('删除')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_brand'))
            .maxLines(1)
        }
        .height($r('app.float.touch_sm'))
        .padding({ left: 8, right: 10 })
        .backgroundColor($r('app.color.editor_close_bg'))
        .borderRadius(9)
        .border({ width: 1.5, color: $r('app.color.editor_text_danger') })
        .accessibilityText('删除区：拖到这里删除')
        .onAreaChange((_o: Area, n: Area) => {
          this.callbacks.onAreaChange(n);
        })
      } else {
        Stack({ alignContent: Alignment.Center }) {
          Text(this.deviceLabel)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.editor_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .constraintSize({ minWidth: 44, maxWidth: 58 })
        .height($r('app.float.touch_sm'))
        .padding({ left: 8, right: 8 })
        .backgroundColor($r('app.color.editor_toolbar_chip_bg'))
        .borderRadius(9)
        .onAreaChange((_o: Area, n: Area) => {
          this.callbacks.onAreaChange(n);
        })
      }

      // 添加按键：弹菜单选择键鼠方向键、手柄方向键或备用摇杆/视角入口。
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(16)
          .fontColor([$r('app.color.editor_text_primary')])
        Text('添加')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_primary'))
          .maxLines(1)
      }
      .height($r('app.float.touch_sm'))
      .padding({ left: 8, right: 10 })
      .backgroundColor($r('app.color.editor_button_bg'))
      .borderRadius(9)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
      .accessibilityText('添加按键：待设置键（?）、方向键、摇杆、视角')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .bindMenu([
        { value: '待设置键（?）—— 按哪个键就是哪个键', action: (): void => { this.callbacks.onAddStandbyKey(); } },
        { value: '键鼠方向键', action: (): void => { this.callbacks.onAddKbm(); } },
        { value: '手柄方向键', action: (): void => { this.callbacks.onAddGamepad(); } },
        { value: '添加摇杆（备用入口）', action: (): void => { this.callbacks.onAddMotion(); } },
        // #121B：按 hasMouse 切换文案——有视角时是「移除（需确认）」，不再是看起来像新增、实为删除的误导文案
        {
          value: this.hasMouse ? '移除视角（需确认）' : '添加视角（备用入口）',
          action: (): void => { this.callbacks.onAddMouse(); }
        }
      ])

      // #147/#181：撤销/重做——拖动/增删/改类型/方向键/滑杆等修改 mapping 的操作按一次操作入栈，不做逐帧入栈。
      // #154b：空栈时真正禁用（.enabled），不再只变灰仍可点；#164：补 focusable/tabIndex 支持 Tab/无障碍遍历。
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
          .fontSize(17)
          .fontColor([this.canUndo ? $r('app.color.editor_text_primary') : $r('app.color.editor_text_disabled')])
      }
      .width($r('app.float.touch_sm'))
      .height($r('app.float.touch_sm'))
      .backgroundColor($r('app.color.editor_button_bg'))
      .borderRadius(9)
      .enabled(this.canUndo)
      .focusable(true)
      .tabIndex(0)
      .accessibilityText('撤销上一步编辑（拖动 / 属性修改 / 增删控件）')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick(() => {
        this.callbacks.onUndo();
      })
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.arrow_clockwise'))
          .fontSize(17)
          .fontColor([this.canRedo ? $r('app.color.editor_text_primary') : $r('app.color.editor_text_disabled')])
      }
      .width($r('app.float.touch_sm'))
      .height($r('app.float.touch_sm'))
      .backgroundColor($r('app.color.editor_button_bg'))
      .borderRadius(9)
      .enabled(this.canRedo)
      .focusable(true)
      .tabIndex(0)
      .accessibilityText('重做上一步被撤销的操作')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick(() => {
        this.callbacks.onRedo();
      })

      // 截图入口：图标按钮，点按从相册选择对齐游戏截图；使用说明见首次引导卡与帮助浮层。
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.picture'))
          .fontSize(19)
          .fontColor([$r('app.color.editor_text_primary')])
      }
      .width($r('app.float.touch_sm'))
      .height($r('app.float.touch_sm'))
      .backgroundColor($r('app.color.editor_button_bg'))
      .borderRadius(9)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
      .accessibilityText('导入游戏截图：从相册选一张游戏截图作为对齐背景')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick(() => {
        this.callbacks.onImportBg();
      })

      // 保存 / 更多：唯一主强调入口。切换数据、按键宏与保存到键盘等操作都收在这里。
      Row({ space: 4 }) {
        Text('保存 / 更多')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_on_brand'))
          .maxLines(1)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(13)
          .fontColor([$r('app.color.text_on_brand')])
      }
      .height($r('app.float.touch_sm'))
      .padding({ left: 10, right: 8 })
      .backgroundColor($r('app.color.editor_accent'))
      .borderRadius(9)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
      .accessibilityText('保存 / 更多：写入键盘、切换数据、按键宏、恢复默认、保存到本地、使用帮助')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      // #185：用 MenuItemGroup 分组（写入设备 / 数据与恢复 / 截图与显示 / 帮助与调试），不再 13 项平铺
      .bindMenu(this.saveMenuBuilder)

      // 导入了对齐截图后：眼睛图标显隐 + 透明度滑杆。不导入截图时整段不出现。
      if (this.showBg) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.bgVisible ? $r('sys.symbol.eye') : $r('sys.symbol.eye_slash'))
            .fontSize(18)
            .fontColor([$r('app.color.editor_text_primary')])
        }
        .width($r('app.float.touch_sm'))
        .height($r('app.float.touch_sm'))
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(9)
        .accessibilityText(this.bgVisible ? '隐藏对齐截图背景' : '显示对齐截图背景')
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick(() => {
          this.callbacks.onToggleBg();
        })
        Slider({ value: this.bgOpacity, min: 0, max: 1, step: 0.05, style: SliderStyle.OutSet })
          .width(this.bgSliderWidth)
          .selectedColor($r('app.color.editor_highlight'))
          .trackColor($r('app.color.editor_divider'))
          .blockColor($r('app.color.editor_text_primary'))
          .accessibilityText(`截图背景透明度 ${Math.round(this.bgOpacity * 100)}%`)
          .onChange((v: number) => {
            this.callbacks.onBgOpacityChange(v);
          })
      }

      // 关闭编辑器：图标按钮，有未保存修改会先确认。
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(18)
          .fontColor([$r('app.color.text_on_brand')])
      }
      .width($r('app.float.touch_sm'))
      .height($r('app.float.touch_sm'))
      .backgroundColor($r('app.color.editor_close_bg'))
      .borderRadius(9)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
      .accessibilityText('关闭编辑器，有未保存修改会先确认')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick(() => {
        this.callbacks.onClose();
      })
    }
    // 更扁的浮动条：44vp 单行高度 + 左右内边距；不再上下各加 padding。
    .padding({ left: 5, right: 5, top: 0, bottom: 0 })
    .backgroundColor($r('app.color.editor_toolbar_bg'))
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.editor_divider_soft') })
    .onAreaChange((_o: Area, n: Area) => {
      this.callbacks.onWidthChange(Number(n.width));
    })
  }

  /**
   * #185：「保存 / 更多」自定义分组菜单（MenuItemGroup）。
   * 原先是 bindMenu(Array<MenuElement>) 单层平铺 11–13 项，「技术信息 / 演示按键」夹在中间；
   * 现在按「写入设备 → 数据与恢复 → 截图与显示 → 帮助与调试」分组，所有入口都保留。
   */
  @Builder
  saveMenuBuilder(): void {
    Menu() {
      MenuItemGroup({ header: '写入设备' }) {
        if (this.currentSavedName.length > 0) {
          MenuItem({ content: `保存当前存档（覆盖「${this.currentSavedName}」）` })
            .onClick(() => {
              this.callbacks.onSaveCurrentArchive();
            })
        }
        if (this.usbMode) {
          MenuItem({ content: '发送到 USB 幽眼（无回读，写后自动存本地副本）' })
            .onClick(() => {
              this.callbacks.onSaveExternal(1);
            })
        } else {
          MenuItem({ content: '保存到键盘 · 配置 1（常用 / 自动）｜Win+Alt+1' })
            .onClick(() => {
              this.callbacks.onSaveExternal(1);
            })
          MenuItem({ content: '保存到键盘 · 配置 2（备用 / 手动）｜Win+Alt+2' })
            .onClick(() => {
              this.callbacks.onSaveExternal(2);
            })
        }
        MenuItem({ content: '保存到本地' })
          .onClick(() => {
            this.callbacks.onSaveLocal();
          })
      }
      MenuItemGroup({ header: '数据与恢复' }) {
        MenuItem({ content: this.usbMode ? '切换数据（本地存档）' : '切换数据（配置 1 / 2 / 本地存档）' })
          .onClick(() => {
            this.callbacks.onSwitchData();
          })
        MenuItem({ content: '按键宏（宏库与绑定）' })
          .onClick(() => {
            this.callbacks.onMacro();
          })
        MenuItem({ content: '恢复默认' })
          .onClick(() => {
            this.callbacks.onRestoreDefault();
          })
        MenuItem({ content: '恢复自动存档' })
          .onClick(() => {
            this.callbacks.onRestoreAuto();
          })
        MenuItem({ content: '设置游戏编号显示名（不改变「我的配置」归属）' })
          .onClick(() => {
            this.callbacks.onGameName();
          })
      }
      MenuItemGroup({ header: '截图与显示' }) {
        MenuItem({ content: '导入游戏截图' })
          .onClick(() => {
            this.callbacks.onImportBg();
          })
        // #122D：清除当前游戏的对齐截图——没有截图时也显示，点击会提示「没有可清除的截图」
        MenuItem({ content: '清除对齐截图' })
          .onClick(() => {
            this.callbacks.onClearBg();
          })
        // #192：#147 的拖动磁吸在 6vp 阈值下太「粘」，改成 3vp 并给一个可关闭入口
        MenuItem({
          content: '拖动磁吸：' + (this.magnetEnabled ? '已开启（点击关闭，自由拖动）' : '已关闭（点击开启，靠近自动对齐）')
        })
          .onClick(() => {
            this.callbacks.onToggleMagnet();
          })
      }
      MenuItemGroup({ header: '帮助与调试' }) {
        // #191：状态栏整条不再可点（否则全宽拦截画布）→ 完整状态查看入口收到这里
        MenuItem({ content: '查看状态详情（顶部提示全文）' })
          .onClick(() => {
            this.callbacks.onShowStatus();
          })
        // #180：USB 模式也保留帮助入口（EditorHelpOverlay 会按 usbMode 调整章节顺序并过滤 K3 专属内容）
        MenuItem({ content: this.usbMode ? '使用帮助（USB 幽眼 / 排查）' : '使用帮助（快捷键 / 物理开关 / 排查）' })
          .onClick(() => {
            this.callbacks.onHelp();
          })
        // #185：技术信息 / 演示按键是调试项 → 下沉到专业模式（入口仍在，普通玩家不被它们干扰）
        if (this.developerMode) {
          MenuItem({ content: '技术信息（包名 / 分辨率，排查用）' })
            .onClick(() => {
              this.callbacks.onShowPkgInfo();
            })
          MenuItem({ content: '演示按键（无键盘时验证）' })
            .onClick(() => {
              this.callbacks.onDemo();
            })
        }
      }
    }
  }
}
