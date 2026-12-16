/**
 * 编辑器顶部工具栏（#17 拆分）：设备徽标/删除区、添加按键、切换数据、按键宏、更多菜单、截图显隐与透明度、关闭。
 * 展示与本组件的本地 UI 状态只通过 @Prop 传入；业务动作经 EditorToolbarCallbacks 交回 EditorPage。
 */
/** 工具栏回调集合（由 EditorPage 在 aboutToAppear 中绑定到自身方法） */
export class EditorToolbarCallbacks {
  onAreaChange: (n: Area) => void = (n: Area): void => {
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
  onRestoreAuto: () => void = (): void => {
  };
  onGameName: () => void = (): void => {
  };
  onShowPkgInfo: () => void = (): void => {
  };
  onImportBg: () => void = (): void => {
  };
  /** #86：「更多 → 使用帮助」（快捷键速查 / 物理开关 / 排查流） */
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
  callbacks: EditorToolbarCallbacks = new EditorToolbarCallbacks();

  build() {
    Row({ space: 6 }) {
          // dev_denoter（原版第一个设备图标）：拖动任意控件时变为删除图标（KeysMapToolBar.a(boolean)
          // 换 seeting_bar_icon_delete），把控件拖到它上面松手即删除（DragView.java:296-306）
          if (this.dragInProgress) {
            // #86：拖动时不只是换图标——把「拖到这里删除」文字写进同一删除热区，
            // onAreaChange 记录的是整个热区（含文字），删除判定仍用原 recordDelZone。
            Row({ space: 4 }) {
              Image($r('app.media.seeting_bar_icon_delete'))
                .width(26)
                .height(26)
                .objectFit(ImageFit.Contain)
                .draggable(false)
              Text('拖到这里删除')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .maxLines(1)
            }
            .padding({ left: 8, right: 10, top: 6, bottom: 6 })
            .backgroundColor($r('app.color.editor_close_bg'))
            .borderRadius(8)
            .border({ width: 2, color: $r('app.color.editor_text_danger') })
            .accessibilityText('删除区：拖到这里删除')
            .onAreaChange((_o: Area, n: Area) => {
              this.callbacks.onAreaChange(n);
            })
          } else {
            Text(this.deviceLabel)
              .fontSize(12)
              .fontColor(Color.White)
              .padding({ left: 8, right: 8, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.editor_toolbar_chip_bg'))
              .borderRadius(8)
              .onAreaChange((_o: Area, n: Area) => {
                this.callbacks.onAreaChange(n);
              })
          }
    
          // 「添加按键」菜单：KeysMapToolBar.java:247-261 —— K3（deviceType=6）经 adapter/a.b(6) 得 4096，
          // 只加入「键鼠方向键」一项（没有手柄方向键）。摇杆与视角不在此菜单：
          // 安卓由摇杆移动 / 鼠标位移事件生成（ControllerAdapter$1.java:190、:417），见 handleInput。
          Text('添加按键')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_button_bg'))
            .borderRadius(8)
            .accessibilityText('添加按键，打开方向键菜单')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .bindMenu([
              { value: '键鼠方向键', action: (): void => { this.callbacks.onAddKbm(); } },
              // #24：按机型分档（adapter.a.b()：1/3/6=键鼠，2/4/5/8=手柄，Xmax=8 菜单为空）
              { value: '手柄方向键', action: (): void => { this.callbacks.onAddGamepad(); } },
              // 以下两项不是安卓的入口，仅作无摇杆/鼠标硬件时的备用入口
              { value: '添加摇杆（备用入口）', action: (): void => { this.callbacks.onAddMotion(); } },
              { value: '添加视角（备用入口）', action: (): void => { this.callbacks.onAddMouse(); } }
            ])

          // #86：把「导入游戏截图」从「更多」深处提到工具栏显眼入口（原「更多」里的项保留）。
          // 空画布引导卡的 ② 步指向这里；用强调色 + 粗体，和普通项区分。
          Text('导入游戏截图')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_accent'))
            .borderRadius(8)
            .accessibilityText('导入游戏截图：从相册选一张游戏截图作为对齐背景')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick(() => {
              this.callbacks.onImportBg();
            })

          // 工具栏第 3 项「切换数据」（keys_map_btn_select_data）：原版是编辑器内浮层
          // （DragViewLoadContainer，DragViewContainer.java:1050-1070），点开后列文件选择载入
          Text('切换数据')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_button_bg'))
            .borderRadius(8)
            .accessibilityText('切换数据：读取配置 1（常用）、配置 2（备用）、本地存档或预置')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick(() => {
              this.callbacks.onSwitchData();
            })
    
          Text('按键宏')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_button_bg'))
            .borderRadius(8)
            .accessibilityText(this.developerMode
              ? '按键宏：打开宏库与按键绑定，保存到键盘时写入 0x2100'
              : '按键宏：打开宏库与按键绑定，保存到键盘时一起写入')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick(() => {
              this.callbacks.onMacro();
            })
    
          Text('更多')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_button_bg'))
            .borderRadius(8)
            .accessibilityText('更多操作：保存到键盘、恢复默认、保存到本地、设置游戏名称、使用帮助')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            // 「更多」菜单按 KeysMapToolBar.java:236-240：keys_map_save_auto → A 空间(slot=1)、
            // keys_map_save_mannual → M 空间(slot=2)。两者共用写入通道 0x2102，仅包头 header[3] 不同（#80）。
            // 「导入游戏截图」「演示按键」是鸿蒙独有的补充项，放在安卓原有项之后
            .bindMenu([
              {
                value: '保存到键盘 · 配置 1（常用 / 自动）｜Win+Alt+1',
                action: (): void => {
                  this.callbacks.onSaveExternal(1);
                }
              },
              {
                value: '保存到键盘 · 配置 2（备用 / 手动）｜Win+Alt+2',
                action: (): void => {
                  this.callbacks.onSaveExternal(2);
                }
              },
              {
                value: '恢复默认',
                action: (): void => {
                  this.callbacks.onRestoreDefault();
                }
              },
              {
                value: '保存到本地',
                action: (): void => {
                  this.callbacks.onSaveLocal();
                }
              },
              {
                value: '恢复自动存档',
                action: (): void => {
                  this.callbacks.onRestoreAuto();
                }
              },
              {
                value: '设置游戏名称',
                action: (): void => {
                  this.callbacks.onGameName();
                }
              },
              {
                value: '技术信息（包名 / 分辨率，排查用）',
                action: (): void => {
                  this.callbacks.onShowPkgInfo();
                }
              },
              {
                value: '导入游戏截图（鸿蒙补充）',
                action: (): void => {
                  this.callbacks.onImportBg();
                }
              },
              {
                value: '演示按键（无键盘时验证）',
                action: (): void => {
                  this.callbacks.onDemo();
                }
              },
              {
                value: '使用帮助（快捷键 / 物理开关 / 排查）',
                action: (): void => {
                  this.callbacks.onHelp();
                }
              }
            ])
    
          // #16：对齐截图快捷显隐 + 透明度滑杆（仅导入了截图时出现；新 UI 走 editor_* 令牌）
          if (this.showBg) {
            Text(this.bgVisible ? '背景开' : '背景关')
              .fontSize(12)
              .fontColor($r('app.color.editor_text_primary'))
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
              .backgroundColor($r('app.color.editor_button_bg'))
              .borderRadius($r('app.float.radius_chip'))
              .accessibilityText(this.bgVisible ? '隐藏对齐截图背景' : '显示对齐截图背景')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                this.callbacks.onToggleBg();
              })
            Slider({ value: this.bgOpacity, min: 0, max: 1, step: 0.05, style: SliderStyle.OutSet })
              .width(84)
              .selectedColor($r('app.color.editor_highlight'))
              .trackColor($r('app.color.editor_divider'))
              .blockColor($r('app.color.editor_text_primary'))
              .accessibilityText(`截图背景透明度 ${Math.round(this.bgOpacity * 100)}%`)
              .onChange((v: number) => {
                this.callbacks.onBgOpacityChange(v);
              })
          }
    
          Text('关闭')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_close_bg'))
            .borderRadius(8)
            .accessibilityText('关闭编辑器，有未保存修改会先确认')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick(() => {
              // #15：有未保存修改时先确认「放弃修改？」
              this.callbacks.onClose();
            })
        }
        .padding({ left: 8, right: 8, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.editor_toolbar_bg'))
        .borderRadius(10)
  }
}
