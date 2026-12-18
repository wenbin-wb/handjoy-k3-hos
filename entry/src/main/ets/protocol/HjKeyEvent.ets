/**
 * 键常量与设备原始键码归一化。
 * 逆向依据：com/handjoy/utman/beans/HjKeyEvent.java、com/handjoy/utman/hjdevice/i.java（KeyCode）。
 */

/** 内部键常量（与 APK 的 HjKeyEvent 常量一一对应） */
export class K {
  static readonly ACTION_DOWN: number = 1;
  static readonly ACTION_UP: number = 0;
  static readonly KEY_ERROR: number = -999;

  // 手柄键
  static readonly KEY_UP: number = 0;
  static readonly KEY_DOWN: number = 1;
  static readonly KEY_LEFT: number = 2;
  static readonly KEY_RIGHT: number = 3;
  static readonly KEY_A: number = 4;
  static readonly KEY_B: number = 5;
  static readonly KEY_X: number = 6;
  static readonly KEY_Y: number = 7;
  static readonly KEY_L1: number = 8;
  static readonly KEY_L2: number = 9;
  static readonly KEY_L3: number = 10;
  static readonly KEY_R1: number = 11;
  static readonly KEY_R2: number = 12;
  static readonly KEY_R3: number = 13;
  static readonly KEY_START: number = 14;
  static readonly KEY_SELECT: number = 15;

  // 功能键
  static readonly HJFUNCBTN_1: number = -1;
  static readonly HJFUNCBTN_2: number = -2;
  static readonly HJFUNCBTN_3: number = -3;
  static readonly HJFUNCBTN_4: number = -4;

  // 鼠标
  static readonly KEY_M_LEFT: number = 25;
  static readonly KEY_M_RIGHT: number = 26;
  static readonly KEY_M_MIDDLE: number = 27;
  static readonly KEY_M_WLEFT: number = 28;
  static readonly KEY_M_WRIGHT: number = 29;
  static readonly KEY_M_A: number = 30;
  static readonly KEY_M_B: number = 31;
  static readonly KEY_M_X: number = 32;
  static readonly KEY_M_Y: number = 33;
  static readonly HJMOUSE_EX1: number = 34;
  static readonly HJMOUSE_EX2: number = 35;
  static readonly HJMOUSE_EX3: number = 36;
  static readonly HJMOUSE_EX4: number = 37;
  static readonly HJMOUSE_EX5: number = 38;
  static readonly KEY_M_FUNC: number = 24;
  static readonly KEY_M_MINUS: number = 50;
  static readonly KEY_M_MUN: number = 47;
  static readonly KEY_M_SLASH: number = 48;
  static readonly KEY_M_STAR: number = 49;

  // 合成键
  static readonly KEY_LS: number = 10001;
  static readonly KEY_RS: number = 10002;
  static readonly KEY_MOUSE: number = 10003;
  static readonly KEY_TOUCH: number = 10004;
  static readonly KEY_KEY_CROSS_HANDS: number = 10005;
  static readonly KEY_KEY_CROSS_KEYBORD: number = 10006;
  static readonly KEY_M_WHEEL_UP: number = 10007;
  static readonly KEY_M_WHEEL_DOWN: number = 10008;
  /** #104：`HjKeyEvent.java:29` `KEY_KEY_CROSS_MOUSE`（新基准 1.30.3.3326 新增，交叉鼠标） */
  static readonly KEY_KEY_CROSS_MOUSE: number = 10009;
  /** #104：`HjKeyEvent.java:28` `KEY_GAME_HREO_CENTER`（原文常量名如此拼写，非本次笔误） */
  static readonly KEY_GAME_HREO_CENTER: number = 10010;

  // 键盘（KMC = keyboard mouse code）
  static readonly KMC_ESC: number = 65;
  static readonly KMC_F1: number = 66;
  static readonly KMC_F2: number = 67;
  static readonly KMC_F3: number = 68;
  static readonly KMC_F4: number = 69;
  static readonly KMC_F5: number = 70;
  static readonly KMC_F6: number = 71;
  static readonly KMC_F7: number = 72;
  static readonly KMC_F8: number = 73;
  static readonly KMC_F9: number = 74;
  static readonly KMC_F10: number = 75;
  static readonly KMC_F11: number = 76;
  static readonly KMC_F12: number = 77;
  static readonly KMC_WAVE: number = 78;
  static readonly KMC_1: number = 79;
  static readonly KMC_2: number = 80;
  static readonly KMC_3: number = 81;
  static readonly KMC_4: number = 82;
  static readonly KMC_5: number = 83;
  static readonly KMC_6: number = 84;
  static readonly KMC_7: number = 85;
  static readonly KMC_8: number = 86;
  static readonly KMC_9: number = 87;
  static readonly KMC_0: number = 88;
  static readonly KMC_MINUS: number = 89;
  static readonly KMC_PLUS: number = 90;
  static readonly KMC_BACK: number = 91;
  static readonly KMC_TAB: number = 92;
  static readonly KMC_Q: number = 93;
  static readonly KMC_W: number = 94;
  static readonly KMC_E: number = 95;
  static readonly KMC_R: number = 96;
  static readonly KMC_T: number = 97;
  static readonly KMC_Y: number = 98;
  static readonly KMC_U: number = 99;
  static readonly KMC_I: number = 100;
  static readonly KMC_O: number = 101;
  static readonly KMC_P: number = 102;
  static readonly KMC_LETF_BRACKETS: number = 103;
  static readonly KMC_RIGHT_BRACKETS: number = 104;
  static readonly KMC_BACKSLASH: number = 105;
  static readonly KMC_CAPS_LOCK: number = 106;
  static readonly KMC_A: number = 107;
  static readonly KMC_S: number = 108;
  static readonly KMC_D: number = 109;
  static readonly KMC_F: number = 110;
  static readonly KMC_G: number = 111;
  static readonly KMC_H: number = 112;
  static readonly KMC_J: number = 113;
  static readonly KMC_K: number = 114;
  static readonly KMC_L: number = 115;
  static readonly KMC_SEMICOLONS: number = 116;
  static readonly KMC_COMMA: number = 117;
  static readonly KMC_ENTER: number = 118;
  static readonly KMC_LIFT_SHIFT: number = 119;
  static readonly KMC_Z: number = 120;
  static readonly KMC_X: number = 121;
  static readonly KMC_C: number = 122;
  static readonly KMC_V: number = 123;
  static readonly KMC_B: number = 124;
  static readonly KMC_N: number = 125;
  static readonly KMC_M: number = 126;
  static readonly KMC_LIFT_ANGLE_BRACKES: number = 127;
  static readonly KMC_RIGHT_ANGLE_BRACKES: number = 128;
  static readonly KMC_QUESTION_MARK: number = 129;
  static readonly KMC_RIGHT_SHIFT: number = 130;
  static readonly KMC_LEFT_CTRL: number = 131;
  static readonly KMC_LIFT_WIN: number = 132;
  static readonly KMC_LEFT_ALT: number = 133;
  static readonly KMC_SPACE: number = 134;
  static readonly KMC_RIGHT_ALT: number = 135;
  static readonly KMC_RIGHT_WIN: number = 136;
  static readonly KMC_APPLICATION: number = 137;
  static readonly KMC_RIGHT_CTRL: number = 138;
  static readonly KMC_UP: number = 139;
  static readonly KMC_DOWN: number = 140;
  static readonly KMC_LEFT: number = 141;
  static readonly KMC_RIGHT: number = 142;
  static readonly KMC_ENTER2: number = 143;
  static readonly KMC_PRINT_SCREEN: number = 144;
  static readonly KMC_SCROLL: number = 145;
  static readonly KMC_PAUSE: number = 146;
  static readonly KMC_INSERT: number = 147;
  static readonly KMC_HOME: number = 148;
  static readonly KMC_PAGE_UP: number = 149;
  static readonly KMC_DELETE: number = 150;
  static readonly KMC_END: number = 151;
  static readonly KMC_PAGE_DOWN: number = 152;
  static readonly KMC_NUM_LOCK: number = 153;
  static readonly KMC_NUM_DIV: number = 154;
  static readonly KMC_NUM_MUL: number = 155;
  static readonly KMC_NUM_SUB: number = 156;
  static readonly KMC_NUM_ADD: number = 157;
  static readonly KMC_NUM_7: number = 158;
  static readonly KMC_NUM_8: number = 159;
  static readonly KMC_NUM_9: number = 160;
  static readonly KMC_NUM_4: number = 161;
  static readonly KMC_NUM_5: number = 162;
  static readonly KMC_NUM_6: number = 163;
  static readonly KMC_NUM_1: number = 164;
  static readonly KMC_NUM_2: number = 165;
  static readonly KMC_NUM_3: number = 166;
  static readonly KMC_NUM_0: number = 167;
  static readonly KMC_NUM_POINT: number = 168;

  // 键盘小键盘/扩展（键盘数据帧中 0xA0-0xAF 段）
  static readonly KMC_HJTT_UP: number = 204;
}

/** 把设备原始键码（帧内原始码）归一化为内部键码 */
export class HjKeyCode {
  /**
   * 设备原始码 -> 内部键码。
   * 依据 hjdevice/i.java:16-493（KeyCode.a(int)）。
   */
  static normalize(raw: number): number {
    switch (raw) {
      case 0: return 10;
      case 1: return 13;
      case 2: return 11;
      case 3: return 0;
      case 4: return 3;
      case 5: return 1;
      case 6: return 8;
      case 7: return 9;
      case 8: return 14;
      case 9: return 15;
      case 10: return 2;
      case 11: return 4;
      case 12: return 7;
      case 13: return 5;
      case 14: return 6;
      case 15: return 12;
      case 16: return 18;
      case 17: return 19;
      case 18: return 16;
      case 19: return 17;
      case 20: return 22;
      case 21: return 23;
      case 22: return 20;
      case 23: return 21;
      case 33: return -1;
      case 34: return -2;
      case 35: return -3;
      case 36: return -4;
      case 101: return 31;
      case 102: return 30;
      case 103: return 33;
      case 104: return 32;
      case 105: return 24;
      case 106: return 25;
      case 107: return 26;
      case 108: return 27;
      case 109: return 34;
      case 110: return 35;
      case 111: return 36;
      case 112: return 37;
      case 113: return 38;
      case 200: return 50;
      case 201: return 54;
      case 202: return 55;
      case 203: return 56;
      case 204: return 51;
      case 205: return 57;
      case 206: return 48;
      case 207: return 60;
      case 208: return 53;
      case 209: return 52;
      case 210: return 49;
      case 211: return 63;
      case 212: return 62;
      case 213: return 47;
      case 214: return 64;
      case 215: return 59;
      case 216: return 58;
      case 217: return 61;
      case 290: return 131;
      case 291: return 119;
      case 292: return 133;
      case 293: return 132;
      case 294: return 138;
      case 295: return 130;
      case 296: return 135;
      case 297: return 136;
      case 304: return 107;
      case 305: return 124;
      case 306: return 122;
      case 307: return 109;
      case 308: return 95;
      case 309: return 110;
      case 310: return 111;
      case 311: return 112;
      case 312: return 100;
      case 313: return 113;
      case 314: return 114;
      case 315: return 115;
      case 316: return 126;
      case 317: return 125;
      case 318: return 101;
      case 319: return 102;
      case 320: return 93;
      case 321: return 96;
      case 322: return 108;
      case 323: return 97;
      case 324: return 99;
      case 325: return 123;
      case 326: return 94;
      case 327: return 121;
      case 328: return 98;
      case 329: return 120;
      case 330: return 79;
      case 331: return 80;
      case 332: return 81;
      case 333: return 82;
      case 334: return 83;
      case 335: return 84;
      case 336: return 85;
      case 337: return 86;
      case 338: return 87;
      case 339: return 88;
      case 340: return 118;
      case 341: return 65;
      case 342: return 91;
      case 343: return 92;
      case 344: return 134;
      case 345: return 89;
      case 346: return 90;
      case 347: return 103;
      case 348: return 104;
      case 349: return 105;
      case 351: return 116;
      case 352: return 117;
      case 353: return 78;
      case 354: return 127;
      case 355: return 128;
      case 356: return 129;
      case 357: return 106;
      case 358: return 66;
      case 359: return 67;
      case 360: return 68;
      case 361: return 69;
      case 362: return 70;
      case 363: return 71;
      case 364: return 72;
      case 365: return 73;
      case 366: return 74;
      case 367: return 75;
      case 368: return 76;
      case 369: return 77;
      case 370: return 144;
      case 371: return 145;
      case 372: return 146;
      case 373: return 147;
      case 374: return 148;
      case 375: return 149;
      case 376: return 150;
      case 377: return 151;
      case 378: return 152;
      case 379: return 142;
      case 380: return 141;
      case 381: return 140;
      case 382: return 139;
      case 383: return 153;
      case 384: return 154;
      case 385: return 155;
      case 386: return 156;
      case 387: return 157;
      case 388: return 143;
      case 389: return 164;
      case 390: return 165;
      case 391: return 166;
      case 392: return 161;
      case 393: return 162;
      case 394: return 163;
      case 395: return 158;
      case 396: return 159;
      case 397: return 160;
      case 398: return 167;
      case 399: return 168;
      case 401: return 137;
      case 404: return 169;
      case 405: return 170;
      case 406: return 171;
      case 407: return 172;
      case 408: return 173;
      case 409: return 174;
      case 410: return 175;
      // #104：k.java:363-381（1.30.3.3326 新基准）raw 415-424 → 内部 180-189（Ctrl/Alt+QWERT）
      case 415: return 185;
      case 416: return 186;
      case 417: return 187;
      case 418: return 188;
      case 419: return 189;
      case 420: return 180;
      case 421: return 181;
      case 422: return 182;
      case 423: return 183;
      case 424: return 184;
      case 508: return 14;
      case 509: return 15;
      case 510: return 6;
      case 511: return 7;
      case 512: return 4;
      case 513: return 5;
      case 514: return 11;
      case 515: return 12;
      case 516: return 201;
      case 517: return 200;
      case 518: return 204;
      case 519: return 2;
      case 520: return 1;
      case 521: return 3;
      case 522: return 8;
      case 523: return 9;
      case 525: return 202;
      case 526: return 203;
      case 600: return 14;
      case 601: return -2;
      case 602: return -4;
      case 603: return 6;
      case 604: return 5;
      case 605: return 7;
      case 606: return 4;
      case 607: return 13;
      case 608: return 10;
      case 609: return 8;
      case 610: return 9;
      case 617: return -3;
      case 618: return 15;
      case 619: return -1;
      case 620: return 0;
      case 621: return 1;
      case 622: return 2;
      case 623: return 3;
      case 624: return 11;
      case 625: return 12;
      case 650: return 110;
      case 651: return 111;
      case 652: return 124;
      case 653: return 123;
      case 654: return 122;
      case 655: return 121;
      case 656: return 120;
      case 657: return 119;
      case 658: return 95;
      case 659: return 94;
      case 660: return 93;
      case 661: return 92;
      case 662: return 106;
      case 663: return 107;
      case 664: return 108;
      case 665: return 109;
      case 666: return 78;
      case 667: return 79;
      case 668: return 80;
      case 669: return 81;
      case 670: return 82;
      case 671: return 83;
      case 672: return 97;
      case 673: return 96;
      case 674: return 131;
      case 675: return 132;
      case 676: return 133;
      case 677: return 134;
      default:
        return -999;
    }
  }

  /** 内部键码 -> 可读名称（用于监视页展示） */
  static nameOf(code: number): string {
    const table: Map<number, string> = HjKeyCode.NAMES;
    const n: string | undefined = table.get(code);
    return n === undefined ? `#${code}` : n;
  }

  private static readonly NAMES: Map<number, string> = HjKeyCode.buildNames();

  private static buildNames(): Map<number, string> {
    const m: Map<number, string> = new Map<number, string>();
    m.set(0, '方向-上');
    m.set(1, '方向-下');
    m.set(2, '方向-左');
    m.set(3, '方向-右');
    m.set(4, 'A');
    m.set(5, 'B');
    m.set(6, 'X');
    m.set(7, 'Y');
    m.set(8, 'L1');
    m.set(9, 'L2');
    m.set(10, 'L3');
    m.set(11, 'R1');
    m.set(12, 'R2');
    m.set(13, 'R3');
    m.set(14, 'START');
    m.set(15, 'SELECT');
    m.set(-1, '功能键1');
    m.set(-2, '功能键2');
    m.set(-3, '功能键3');
    m.set(-4, '功能键4');
    m.set(24, '鼠标功能键');
    m.set(25, '鼠标左键');
    m.set(26, '鼠标右键');
    m.set(27, '鼠标中键');
    m.set(28, '滚轮左');
    m.set(29, '滚轮右');
    m.set(30, '侧键A');
    m.set(31, '侧键B');
    m.set(32, '侧键X');
    m.set(33, '侧键Y');
    m.set(34, '鼠标扩展1');
    m.set(35, '鼠标扩展2');
    m.set(36, '鼠标扩展3');
    m.set(37, '鼠标扩展4');
    m.set(38, '鼠标扩展5');
    m.set(47, '小键盘/');
    m.set(48, '小键盘/');
    m.set(49, '小键盘*');
    m.set(50, '小键盘-');
    m.set(51, '小键盘上');
    m.set(52, '小键盘左');
    m.set(53, '小键盘右');
    m.set(54, '小键盘下');
    m.set(55, '小键盘6');
    m.set(56, '小键盘7');
    m.set(57, '小键盘8');
    m.set(58, '小键盘3');
    m.set(59, '小键盘4');
    m.set(60, '小键盘5');
    m.set(61, '小键盘2');
    m.set(62, '小键盘1');
    m.set(63, '小键盘0');
    m.set(64, '小键盘回车');
    m.set(65, 'Esc');
    m.set(66, 'F1'); m.set(67, 'F2'); m.set(68, 'F3'); m.set(69, 'F4');
    m.set(70, 'F5'); m.set(71, 'F6'); m.set(72, 'F7'); m.set(73, 'F8');
    m.set(74, 'F9'); m.set(75, 'F10'); m.set(76, 'F11'); m.set(77, 'F12');
    m.set(78, '~');
    m.set(79, '1'); m.set(80, '2'); m.set(81, '3'); m.set(82, '4'); m.set(83, '5');
    m.set(84, '6'); m.set(85, '7'); m.set(86, '8'); m.set(87, '9'); m.set(88, '0');
    m.set(89, '-'); m.set(90, '='); m.set(91, 'Backspace'); m.set(92, 'Tab');
    m.set(93, 'Q'); m.set(94, 'W'); m.set(95, 'E'); m.set(96, 'R'); m.set(97, 'T');
    m.set(98, 'Y'); m.set(99, 'U'); m.set(100, 'I'); m.set(101, 'O'); m.set(102, 'P');
    m.set(103, '['); m.set(104, ']'); m.set(105, '\\'); m.set(106, 'CapsLock');
    m.set(107, 'A'); m.set(108, 'S'); m.set(109, 'D'); m.set(110, 'F'); m.set(111, 'G');
    m.set(112, 'H'); m.set(113, 'J'); m.set(114, 'K'); m.set(115, 'L');
    m.set(116, ';'); m.set(117, ','); m.set(118, 'Enter'); m.set(119, '左Shift');
    m.set(120, 'Z'); m.set(121, 'X'); m.set(122, 'C'); m.set(123, 'V'); m.set(124, 'B');
    m.set(125, 'N'); m.set(126, 'M'); m.set(127, '<'); m.set(128, '>'); m.set(129, '/');
    m.set(130, '右Shift'); m.set(131, '左Ctrl'); m.set(132, '左Win'); m.set(133, '左Alt');
    m.set(134, '空格'); m.set(135, '右Alt'); m.set(136, '右Win'); m.set(137, '菜单键');
    m.set(138, '右Ctrl'); m.set(139, '↑'); m.set(140, '↓'); m.set(141, '←'); m.set(142, '→');
    m.set(143, '小键盘Enter'); m.set(144, 'PrintScreen'); m.set(145, 'ScrollLock');
    m.set(146, 'Pause'); m.set(147, 'Insert'); m.set(148, 'Home'); m.set(149, 'PageUp');
    m.set(150, 'Delete'); m.set(151, 'End'); m.set(152, 'PageDown');
    m.set(153, 'NumLock'); m.set(154, '小键盘/'); m.set(155, '小键盘*'); m.set(156, '小键盘-');
    m.set(157, '小键盘+'); m.set(158, '小键盘7'); m.set(159, '小键盘8'); m.set(160, '小键盘9');
    m.set(161, '小键盘4'); m.set(162, '小键盘5'); m.set(163, '小键盘6');
    m.set(164, '小键盘1'); m.set(165, '小键盘2'); m.set(166, '小键盘3'); m.set(167, '小键盘0');
    m.set(168, '小键盘.');
    // win 组合键（alb.java:336-345：169=winA … 175=winG；i.java normalize 404-408 → 169-173）。
    // 171 = winC，是「连续点击 → 开关键（全局）」未设置时的默认键（GlobalConfigBean.java:11-16 的 0→171）
    m.set(169, 'winA'); m.set(170, 'winB'); m.set(171, 'winC'); m.set(172, 'winD');
    m.set(173, 'winE'); m.set(174, 'winF'); m.set(175, 'winG');
    // #104（B1 复核）：ajo.java:351-354 新基准 176/177 = H1/H2（raw 176/177 → 内部 -115/-116 已在 normalize 有）
    m.set(176, 'H1'); m.set(177, 'H2');
    // #104：ajo.java:357-376（1.30.3.3326 新基准）180-189 = Ctrl/Alt+QWERT 组合键名称
    m.set(180, 'CtrlQ'); m.set(181, 'CtrlW'); m.set(182, 'CtrlE'); m.set(183, 'CtrlR'); m.set(184, 'CtrlT');
    m.set(185, 'AltQ'); m.set(186, 'AltW'); m.set(187, 'AltE'); m.set(188, 'AltR'); m.set(189, 'AltT');
    m.set(10001, '左摇杆');
    m.set(10002, '右摇杆');
    m.set(10003, '鼠标移动');
    m.set(10004, '触摸');
    m.set(10005, '交叉手');
    m.set(10006, '交叉键盘');
    m.set(10007, '滚轮上');
    m.set(10008, '滚轮下');
    // #104：HjKeyEvent.java:28-29（新基准新增）
    m.set(10009, '交叉鼠标');
    m.set(10010, '游戏中心');
    return m;
  }
}

/**
 * CJCZ（刺激战场）键位槽的 page/code 编解码。
 * 逆向依据：com/handjoy/utman/hjdevice/i.java:502-554, 556-644。
 * - K3（deviceType=6）与「King 系」使用表 a（`i.java#c()` + `a()`）
 * - Kmax（deviceType=3）使用表 b（`i.java#d()` + `a()`）
 * - 合成键回退（#7）：两套表都适用——
 *   - 内部键 -> (page,code)：表未命中且 10000<=code<10100 → [6, code-10000]，否则 [255,255]（i.java:502-533）；
 *   - (page,code) -> 内部键：表未命中且 page===6 → 10000+code，否则 -999（i.java:625-643）。
 */
export class HjCjzcCode {
  /** 内部键码 -> [page, code]；两套表都查，未命中且 10000<=code<10100 → [6, code-10000]，否则 [255,255] */
  static toPageCode(code: number, kingFamily: boolean): Array<number> {
    const table: Map<number, Array<number>> = kingFamily ? HjCjzcCode.TABLE_KING : HjCjzcCode.TABLE_KMAX;
    const hit: Array<number> | undefined = table.get(code);
    if (hit !== undefined) {
      // 表内命中优先（如 10020 → [7,0]，不会再走 page 6 回退）
      return hit;
    }
    // i.java:511-521（表 b）/ 523-533（表 a）：未命中时 10000..10099 → page 6
    if (code >= 10000 && code < 10100) {
      return [6, code - 10000];
    }
    return [255, 255];
  }

  /** [page, code] -> 内部键码；表未命中且 page===6 → 10000+code，否则 -999 */
  static fromPageCode(page: number, code: number, kingFamily: boolean): number {
    const table: Map<number, Array<number>> = kingFamily ? HjCjzcCode.TABLE_KING : HjCjzcCode.TABLE_KMAX;
    let found: number = -999;
    table.forEach((v: Array<number>, k: number) => {
      if (v[0] === page && v[1] === code && found === -999) {
        found = k;
      }
    });
    if (found !== -999) {
      return found;
    }
    // i.java:625-633（表 a）/ 635-643（表 b）：page 6 的 code 即合成键 10000+code
    if (page === 6) {
      return 10000 + code;
    }
    return -999;
  }

  /** 表 a：`i.java#c()` 的显式条目 + `a()` 的补充条目 */
  private static readonly TABLE_KING: Map<number, Array<number>> = HjCjzcCode.buildKing();

  /** 表 b：`i.java#d()` = 修饰键 + HID usage 反查 + `a()` 补充 */
  private static readonly TABLE_KMAX: Map<number, Array<number>> = HjCjzcCode.buildKmax();

  private static commonAdd(m: Map<number, Array<number>>): void {
    m.set(25, [4, 1]);
    m.set(26, [4, 2]);
    m.set(27, [4, 4]);
    m.set(34, [4, 8]);
    m.set(35, [4, 16]);
    m.set(36, [4, 32]);
    m.set(37, [4, 64]);
    m.set(38, [4, 128]);
    m.set(28, [5, 1]);
    m.set(29, [5, 255]);
    m.set(10020, [7, 0]);
  }

  private static buildKing(): Map<number, Array<number>> {
    const m: Map<number, Array<number>> = new Map<number, Array<number>>();
    m.set(78, [0, 1]);
    m.set(79, [0, 2]);
    m.set(80, [0, 4]);
    m.set(81, [0, 8]);
    m.set(82, [0, 16]);
    m.set(83, [0, 32]);
    m.set(92, [1, 8]);
    m.set(93, [1, 4]);
    m.set(94, [1, 2]);
    m.set(95, [1, 1]);
    m.set(96, [0, 128]);
    m.set(97, [0, 64]);
    m.set(106, [1, 16]);
    m.set(107, [1, 32]);
    m.set(108, [1, 64]);
    m.set(109, [1, 128]);
    m.set(110, [2, 1]);
    m.set(111, [2, 2]);
    m.set(119, [2, 128]);
    m.set(120, [2, 64]);
    m.set(121, [2, 32]);
    m.set(122, [2, 16]);
    m.set(123, [2, 8]);
    m.set(124, [2, 4]);
    m.set(131, [3, 1]);
    m.set(132, [3, 2]);
    m.set(133, [3, 4]);
    m.set(134, [3, 8]);
    m.set(-999, [255, 255]);
    HjCjzcCode.commonAdd(m);
    return m;
  }

  private static buildKmax(): Map<number, Array<number>> {
    const m: Map<number, Array<number>> = new Map<number, Array<number>>();
    m.set(131, [1, 1]);
    m.set(119, [1, 2]);
    m.set(133, [1, 4]);
    m.set(132, [1, 8]);
    m.set(138, [1, 16]);
    m.set(130, [1, 32]);
    m.set(135, [1, 64]);
    m.set(136, [1, 128]);
    // i.java: for (i=0..127) { a2 = a(i+300); if != -999 → (0, i) }
    for (let usage = 0; usage < 128; usage++) {
      const code: number = HjKeyCode.normalize(usage + 300);
      if (code !== K.KEY_ERROR && !m.has(code)) {
        m.set(code, [0, usage]);
      }
    }
    HjCjzcCode.commonAdd(m);
    return m;
  }
}
