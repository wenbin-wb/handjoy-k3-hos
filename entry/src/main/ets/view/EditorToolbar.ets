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
  onSaveExternal: () => void = (): void => {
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
  callbacks: EditorToolbarCallbacks = new EditorToolbarCallbacks();

  build() {
    Row({ space: 6 }) {
          // dev_denoter（原版第一个设备图标）：拖动任意控件时变为删除图标（KeysMapToolBar.a(boolean)
          // 换 seeting_bar_icon_delete），把控件拖到它上面松手即删除（DragView.java:296-306）
          if (this.dragInProgress) {
            Image($r('app.media.seeting_bar_icon_delete'))
              .width(34)
              .height(34)
              .objectFit(ImageFit.Contain)
              .draggable(false)
              .padding(2)
              .backgroundColor($r('app.color.editor_toolbar_chip_bg'))
              .borderRadius(8)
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
            .bindMenu([
              { value: '键鼠方向键', action: (): void => { this.callbacks.onAddKbm(); } },
              // #24：按机型分档（adapter.a.b()：1/3/6=键鼠，2/4/5/8=手柄，Xmax=8 菜单为空）
              { value: '手柄方向键', action: (): void => { this.callbacks.onAddGamepad(); } },
              // 以下两项不是安卓的入口，仅作无摇杆/鼠标硬件时的备用入口
              { value: '添加摇杆（备用入口）', action: (): void => { this.callbacks.onAddMotion(); } },
              { value: '添加视角（备用入口）', action: (): void => { this.callbacks.onAddMouse(); } }
            ])
    
          // 工具栏第 3 项「切换数据」（keys_map_btn_select_data）：原版是编辑器内浮层
          // （DragViewLoadContainer，DragViewContainer.java:1050-1070），点开后列文件选择载入
          Text('切换数据')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .backgroundColor($r('app.color.editor_button_bg'))
            .borderRadius(8)
            .accessibilityText('切换数据：读取 A/M 空间、本地存档或预置')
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
            .accessibilityText('按键宏：本版不下发宏，仅保留已有宏映射')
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
            .accessibilityText('更多操作：保存到外设、恢复默认、保存到本地、设置游戏名称')
            // 「更多」菜单按 KeysMapToolBar.java:174-200 的顺序与文案：
            //   保存到外设（原版带子菜单 A/M：keys_map_toolbar_more_0_sub）→ 恢复默认 → 保存到本地 → 查看包名和分辨率
            // #15：设备只有 A 空间（0x2102）写入通道，M 空间仅支持读取；「保存到外设」收敛为 A 空间确认，
            // 不再提供「保存到 M 空间」假入口（确认弹窗里注明这一限制）。
            // 「导入游戏截图」「演示按键」是鸿蒙独有的补充项，放在安卓原有项之后
            .bindMenu([
              {
                value: '保存到外设',
                action: (): void => {
                  this.callbacks.onSaveExternal();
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
                value: '查看包名和分辨率',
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
