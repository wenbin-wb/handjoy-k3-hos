# 38 · 第四轮审核高优先项的接手修复（#98 / #107 / #124）

> 2026-12-18 20:40–21:05。在 #93–#97 修复期间，GitHub 新出现了第四轮深度审核（#98–#143，总览 #143）。
> 本轮只先做了其中 **3 个高优先、局部可验证**的项，其余留待后续，不做「全部已修」的表述。

## #98 鼠标中键 27 / 滚轮 28、29 仍用旧分支表

- 一手依据：新基准 `z1/zc.java:46-74,584-606`、`com/handjoy/utman/hjdevice/n.java:44-53`
  —— `27→3、28→240、29→241、34..38→4..8`，这些鼠标键走**鼠标键分支**（`a2 != 0`）。
- 改 `XiaoyaoCodec.mouseButtonIndex`（新表含 27/28/29 的 3/240/241）、`mouseButtonKey` 反向表
  （3↔27、240↔28、241↔29）、`isMouseKey`（补 28/29）。
  `isMouseBranchKey` 随之对 27/28/29 为 true；`EditCodec.validate` / `EditorPage` 的鼠标键门禁自动按新分支分类。
- `keysPart` 的 type23 鼠标分支：`25/26/28/29/34..38` 写专用码 242/243/240/241/245..249；
  `27` 的 a2 是普通鼠标表的 3（不是专用码表，原先会被写成 0）。
- 自检新增：type1+27/28/29 的字节（`81 01 03 00 …`、`81 01 F0 00 …`、`81 01 F1 00 …`）、
  分支分类、decode→encode roundtrip。

## #107 确认框期间 active 切换 → 写入落到另一台设备

- `DeviceWriteOptions` 增 `targetToken`；`DeviceHub.currentTargetToken()` 给出当前 active 身份
  （BLE `ble:<deviceId|name>`；USB `usb:<type_serial>`）；`writeMapping` 在拿到 `snap` 后、发第一帧前
  比对 token，不同则直接返回「确认后当前设备已切换或断开，已取消写入；请重新确认目标设备后重试。」，不发任何包。
- 四个确认入口在弹窗打开时固化 token 并透传：
  `EditorPage.confirmWrite → doWrite(…, expectedTarget)`；`EditorPage.requestClose` 的「保存并关闭/发送并关闭」；
  `PresetPage.confirmApply → doApply(…, expectedTarget)`；`UsbDevicePanel.askWriteMapping → doWriteMapping(…, expectedTarget)`。
- 这样 BLE↔USB 掉线回退、自动重连、手动 `switchActive` 后，再点确认不会无备份覆盖另一台设备的 A 空间。

## #124 K3(BLE type=6) 下 16 份内置官方预置全部「不适用」

- 依据 `catalog/README.md`:每份 `.d` 的 `device=3` 与 `device=6` 两行 `{json}` 逐字节相同，16 份内置去重后只保留 `device=3`。
- `DeviceCompat.mappingFamily(6) → 3`（与 D4 USB 259 同族处理），`isMappingApplicable` 两边都先归族再比较。
  效果：K3 下 device3 的 16 份内置官方预置与 device6 的存档都适用；非 3 族（如 type4）仍不适用。
- 自检更新：`mappingFamily(6)=3`、D4 对 device3/6 都适用、K3 对 device6/device3 都适用、K3 对 device4 不适用（DeviceHub 23/23）。

## 验证

- `devecocli build` 成功；`devecocli check lint` 0 Error / 14 Warning；`devecocli check arkts` 0 error。
- 无设备自检：Xiaoyao **106/106**（+5：#98）、Macro 90、Youyan 55、Edit 92、DeviceHub **23/23**（+1）
  → 合计 **366/366**。
- 仍无真机（`devecocli device list` → No active devices）；#98 的实际键位行为、#107 的双设备切换时序、
  #124 的 K3 预置写入需真机复验。

## 未处理（如实）

第四轮审核 #99–#106、#108–#123、#125–#143（含 #143 总览）未在本轮处理；其中 #99/#100/#117 与
#99 record-count 一并属大范围协议/编辑器重做，需要专门一轮（并与本轮 #96 的测试期望重整）。
本文件不声称这些 issue 已修复；如需继续，应以 #143 的修复顺序与逐条正文为准。
