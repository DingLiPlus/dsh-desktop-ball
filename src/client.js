// DSH desktop status ball — Client half.
//
// Registers the settings form on the package detail page: DSH 0.4's
// `plugins.bundle.config` slot (Settings tab) and the `dsh-desktop-ball` row's
// `plugins.row.config` slot for older clients. The visual controls talk to the
// Host through the settings mirror; every save is a path operation fenced by a
// revision.
window.__ModuleLoader__.load({
  id: '@dingniuniu/dsh-desktop-ball',
  factory(require) {
    const React = require('react');
    const h = React.createElement;
    const { useCallback, useEffect, useId, useRef, useState } = React;
    const ReactDOM = (() => {
      try { return require('react-dom'); } catch { return null; }
    })();

    const NS = 'desktopBallSettings';
    const BUNDLE_NAME = '@dingniuniu/dsh-desktop-ball';
    const CONFIG_ID = 'dsh-desktop-ball';
    const ROW_KEY = BUNDLE_NAME + '#' + CONFIG_ID;
    const FIELDS = ['size', 'opacity', 'showCount', 'edgeSnap', 'showBubble', 'reminderEnabled', 'notifyWaiting', 'notifyError', 'notifyCompleted', 'reminderDuration', 'waitForInteraction', 'soundEnabled', 'soundWaiting', 'soundError', 'soundCompleted'];
    const DEFAULTS = Object.freeze({
      size: 50, opacity: 0.6, showCount: true, edgeSnap: true, showBubble: true,
      reminderEnabled: true, notifyWaiting: true, notifyError: true, notifyCompleted: true,
      reminderDuration: 10,
      waitForInteraction: false, soundEnabled: false,
      soundWaiting: 'soft', soundError: 'alert', soundCompleted: 'ding',
    });
    const AUTO_SAVE_DELAY_MS = 250;
    const SOUND_PREVIEW_BASE = '/__dsh/desktop-ball/sounds/';

    const zh = {
      summary: '调整 DSH 悬浮球外观、贴边竖条、通知徽标、通知浮窗、通知类型与自动收起时长。',
      brandTitle: 'DSH 桌面悬浮球',
  intro: '修改会自动保存并立即应用，无需重载插件。会话标题只在本机浮窗内存中显示，不写入日志。',
      sizeLabel: '悬浮球直径',
      sizeHint: '范围 48–96 DIP，默认 50。',
      sizeValue: '{value} DIP',
      opacityLabel: '不透明度',
      opacityHint: '同步控制悬浮球、贴边竖条与整张通知浮窗，范围 30%–100%，默认 60%；指针移入后恢复实心。靠边后的透明底通知徽标保持清晰，不随透明度变淡。',
      opacityValue: '{value}%',
      countLabel: '显示通知数',
      countHint: '悬浮球在右上角显示通知数量；靠边收成细条后，改为在朝屏幕内侧的一边显示一枚与细条同向的透明底徽标：纤细的透亮胶囊描边，内部完全透明，白字保持直立并沿细条方向排列，只显示数量数字（如「2」；左右侧条逐位竖排，顶部横条横向排列），以深色投影保持清晰。只统计通知，运行中的任务不计入；为 0 时隐藏，超过 99 显示 99+，徽标保持清晰不随透明度变淡。悬停展开浮窗时通知数直接显示在浮窗中，徽标暂时让位，收起后恢复。',
      edgeSnapLabel: '靠边吸附',
      edgeSnapHint: '把悬浮球拖近屏幕左边缘、右边缘或顶部边缘，靠近时出现引导光轨，松手吸附并收成极细的液态玻璃细条：左右两侧竖直，顶部横向，默认直径下约 6 DIP 粗。整条颜色随任务状态变化：空闲烟蓝、思考钴蓝、执行工具青绿、子代理靛紫、等待琥珀、出错绯红，并以流光或呼吸光提示节奏。有通知时，朝屏幕内侧会浮现一枚小巧的透明底描边徽标；浮窗与细条相距 16 DIP。悬停可展开浮窗，拖动细条时浮窗立即收起，拖离边缘恢复为悬浮球。关闭后悬浮球可自由停留在任意位置。',
      bubbleLabel: '悬停气泡',
      bubbleHint: '鼠标停在悬浮球、贴边竖条或旁边的透明底数字徽标上约 0.25 秒后显示可点击的浮窗；徽标本身保持鼠标穿透，悬浮它也会展开浮窗。不用固定也能直接交互，点关闭按钮左侧的图钉图标可保持展开（固定后图钉变蓝）。关闭后仍可单击悬浮球或竖条打开列表、双击唤回 DSH。',
      reminderLabel: '通知浮窗',
      reminderHint: '有新通知时自动展开可点击列表，并在底部显示关闭倒计时；关闭后仍可悬停或单击查看、点关闭按钮左侧的图钉图标保持展开与双击唤回。',
      waitingLabel: '等待确认 / 回答',
      waitingHint: '会话需要你确认或回答时发出通知。',
      errorLabel: '任务出错',
      errorHint: '会话出错时发出通知，直到下一次运行开始才解除底层错误状态；点击该会话打开或一键清零可提前解除提醒。',
      completedLabel: '任务完成',
      completedHint: '仅当一轮任务成功完成时发出通知；打开该会话或点「一键清零」后移除。',
      durationLabel: '自动收起',
      durationHint: '自动通知时在浮窗底部显示关闭倒计时；悬停、键盘操作、滚动列表或菜单展开时暂停计时；超时只收起，不视为已处理。',
      duration5: '5 秒',
      duration10: '10 秒',
      duration20: '20 秒',
      duration30: '30 秒',
      durationNever: '不自动收起',
      sectionAppearance: '外观',
      sectionReminder: '通知浮窗',
      sectionSound: '提示音',
      waitForInteractionLabel: '等我操作后再自动关闭',
      waitForInteractionHint: '开启后，通知浮窗弹出时不会立刻开始倒计时；检测到系统里有鼠标或键盘活动后才开始倒计时，没有操作就一直保持展开。',
      soundEnabledLabel: '启用提示音',
      soundEnabledHint: '出现等待确认、任务出错、任务完成三类通知时播放各自的提示音；关闭后静音。',
      soundWaitingLabel: '等待确认 / 回答',
      soundErrorLabel: '任务出错',
      soundCompletedLabel: '任务完成',
      soundOptionNone: '静音',
      soundOptionSoft: '柔和',
      soundOptionCrisp: '清脆',
      soundOptionDing: '叮咚',
      soundOptionAlert: '提醒',
      preview: '试听',
      previewNamed: '试听：{name}',
      previewFailed: '无法播放试听，请检查系统声音输出。',
      saving: '正在保存…',
      pending: '正在自动保存…',
      saved: '已自动保存并生效。',
      saveFailed: '保存失败，请修改任意选项重试。',
      reset: '恢复默认',
      resetDefaults: '恢复全部默认设置',
      loading: '正在读取配置…',
      unavailable: '配置暂不可用。请确认插件已启用，然后重新打开本页。',
      readonly: '当前配置为只读。',
    };

    const en = {
      summary: 'Adjust the desktop ball, edge rail, notification badge, notification panel, notification types and auto-collapse time.',
      brandTitle: 'DSH Desktop Ball',
  intro: 'Changes are saved and applied automatically without reloading. Session titles stay in local overlay memory and are never logged.',
      sizeLabel: 'Ball diameter',
      sizeHint: '48–96 DIP, default 50.',
      sizeValue: '{value} DIP',
      opacityLabel: 'Opacity',
      opacityHint: 'Controls the ball, edge rail and the entire notification panel together: 30%–100%, default 60%. Hovering makes them solid. The transparent notification text beside the rail stays crisp regardless of opacity.',
      opacityValue: '{value}%',
      countLabel: 'Show notification count',
      countHint: 'The ball shows its count at the top-right. When docked, the count moves into a ghost badge on the desktop-facing side of the rail, aligned with its direction: a slender luminous capsule outline with a completely transparent interior and upright white digits centered top-to-bottom. The badge shows only the number (for example, "2"; multi-digit counts stack vertically), kept readable by a dark shadow. Only notifications count, never running tasks. Hidden at zero; above 99 appears as 99+. The badge stays crisp regardless of opacity. While the hover panel is open, the panel shows the count itself and the side badge yields until the panel closes.',
      edgeSnapLabel: 'Edge snapping',
      edgeSnapHint: 'Drag the ball near the left, right or top edge of the screen to reveal a guide light; release to dock and fold it into an ultra-slender liquid-glass rail (about 6 DIP thick at the default ball size): vertical on either side and horizontal along the top. Its whole color follows task state: smoky blue when idle, cobalt while thinking, teal for tools, violet for subagents, amber while waiting and crimson on error, with flowing or pulsing light for rhythm. With notifications, a small transparent outlined badge appears on the inner side; the hover panel sits 16 DIP away. Hover to expand it, and dragging the rail immediately dismisses the panel before restoring the ball away from an edge. When off, the ball stays anywhere.',
      bubbleLabel: 'Hover bubble',
      bubbleHint: 'Show a clickable panel after hovering the ball, the edge rail or its transparent number badge for about 0.25 s. The badge itself stays click-through, yet resting on it opens the panel. The panel is interactive without pinning; click the pushpin icon just left of the close button to keep it open (it turns blue while pinned). Single-click opening and double-click return still work when off.',
      reminderLabel: 'Notification panel',
      reminderHint: 'Automatically show a clickable list for new notifications, with a closing countdown in the footer. When off, hover or click the ball to inspect, click the pushpin icon left of the close button to keep the panel open, or double-click to return.',
      waitingLabel: 'Waiting for confirmation / answer',
      waitingHint: 'Notify when a session needs your confirmation or answer.',
      errorLabel: 'Task error',
      errorHint: 'Notify on a session error; the underlying error state stays until the next run starts. Opening that session or clear-all dismisses the reminder early.',
      completedLabel: 'Task completed',
      completedHint: 'Notify only when a turn completes successfully; opening the session or choosing Clear all dismisses it.',
      durationLabel: 'Auto-collapse',
      durationHint: 'Automatic notifications show a closing countdown in the footer. Hovering, keyboard focus, scrolling or an open menu pauses the timer. Collapsing is not the same as resolving.',
      duration5: '5 seconds',
      duration10: '10 seconds',
      duration20: '20 seconds',
      duration30: '30 seconds',
      durationNever: 'Never auto-collapse',
      sectionAppearance: 'Appearance',
      sectionReminder: 'Notification panel',
      sectionSound: 'Sound',
      waitForInteractionLabel: 'Wait for me before auto-closing',
      waitForInteractionHint: 'When on, an automatic notification panel does not start its close countdown until a system mouse or keyboard input is detected; it stays open until then.',
      soundEnabledLabel: 'Enable notification sounds',
      soundEnabledHint: 'Play a distinct sound for waiting-for-input, task-error and task-completed notifications; silent when off.',
      soundWaitingLabel: 'Waiting for confirmation / answer',
      soundErrorLabel: 'Task error',
      soundCompletedLabel: 'Task completed',
      soundOptionNone: 'None',
      soundOptionSoft: 'Soft',
      soundOptionCrisp: 'Crisp',
      soundOptionDing: 'Ding',
      soundOptionAlert: 'Alert',
      preview: 'Play',
      previewNamed: 'Preview: {name}',
      previewFailed: 'Could not play the preview. Check your audio output.',
      saving: 'Saving…',
      pending: 'Saving automatically…',
      saved: 'Saved automatically and applied.',
      saveFailed: 'Save failed. Change any option to try again.',
      reset: 'Restore defaults',
      resetDefaults: 'Restore all default settings',
      loading: 'Loading configuration…',
      unavailable: 'Configuration is unavailable. Make sure the plugin is enabled, then reopen this page.',
      readonly: 'Configuration is read-only.',
    };

    const WHALE_PATH = 'M48.8354 10.0479C48.3232 9.79199 48.1025 10.2798 47.8032 10.5278C47.7007 10.6079 47.6143 10.7119 47.5273 10.8076C46.7793 11.624 45.9048 12.1597 44.7622 12.0957C43.0923 12 41.666 12.5356 40.4058 13.8398C40.1377 12.2319 39.2476 11.272 37.8926 10.6558C37.1836 10.3359 36.4668 10.0156 35.9702 9.31982C35.6235 8.82373 35.5293 8.27197 35.356 7.72754C35.2456 7.3999 35.1353 7.06396 34.7651 7.00781C34.3633 6.94385 34.2056 7.2876 34.0479 7.57568C33.418 8.75195 33.1733 10.0479 33.1973 11.3599C33.2524 14.312 34.4736 16.6641 36.8999 18.3359C37.1758 18.5278 37.2466 18.7197 37.1597 19C36.9946 19.5757 36.7974 20.1357 36.624 20.7119C36.5137 21.0801 36.3486 21.1597 35.9624 21C34.6309 20.4321 33.481 19.5918 32.4644 18.5757C30.7393 16.8721 29.1792 14.9917 27.2334 13.52C26.7764 13.1758 26.3193 12.856 25.8467 12.5518C23.8618 10.584 26.1069 8.96777 26.627 8.77588C27.1704 8.57568 26.8159 7.8877 25.0591 7.896C23.3022 7.90381 21.6953 8.50391 19.647 9.30371C19.3477 9.42383 19.0322 9.51172 18.7095 9.58398C16.8501 9.22363 14.9199 9.14355 12.9033 9.37598C9.10596 9.80762 6.07275 11.6396 3.84326 14.7681C1.16455 18.5278 0.53418 22.7998 1.30664 27.2559C2.11768 31.9521 4.46582 35.8398 8.07373 38.8799C11.8159 42.0322 16.1255 43.5762 21.041 43.2803C24.0269 43.104 27.3516 42.6963 31.1016 39.4561C32.0469 39.936 33.0396 40.1279 34.686 40.272C35.9546 40.3921 37.1758 40.208 38.1211 40.0078C39.6021 39.688 39.4995 38.2881 38.9639 38.0322C34.623 35.9678 35.5762 36.8081 34.71 36.1279C36.9155 33.4639 40.2402 30.6958 41.54 21.728C41.6426 21.0161 41.5557 20.5679 41.54 19.9917C41.5322 19.6396 41.6108 19.5039 42.0049 19.4639C43.0923 19.3359 44.1479 19.0317 45.1167 18.4878C47.9292 16.9199 49.064 14.3438 49.3315 11.2559C49.3711 10.7837 49.3237 10.2959 48.8354 10.0479ZM24.3262 37.8398C20.1196 34.4639 18.0791 33.3521 17.2358 33.3999C16.4482 33.4482 16.5898 34.3682 16.7632 34.9678C16.9443 35.5601 17.1812 35.9683 17.5117 36.4878C17.7402 36.832 17.8979 37.3442 17.2832 37.728C15.9282 38.584 13.5728 37.4399 13.4624 37.3838C10.7207 35.7358 8.42822 33.5601 6.81348 30.584C5.25342 27.7197 4.34766 24.6479 4.19775 21.3677C4.1582 20.5757 4.38672 20.2959 5.15869 20.1519C6.17529 19.96 7.22314 19.9199 8.23926 20.0718C12.5327 20.7119 16.1885 22.6719 19.2529 25.7759C21.002 27.5439 22.3252 29.6558 23.6885 31.7202C25.1377 33.9121 26.6978 36 28.6831 37.7119C29.3843 38.312 29.9434 38.7681 30.479 39.104C28.8643 39.2881 26.1699 39.3281 24.3262 37.8398ZM26.3433 24.6001C26.3433 24.248 26.6191 23.9678 26.9658 23.9678C27.0444 23.9678 27.1152 23.9839 27.1782 24.0078C27.2651 24.04 27.3438 24.0879 27.4067 24.1602C27.5171 24.272 27.5801 24.4321 27.5801 24.6001C27.5801 24.9521 27.3042 25.2319 26.9575 25.2319C26.6108 25.2319 26.3433 24.9521 26.3433 24.6001ZM32.6064 27.8799C32.2046 28.0479 31.8027 28.1919 31.4165 28.208C30.8179 28.2397 30.1641 27.9922 29.8096 27.688C29.2583 27.2158 28.8643 26.9521 28.6987 26.1279C28.6279 25.7759 28.6675 25.2319 28.7305 24.9199C28.8721 24.248 28.7144 23.8159 28.2495 23.4238C27.8716 23.104 27.3911 23.0161 26.8633 23.0161C26.666 23.0161 26.4849 22.9277 26.3511 22.856C26.1304 22.7441 25.9492 22.4639 26.1226 22.1201C26.1777 22.0078 26.4458 21.7358 26.5088 21.688C27.2256 21.272 28.0527 21.4077 28.8169 21.7197C29.5259 22.0161 30.0615 22.5601 30.834 23.3281C31.6216 24.2559 31.7632 24.5117 32.2124 25.208C32.5669 25.752 32.8901 26.312 33.1104 26.9521C33.2446 27.3521 33.0713 27.6802 32.6064 27.8799Z';

const CSS = [
      '.dsb-root{display:flex;flex-direction:column;gap:12px;max-width:680px;color:var(--dsw-alias-label-primary);font-size:13px;line-height:1.5}',
      '.dsb-intro{margin:0;font-size:12px;color:var(--dsw-alias-label-tertiary)}',
      '.dsb-brand{display:flex;align-items:center;gap:8px;margin:0}',
      '.dsb-brand svg{width:18px;height:18px;flex:none}',
      '.dsb-brand span{font-size:13px;font-weight:600;letter-spacing:.2px}',
      '.dsb-brand-bar{height:2px;border-radius:1px;background:linear-gradient(90deg,#4BB0FF,#9CCBFF);opacity:.85}',
      '.dsb-rows{border-top:0.5px solid var(--dsw-alias-border-l2)}',
      '.dsb-section{margin-top:8px}',
      '.dsb-section-title{margin:0 0 2px;font-size:12px;font-weight:600;letter-spacing:.3px;color:var(--dsw-alias-label-secondary)}',
      '.dsb-row{display:flex;align-items:flex-start;justify-content:space-between;gap:24px;padding:14px 0;border-bottom:0.5px solid var(--dsw-alias-border-l2)}',
      '.dsb-text{flex:1;min-width:0}',
      '.dsb-label{display:block;margin:0;font-size:13px;font-weight:500;color:var(--dsw-alias-label-primary)}',
      '.dsb-hint{margin:4px 0 0;font-size:12px;color:var(--dsw-alias-label-tertiary)}',
      '.dsb-control{display:flex;align-items:center;gap:10px;flex:none}',
      '.dsb-range{width:150px;accent-color:var(--dsw-alias-brand-primary);cursor:pointer}',
      '.dsb-range:disabled{opacity:.5;cursor:default}',
      '.dsb-select{display:inline-flex;align-items:center;justify-content:space-between;gap:8px;height:30px;min-width:122px;padding:0 8px 0 10px;border-radius:8px;border:1px solid var(--dsw-alias-border-l2);background:var(--dsw-alias-bg-layer-2);color:var(--dsw-alias-label-primary);font-size:12px;line-height:1;cursor:pointer;text-align:left}',
      '.dsb-select:hover:not(:disabled){border-color:var(--dsw-alias-border-l3)}',
      '.dsb-select:focus-visible{outline:2px solid var(--dsw-alias-brand-primary);outline-offset:1px}',
      '.dsb-select:disabled{opacity:.45;cursor:default}',
      '.dsb-chevron{width:12px;height:12px;flex:none;color:var(--dsw-alias-label-tertiary);transition:transform .12s ease}',
      '.dsb-select[aria-expanded="true"] .dsb-chevron{transform:rotate(180deg)}',
      '.dsb-menu{position:fixed;z-index:10000;box-sizing:border-box;display:flex;flex-direction:column;gap:1px;padding:4px;border-radius:10px;border:1px solid rgba(128,128,128,.28);background:var(--dsw-alias-bg-layer-2);color:var(--dsw-alias-label-primary);box-shadow:0 10px 28px rgba(0,0,0,.28),0 2px 6px rgba(0,0,0,.16)}',
      '.dsb-option{display:flex;align-items:center;justify-content:space-between;gap:18px;height:32px;padding:0 8px 0 10px;border-radius:6px;font-size:12px;line-height:1;white-space:nowrap;cursor:pointer;color:inherit}',
      '.dsb-option[data-active="true"]{background:var(--dsb-opt-hover,rgba(128,128,128,.16))}',
      '.dsb-option[aria-selected="true"]{background:#2563eb;color:#fff;font-weight:500}',
      '.dsb-check{width:13px;height:13px;flex:none}',
      '.dsb-option-mark{width:13px;height:13px;flex:none}',
      '.dsb-preview{display:inline-flex;align-items:center;justify-content:center;gap:4px;height:30px;padding:0 9px;border-radius:8px;border:1px solid var(--dsw-alias-border-l2);background:transparent;color:var(--dsw-alias-label-secondary);font-size:12px;line-height:1;cursor:pointer;flex:none}',
      '.dsb-preview:hover:not(:disabled){background:var(--dsw-alias-interactive-bg-hover);color:var(--dsw-alias-label-primary)}',
      '.dsb-preview:focus-visible{outline:2px solid var(--dsw-alias-brand-primary);outline-offset:2px}',
      '.dsb-preview:disabled{opacity:.4;cursor:default}',
      '.dsb-preview[data-playing="true"]{border-color:var(--dsw-alias-brand-primary);color:var(--dsw-alias-brand-primary)}',
      '.dsb-preview svg{width:13px;height:13px;flex:none}',
      '.dsb-preview-error{margin:6px 0 0;font-size:12px;color:var(--dsw-alias-state-error-primary)}',
      '.dsb-value{min-width:62px;text-align:right;font-size:12px;font-variant-numeric:tabular-nums;color:var(--dsw-alias-label-secondary)}',
      '.dsb-switch{position:relative;display:inline-flex;align-items:center;width:34px;height:20px;padding:0;border:0;border-radius:999px;background:var(--dsw-alias-border-l3);cursor:pointer;transition:background .15s ease;flex:none}',
      '.dsb-switch:disabled{opacity:.45;cursor:default}',
      '.dsb-switch[aria-checked="true"]{background:var(--dsw-alias-brand-primary)}',
      '.dsb-knob{position:absolute;left:2px;width:16px;height:16px;border-radius:50%;background:#fff;box-shadow:0 1px 2px rgba(0,0,0,.25);transition:transform .15s ease}',
      '.dsb-switch[aria-checked="true"] .dsb-knob{transform:translateX(14px)}',
      '.dsb-footer{display:flex;align-items:center;flex-wrap:wrap;gap:8px}',
      '.dsb-btn{display:inline-flex;align-items:center;justify-content:center;height:30px;padding:0 14px;border-radius:8px;font-size:13px;font-weight:500;line-height:1;cursor:pointer;border:1px solid transparent}',
      '.dsb-btn:disabled{opacity:.45;cursor:default}',
      '.dsb-btn-ghost{background:transparent;border-color:var(--dsw-alias-border-l2);color:var(--dsw-alias-label-primary)}',
      '.dsb-btn-ghost:not(:disabled):hover{background:var(--dsw-alias-interactive-bg-hover)}',
      '.dsb-msg{font-size:12px;color:var(--dsw-alias-label-tertiary)}',
      '.dsb-msg-ok{color:var(--dsw-alias-state-success-primary)}',
      '.dsb-msg-err{color:var(--dsw-alias-state-error-primary)}',
      '.dsb-note{margin:0;font-size:12px;line-height:1.6;color:var(--dsw-alias-label-tertiary)}',
      '@media (max-width:520px){.dsb-row{flex-direction:column;gap:8px}.dsb-control{width:100%}.dsb-range{width:100%;min-width:140px}}',
    ].join('');

    const SPEAKER_ICON = h('svg', { viewBox: '0 0 16 16', 'aria-hidden': 'true' },
      h('path', { d: 'M2 6.2h2.3L7.8 3v10L4.3 9.8H2z', fill: 'currentColor' }),
      h('path', { d: 'M10.2 5.4a3.8 3.8 0 0 1 0 5.2M12 3.6a6.2 6.2 0 0 1 0 8.8', fill: 'none', stroke: 'currentColor', strokeWidth: 1.3, strokeLinecap: 'round' }));
    const CHEVRON_ICON = h('svg', { className: 'dsb-chevron', viewBox: '0 0 12 12', 'aria-hidden': 'true' },
      h('path', { d: 'M2.5 4.5 6 8l3.5-3.5', fill: 'none', stroke: 'currentColor', strokeWidth: 1.4, strokeLinecap: 'round', strokeLinejoin: 'round' }));
    const CHECK_ICON = h('svg', { className: 'dsb-check', viewBox: '0 0 16 16', 'aria-hidden': 'true' },
      h('path', { d: 'M3.5 8.5l3 3 6-7', fill: 'none', stroke: 'currentColor', strokeWidth: 1.7, strokeLinecap: 'round', strokeLinejoin: 'round' }));

    function clampNumber(value, min, max, fallback) {
      const n = Number(value);
      if (!Number.isFinite(n)) return fallback;
      return Math.min(max, Math.max(min, n));
    }

    function normalizeValues(value) {
      const v = value !== null && typeof value === 'object' ? value : {};
      const SOUND_IDS = ['none', 'soft', 'crisp', 'ding', 'alert'];
      const duration = Number(v.reminderDuration);
      return {
        size: Math.round(clampNumber(v.size, 48, 96, DEFAULTS.size)),
        opacity: Math.round(clampNumber(v.opacity, 0.3, 1, DEFAULTS.opacity) * 100) / 100,
        showCount: v.showCount === undefined ? DEFAULTS.showCount : Boolean(v.showCount),
        edgeSnap: v.edgeSnap === undefined || v.edgeSnap === null ? DEFAULTS.edgeSnap : Boolean(v.edgeSnap),
        showBubble: v.showBubble === undefined ? DEFAULTS.showBubble : Boolean(v.showBubble),
        reminderEnabled: v.reminderEnabled === undefined ? DEFAULTS.reminderEnabled : Boolean(v.reminderEnabled),
        notifyWaiting: v.notifyWaiting === undefined ? DEFAULTS.notifyWaiting : Boolean(v.notifyWaiting),
        notifyError: v.notifyError === undefined ? DEFAULTS.notifyError : Boolean(v.notifyError),
        notifyCompleted: v.notifyCompleted === undefined ? DEFAULTS.notifyCompleted : Boolean(v.notifyCompleted),
        reminderDuration: [0, 5, 10, 20, 30].includes(duration) ? duration : DEFAULTS.reminderDuration,
        waitForInteraction: v.waitForInteraction === undefined ? DEFAULTS.waitForInteraction : Boolean(v.waitForInteraction),
        soundEnabled: v.soundEnabled === undefined ? DEFAULTS.soundEnabled : Boolean(v.soundEnabled),
        soundWaiting: SOUND_IDS.includes(v.soundWaiting) ? v.soundWaiting : DEFAULTS.soundWaiting,
        soundError: SOUND_IDS.includes(v.soundError) ? v.soundError : DEFAULTS.soundError,
        soundCompleted: SOUND_IDS.includes(v.soundCompleted) ? v.soundCompleted : DEFAULTS.soundCompleted,
      };
    }

    // DSH's session status table is the single source shared with the sidebar:
    // running, pending interaction, and unread completion/error reminders.
    function sessionStatusService(ctx) {
      try {
        if (typeof ctx.get !== 'function') return undefined;
        return ctx.get('uiSession:sessionStatus') || ctx.get('uiSession')?.sessionStatus;
      } catch {
        return undefined;
      }
    }

    // DSH's status table also lists subagent and side sessions. The sidebar
    // never renders those as rows, so they must not become ball reminders.
    function auxiliarySessionIds(ctx) {
      const hidden = new Set();
      try {
        const sessions = (typeof ctx.get === 'function' ? ctx.get('sessions') : undefined) || ctx.sessions;
        const list = sessions && sessions.list && typeof sessions.list.getSnapshot === 'function'
          ? sessions.list.getSnapshot() : undefined;
        const byId = list && list.byId ? list.byId : {};
        for (const [sessionId, row] of Object.entries(byId)) {
          if (row && (row.origin === 'subagent' || row.origin === 'side')) hidden.add(sessionId);
        }
      } catch { /* best effort: the Host also filters known subagents */ }
      return hidden;
    }

    function SliderRow({ id, label, hint, value, min, max, step, display, disabled, onChange }) {
      const hintId = id + '-hint';
      return h('div', { className: 'dsb-row' },
        h('div', { className: 'dsb-text' },
          h('label', { className: 'dsb-label', htmlFor: id }, label),
          h('p', { className: 'dsb-hint', id: hintId }, hint),
        ),
        h('div', { className: 'dsb-control' },
          h('input', {
            className: 'dsb-range', id, type: 'range', min, max, step, value,
            'aria-describedby': hintId, disabled,
            onChange: (event) => onChange(Number(event.target.value)),
          }),
          h('span', { className: 'dsb-value', 'aria-hidden': 'true' }, display),
        ),
      );
    }

    function ToggleRow({ id, label, hint, checked, disabled, onChange }) {
      const hintId = id + '-hint';
      return h('div', { className: 'dsb-row' },
        h('div', { className: 'dsb-text' },
          h('label', { className: 'dsb-label', htmlFor: id }, label),
          h('p', { className: 'dsb-hint', id: hintId }, hint),
        ),
        h('div', { className: 'dsb-control' },
          h('button', {
            type: 'button', id, role: 'switch', 'aria-checked': checked,
            'aria-label': label, 'aria-describedby': hintId, disabled,
            className: 'dsb-switch',
            onClick: () => onChange(!checked),
          }, h('span', { className: 'dsb-knob', 'aria-hidden': 'true' })),
        ),
      );
    }

    function SelectRow({ id, label, hint, value, options, disabled, onChange, after }) {
      const hintId = hint ? id + '-hint' : undefined;
      const listId = useId();
      const triggerRef = useRef(null);
      const menuRef = useRef(null);
      const [open, setOpen] = useState(false);
      const [activeIndex, setActiveIndex] = useState(0);
      const [menuStyle, setMenuStyle] = useState(null);
      const selectedIndex = Math.max(0, options.findIndex((option) => String(option.value) === String(value)));
      const selected = options[selectedIndex] || options[0];
      const closeMenu = useCallback(() => setOpen(false), []);

      const openMenu = useCallback(() => {
        if (disabled || !triggerRef.current) return;
        const rect = triggerRef.current.getBoundingClientRect();
        const styles = window.getComputedStyle(triggerRef.current);
        const menuHeight = options.length * 33 + 8;
        const below = rect.bottom + 6;
        const above = rect.top - menuHeight - 6;
        const placeAbove = below + menuHeight > window.innerHeight - 8 && above >= 8;
        const width = Math.max(rect.width, 150);
        const left = Math.max(8, Math.min(rect.left, window.innerWidth - width - 8));
        const rgba = (styles.color || '').match(/rgba?\((\d+)[,\s]+(\d+)[,\s]+(\d+)/);
        const isLightText = rgba ? (Number(rgba[1]) * 299 + Number(rgba[2]) * 587 + Number(rgba[3]) * 114) / 1000 > 128 : true;
        const isTransparent = (value) => !value || value === 'transparent' || /^rgba\(\s*0\s*,\s*0\s*,\s*0\s*,\s*0\s*\)$/.test(value);
        const backgroundColor = isTransparent(styles.backgroundColor)
          ? (isLightText ? '#2c2c2e' : '#ffffff')
          : styles.backgroundColor;
        setActiveIndex(selectedIndex);
        setMenuStyle({
          left,
          top: placeAbove ? above : below,
          minWidth: width,
          backgroundColor,
          color: isTransparent(styles.color) ? (isLightText ? '#f9fafb' : '#0f1115') : styles.color,
          borderColor: isTransparent(styles.borderTopColor) ? 'rgba(128,128,128,.28)' : styles.borderTopColor,
          '--dsb-opt-hover': isLightText ? 'rgba(255,255,255,.09)' : 'rgba(0,0,0,.055)',
        });
        setOpen(true);
      }, [disabled, options.length, selectedIndex]);

      const choose = useCallback((option) => {
        setOpen(false);
        onChange(option.value);
        if (triggerRef.current) triggerRef.current.focus();
      }, [onChange]);

      useEffect(() => {
        if (!open) return undefined;
        const onPointerDown = (event) => {
          if (triggerRef.current && triggerRef.current.contains(event.target)) return;
          if (menuRef.current && menuRef.current.contains(event.target)) return;
          closeMenu();
        };
        const onDismiss = () => closeMenu();
        window.addEventListener('pointerdown', onPointerDown, true);
        window.addEventListener('resize', onDismiss);
        window.addEventListener('scroll', onDismiss, true);
        window.addEventListener('blur', onDismiss);
        return () => {
          window.removeEventListener('pointerdown', onPointerDown, true);
          window.removeEventListener('resize', onDismiss);
          window.removeEventListener('scroll', onDismiss, true);
          window.removeEventListener('blur', onDismiss);
        };
      }, [open, closeMenu]);

      useEffect(() => { if (disabled) setOpen(false); }, [disabled]);

      const onKeyDown = (event) => {
        if (disabled) return;
        const key = event.key;
        if (!open) {
          if (key === 'ArrowDown' || key === 'ArrowUp') {
            event.preventDefault();
            openMenu();
          }
          return;
        }
        if (key === 'ArrowDown') {
          event.preventDefault();
          setActiveIndex((index) => (index + 1) % options.length);
        } else if (key === 'ArrowUp') {
          event.preventDefault();
          setActiveIndex((index) => (index - 1 + options.length) % options.length);
        } else if (key === 'Home') {
          event.preventDefault();
          setActiveIndex(0);
        } else if (key === 'End') {
          event.preventDefault();
          setActiveIndex(options.length - 1);
        } else if (key === 'Enter' || key === ' ') {
          event.preventDefault();
          choose(options[activeIndex]);
        } else if (key === 'Escape') {
          event.preventDefault();
          event.stopPropagation();
          closeMenu();
        } else if (key === 'Tab') {
          closeMenu();
        }
      };

      const menu = open && menuStyle ? h('div', {
        ref: menuRef,
        id: listId,
        role: 'listbox',
        className: 'dsb-menu',
        style: menuStyle,
        'aria-labelledby': id,
      }, options.map((option, index) => h('div', {
        key: String(option.value),
        id: listId + '-option-' + index,
        role: 'option',
        'aria-selected': index === selectedIndex,
        className: 'dsb-option',
        'data-active': index === activeIndex ? 'true' : 'false',
        onMouseEnter: () => setActiveIndex(index),
        onClick: () => choose(option),
      }, h('span', null, option.label), index === selectedIndex ? CHECK_ICON : h('span', { className: 'dsb-option-mark', 'aria-hidden': 'true' })))) : null;

      const row = h('div', { className: 'dsb-row' },
        h('div', { className: 'dsb-text' },
          h('label', { className: 'dsb-label', htmlFor: id }, label),
          hint ? h('p', { className: 'dsb-hint', id: hintId }, hint) : null,
        ),
        h('div', { className: 'dsb-control' },
          h('button', {
            ref: triggerRef,
            id,
            type: 'button',
            className: 'dsb-select',
            role: 'combobox',
            'aria-haspopup': 'listbox',
            'aria-expanded': open,
            'aria-controls': open ? listId : undefined,
            'aria-activedescendant': open ? listId + '-option-' + activeIndex : undefined,
            'aria-describedby': hintId,
            disabled,
            onClick: () => { if (open) closeMenu(); else openMenu(); },
            onKeyDown,
          }, h('span', { className: 'dsb-select-value' }, selected ? selected.label : ''), CHEVRON_ICON),
          after || null,
        ),
      );
      if (!menu) return row;
      return h(React.Fragment, null, row,
        ReactDOM && typeof ReactDOM.createPortal === 'function' ? ReactDOM.createPortal(menu, document.body) : menu);
    }

    function Note({ text }) {
      return h('div', { className: 'dsb-root' },
        h('style', null, CSS),
        h('p', { className: 'dsb-note' }, text),
      );
    }

    function SettingsForm({ form, t }) {
      const status = form && form.state ? form.state.status : 'unavailable';
      const revision = form && form.state ? form.state.revision : undefined;
      const writable = Boolean(form && form.state && form.state.writable);
      const saved = normalizeValues(form && form.state ? form.state.value : undefined);
      const savedKey = JSON.stringify(FIELDS.map((field) => saved[field]));
      const defaultsKey = JSON.stringify(FIELDS.map((field) => DEFAULTS[field]));

      const [draft, setDraft] = useState(null);
      const [saving, setSaving] = useState(false);
      const [message, setMessage] = useState(null);
      const [retry, setRetry] = useState(0);
      const lastAttemptRef = useRef(null);
      const previewAudioRef = useRef(null);
      const [previewingKind, setPreviewingKind] = useState('');
      const [previewFailed, setPreviewFailed] = useState(false);
      const baseId = useId();

      // A new Host revision (our save or another client's edit) replaces the draft.
      useEffect(() => {
        setDraft(null);
        lastAttemptRef.current = null;
      }, [revision]);

      const current = draft === null ? saved : draft;
      const currentKey = JSON.stringify(FIELDS.map((field) => current[field]));
      const dirty = draft !== null && currentKey !== savedKey;

      const edit = useCallback((field, value) => {
        setMessage(null);
        setDraft((prev) => ({ ...(prev === null ? normalizeValues(form && form.state ? form.state.value : undefined) : prev), [field]: value }));
      }, [form]);

      const restoreDefaults = useCallback(() => {
        if (!writable || saving) return;
        lastAttemptRef.current = null;
        setMessage(null);
        setDraft({ ...DEFAULTS });
        setRetry((value) => value + 1);
      }, [writable, saving]);

      useEffect(() => () => {
        const audio = previewAudioRef.current;
        previewAudioRef.current = null;
        if (audio) { try { audio.pause(); } catch { /* already stopped */ } }
      }, []);

      const playPreview = useCallback((kind, sound) => {
        if (!sound || sound === 'none') return;
        setPreviewFailed(false);
        const previous = previewAudioRef.current;
        if (previous) { try { previous.pause(); } catch { /* already stopped */ } previewAudioRef.current = null; }
        let audio;
        try {
          audio = new Audio(SOUND_PREVIEW_BASE + encodeURIComponent(sound) + '.wav');
        } catch {
          setPreviewFailed(true);
          return;
        }
        previewAudioRef.current = audio;
        const release = () => {
          if (previewAudioRef.current !== audio) return;
          previewAudioRef.current = null;
          setPreviewingKind('');
        };
        audio.onended = release;
        audio.onerror = () => {
          if (previewAudioRef.current !== audio) return;
          release();
          setPreviewFailed(true);
        };
        setPreviewingKind(kind);
        const started = audio.play();
        if (started && typeof started.catch === 'function') {
          started.catch(() => {
            if (previewAudioRef.current !== audio) return;
            release();
            setPreviewFailed(true);
          });
        }
      }, []);

      // Slider drags and quick successive toggles are coalesced into one
      // revision-fenced mutation. Failed writes wait for another edit or the
      // Reset button instead of retrying in a loop.
      useEffect(() => {
        if (status !== 'ready' || !writable || !form || saving || !dirty) return undefined;
        const ops = [];
        for (const field of FIELDS) {
          if (current[field] !== saved[field]) ops.push({ op: 'set', path: [field], value: current[field] });
        }
        if (ops.length === 0) return undefined;
        const attempt = revision + '\n' + JSON.stringify(ops);
        if (lastAttemptRef.current === attempt) return undefined;
        const timer = setTimeout(() => {
          lastAttemptRef.current = attempt;
          setSaving(true);
          setMessage(null);
          Promise.resolve()
            .then(() => form.mutate(ops, revision))
            .then((ok) => setMessage(ok ? 'saved' : 'saveFailed'))
            .catch(() => setMessage('saveFailed'))
            .finally(() => setSaving(false));
        }, AUTO_SAVE_DELAY_MS);
        return () => clearTimeout(timer);
      }, [status, writable, form, saving, dirty, currentKey, savedKey, revision, retry]);

      if (status === 'loading') return h(Note, { text: t('loading') });
      if (status !== 'ready' || !form) return h(Note, { text: t('unavailable') });

      const disabled = !writable || saving;
      const sizeId = baseId + '-size';
      const opacityId = baseId + '-opacity';
      const countId = baseId + '-count';
      const edgeId = baseId + '-edge';
      const bubbleId = baseId + '-bubble';
      const reminderId = baseId + '-reminder';
      const waitId = baseId + '-wait-interaction';
      const waitingId = baseId + '-waiting';
      const errorId = baseId + '-error';
      const completedId = baseId + '-completed';
      const durationId = baseId + '-duration';
      const soundId = baseId + '-sound';
      const soundWaitingId = baseId + '-sound-waiting';
      const soundErrorId = baseId + '-sound-error';
      const soundCompletedId = baseId + '-sound-completed';
      const soundOptions = [
        { value: 'none', label: t('soundOptionNone') },
        { value: 'soft', label: t('soundOptionSoft') },
        { value: 'crisp', label: t('soundOptionCrisp') },
        { value: 'ding', label: t('soundOptionDing') },
        { value: 'alert', label: t('soundOptionAlert') },
      ];
      const previewButton = (kind, sound) => {
        const picked = soundOptions.find((option) => option.value === sound);
        const name = picked ? picked.label : sound;
        return h('button', {
          type: 'button',
          className: 'dsb-preview',
          title: t('previewNamed', { name }),
          'aria-label': t('previewNamed', { name }),
          'data-playing': previewingKind === kind ? 'true' : 'false',
          disabled: disabled || sound === 'none',
          onClick: () => playPreview(kind, sound),
        }, SPEAKER_ICON, h('span', { 'aria-hidden': 'true' }, t('preview')));
      };
      const durationOptions = [
        { value: 5, label: t('duration5') },
        { value: 10, label: t('duration10') },
        { value: 20, label: t('duration20') },
        { value: 30, label: t('duration30') },
        { value: 0, label: t('durationNever') },
      ];
      const messageText = message === 'saved' ? t('saved') : message === 'saveFailed' ? t('saveFailed') : saving ? t('saving') : dirty ? t('pending') : !writable ? t('readonly') : '';
      const messageClass = 'dsb-msg' + (message === 'saved' ? ' dsb-msg-ok' : message === 'saveFailed' ? ' dsb-msg-err' : '');

      return h('div', { className: 'dsb-root' },
        h('style', null, CSS),
        h('div', { className: 'dsb-brand' },
          h('svg', { viewBox: '0 0 50 50', 'aria-hidden': 'true' },
            h('defs', null, h('linearGradient', { id: 'dsbWhaleBlue', x1: '0.12', y1: '0.05', x2: '0.88', y2: '0.95' },
              h('stop', { offset: '0', stopColor: '#F2FAFF' }),
              h('stop', { offset: '0.42', stopColor: '#C6E2FF' }),
              h('stop', { offset: '1', stopColor: '#9CCBFF' }))),
            h('path', { d: WHALE_PATH, fill: 'url(#dsbWhaleBlue)' })),
          h('span', null, t('brandTitle'))),
        h('div', { className: 'dsb-brand-bar', 'aria-hidden': 'true' }),
        h('p', { className: 'dsb-intro' }, t('intro')),
        h('div', { className: 'dsb-section' },
          h('h2', { className: 'dsb-section-title' }, t('sectionAppearance')),
          h('div', { className: 'dsb-rows' },
            h(SliderRow, {
              id: sizeId,
              label: t('sizeLabel'),
              hint: t('sizeHint'),
              value: current.size,
              min: 48, max: 96, step: 1,
              display: t('sizeValue', { value: current.size }),
              disabled,
              onChange: (value) => edit('size', clampNumber(value, 48, 96, current.size)),
            }),
            h(SliderRow, {
              id: opacityId,
              label: t('opacityLabel'),
              hint: t('opacityHint'),
              value: Math.round(current.opacity * 100),
              min: 30, max: 100, step: 5,
              display: t('opacityValue', { value: Math.round(current.opacity * 100) }),
              disabled,
              onChange: (value) => edit('opacity', clampNumber(value, 30, 100, 100) / 100),
            }),
            h(ToggleRow, {
              id: countId,
              label: t('countLabel'),
              hint: t('countHint'),
              checked: current.showCount,
              disabled,
              onChange: (value) => edit('showCount', value),
            }),
            h(ToggleRow, {
              id: edgeId,
              label: t('edgeSnapLabel'),
              hint: t('edgeSnapHint'),
              checked: current.edgeSnap,
              disabled,
              onChange: (value) => edit('edgeSnap', value),
            }),
            h(ToggleRow, {
              id: bubbleId,
              label: t('bubbleLabel'),
              hint: t('bubbleHint'),
              checked: current.showBubble,
              disabled,
              onChange: (value) => edit('showBubble', value),
            }),
          ),
        ),
        h('div', { className: 'dsb-section' },
          h('h2', { className: 'dsb-section-title' }, t('sectionReminder')),
          h('div', { className: 'dsb-rows' },
            h(ToggleRow, {
              id: reminderId,
              label: t('reminderLabel'),
              hint: t('reminderHint'),
              checked: current.reminderEnabled,
              disabled,
              onChange: (value) => edit('reminderEnabled', value),
            }),
            current.reminderEnabled ? h(React.Fragment, null,
              h(ToggleRow, {
                id: waitId,
                label: t('waitForInteractionLabel'),
                hint: t('waitForInteractionHint'),
                checked: current.waitForInteraction,
                disabled,
                onChange: (value) => edit('waitForInteraction', value),
              }),
              h(ToggleRow, {
                id: waitingId,
                label: t('waitingLabel'),
                hint: t('waitingHint'),
                checked: current.notifyWaiting,
                disabled,
                onChange: (value) => edit('notifyWaiting', value),
              }),
              h(ToggleRow, {
                id: errorId,
                label: t('errorLabel'),
                hint: t('errorHint'),
                checked: current.notifyError,
                disabled,
                onChange: (value) => edit('notifyError', value),
              }),
              h(ToggleRow, {
                id: completedId,
                label: t('completedLabel'),
                hint: t('completedHint'),
                checked: current.notifyCompleted,
                disabled,
                onChange: (value) => edit('notifyCompleted', value),
              }),
              h(SelectRow, {
                id: durationId,
                label: t('durationLabel'),
                hint: t('durationHint'),
                value: current.reminderDuration,
                options: durationOptions,
                disabled,
                onChange: (value) => edit('reminderDuration', value),
              }),
            ) : null,
          ),
        ),
        h('div', { className: 'dsb-section' },
          h('h2', { className: 'dsb-section-title' }, t('sectionSound')),
          h('div', { className: 'dsb-rows' },
            h(ToggleRow, {
              id: soundId,
              label: t('soundEnabledLabel'),
              hint: t('soundEnabledHint'),
              checked: current.soundEnabled,
              disabled,
              onChange: (value) => edit('soundEnabled', value),
            }),
            current.soundEnabled ? h(React.Fragment, null,
              h(SelectRow, {
                id: soundWaitingId,
                label: t('soundWaitingLabel'),
                hint: null,
                value: current.soundWaiting,
                options: soundOptions,
                disabled,
                onChange: (value) => edit('soundWaiting', value),
                after: previewButton('waiting', current.soundWaiting),
              }),
              h(SelectRow, {
                id: soundErrorId,
                label: t('soundErrorLabel'),
                hint: null,
                value: current.soundError,
                options: soundOptions,
                disabled,
                onChange: (value) => edit('soundError', value),
                after: previewButton('error', current.soundError),
              }),
              h(SelectRow, {
                id: soundCompletedId,
                label: t('soundCompletedLabel'),
                hint: null,
                value: current.soundCompleted,
                options: soundOptions,
                disabled,
                onChange: (value) => edit('soundCompleted', value),
                after: previewButton('completed', current.soundCompleted),
              }),
            ) : null,
          ),
          previewFailed ? h('p', { className: 'dsb-preview-error', role: 'status' }, t('previewFailed')) : null,
        ),
        h('div', { className: 'dsb-footer' },
          h('button', {
            type: 'button', className: 'dsb-btn dsb-btn-ghost',
            title: t('resetDefaults'), 'aria-label': t('resetDefaults'),
            disabled: disabled || (savedKey === defaultsKey && !dirty), onClick: restoreDefaults,
          }, t('reset')),
          h('span', { className: messageClass, role: 'status', 'aria-live': 'polite' }, messageText),
        ),
      );
    }

    function DesktopBallSettings(props) {
      const { view, form, t } = props;
      if (view === 'summary') return h('span', null, t('summary'));
      return h(SettingsForm, { form, t });
    }

    // DSH 0.4 renders a package's Settings tab from `plugins.bundle.config`;
    // the Host still stores these values in the row's own config namespace.
    function DesktopBallBundleSettings(props) {
      const { useSettings, mutate, t } = props;
      const state = useSettings((value) => value);
      return h(SettingsForm, { form: { state, mutate }, t });
    }

    return {
      inject: ['slots', 'locale', 'uiWorkspace'],
      apply(ctx) {
        ctx.effect(() => ctx.locale.register(NS, { zh, en }));

        const configForms = typeof ctx.get === 'function' ? ctx.get('configForms') : undefined;
        if (configForms && typeof configForms.get === 'function') {
          const settings = configForms.get(CONFIG_ID);
          ctx.slots.inject('plugins.bundle.config', () => ctx.slots.register({
            name: 'plugins.bundle.config',
            key: BUNDLE_NAME,
            locale: NS,
            inject: () => ({
              hooks: { settings },
              mutate: (ops, revision) => settings.mutate(ops, revision),
            }),
          }, DesktopBallBundleSettings));
        }

        ctx.slots.inject('plugins.row.config', () => ctx.slots.register({
          name: 'plugins.row.config',
          key: ROW_KEY,
          locale: NS,
        }, DesktopBallSettings));

        // Mirror DSH's session status table — the same source as the sidebar's
        // unread dots and running flag — to the Host. When a session leaves
        // the unread set (acknowledged anywhere), the Host drops the matching
        // ball reminder, keeping both sides in agreement. Running sessions are
        // included so a new turn can hide and later re-surface an old unread.
        ctx.effect(() => {
          let disposed = false;
          let inFlight = false;
          let queued = false;
          let lastBody = '\u0000';
          let retryTimer = null;
          let retrySendTimer = null;
          const controller = new AbortController();
          const SESSION_STATUS_URL = '/__dsh/desktop-ball/session-status';

          function readBody() {
            const status = sessionStatusService(ctx);
            const items = [];
            const running = [];
            const hidden = auxiliarySessionIds(ctx);
            if (status && typeof status.getSnapshot === 'function') {
              for (const [sessionId, state] of status.getSnapshot()) {
                if (hidden.has(sessionId)) continue;
                if (state && state.completionUnread === true) items.push({ sessionId, failed: state.completionFailed === true });
                if (state && state.running === true) running.push(sessionId);
              }
            }
            return JSON.stringify({ items: items.slice(0, 64), running: running.slice(0, 64) });
          }

          async function sendSessionStatus() {
            if (disposed) return;
            const current = sessionStatusService(ctx);
            if (!statusReady(current)) return;
            if (inFlight) { queued = true; return; }
            const body = readBody();
            if (body === lastBody) return;
            inFlight = true;
            try {
              const response = await fetch(SESSION_STATUS_URL, {
                method: 'POST',
                credentials: 'same-origin',
                cache: 'no-store',
                headers: { 'Content-Type': 'application/json' },
                body,
                signal: controller.signal,
              });
              if (response.ok) lastBody = body;
              else queueRetrySend();
            } catch { queueRetrySend(); }
            finally {
              inFlight = false;
              if (queued && !disposed) {
                queued = false;
                void sendSessionStatus();
              }
            }
          }

          function queueRetrySend() {
            if (disposed || retrySendTimer !== null) return;
            retrySendTimer = setTimeout(() => {
              retrySendTimer = null;
              void sendSessionStatus();
            }, 1500);
          }

          // The status service may be installed after this plugin applies, so
          // wait for it rather than settling for an empty one-time snapshot.
          let disposeSubscribe = () => {};
          let disposeReady = () => {};
          function statusReady(status) {
            try {
              const ready = status && status.readingReady;
              return !ready || typeof ready.getSnapshot !== 'function' || ready.getSnapshot() === true;
            } catch { return false; }
          }
          function attach() {
            if (disposed) return;
            const status = sessionStatusService(ctx);
            if (!status) {
              retryTimer = setTimeout(attach, 1000);
              return;
            }
            retryTimer = null;
            if (typeof status.subscribe === 'function') {
              disposeSubscribe = status.subscribe(() => { if (!disposed) void sendSessionStatus(); });
            }
            // The unread baseline arrives asynchronously; reporting an empty
            // map before it is ready would falsely tell the Host that every
            // reminder was acknowledged.
            const ready = status.readingReady;
            if (ready && typeof ready.subscribe === 'function') {
              disposeReady = ready.subscribe(() => { if (!disposed && statusReady(status)) void sendSessionStatus(); });
            }
            if (statusReady(status)) void sendSessionStatus();
          }
          attach();

          return () => {
            disposed = true;
            if (retryTimer !== null) clearTimeout(retryTimer);
            if (retrySendTimer !== null) clearTimeout(retrySendTimer);
            controller.abort();
            disposeSubscribe();
            disposeReady();
          };
        });

        // The overlay's row clicks arrive as validated activation commands
        // through this same-origin, authenticated DSH route. Only the native
        // Client navigation service is used: no prompt is sent, no session is
        // modified and the selected conversation is not recreated.
        ctx.effect(() => {
          let disposed = false;
          const controller = new AbortController();
          const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
          const COMMAND_URL = '/__dsh/desktop-ball/commands';
          const ACK_URL = '/__dsh/desktop-ball/ack';

          async function acknowledge(requestId, ok) {
            if (disposed || typeof requestId !== 'string' || requestId.length === 0) return;
            try {
              await fetch(ACK_URL, {
                method: 'POST',
                credentials: 'same-origin',
                cache: 'no-store',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ requestId, ok, reason: ok ? '' : 'navigation-failed' }),
                signal: controller.signal,
              });
            } catch { /* the Host timeout reports failure to the overlay */ }
          }

          async function poll() {
            while (!disposed) {
              try {
                const response = await fetch(COMMAND_URL, {
                  method: 'GET',
                  credentials: 'same-origin',
                  cache: 'no-store',
                  signal: controller.signal,
                });
                if (disposed) break;
                if (response.status === 204) continue;
                if (!response.ok) { await delay(response.status === 401 || response.status === 403 ? 1500 : 1000); continue; }
                const command = await response.json();
                if (disposed) break;
                if (command && command.type === 'activate' && typeof command.sessionId === 'string' && command.sessionId.length > 0) {
                  let ok = false;
                  try {
                    const workspace = ctx.uiWorkspace || ctx.get('uiWorkspace');
                    if (!workspace || typeof workspace.openSession !== 'function') throw new Error('uiWorkspace unavailable');
                    workspace.openSession(command.sessionId);
                    ok = true;
                  } catch {
                    ok = false;
                  }
                  await acknowledge(command.requestId, ok);
                } else if (command && command.type === 'mark-read' && Array.isArray(command.sessionIds)) {
                  // The ball dismissed these reminders; clear the sidebar's
                  // unread dots so both sides stay in agreement. Best effort:
                  // a failure leaves the dot until it is acknowledged elsewhere.
                  const status = sessionStatusService(ctx);
                  if (!status || typeof status.mark !== 'function') continue;
                  for (const sessionId of command.sessionIds.slice(0, 64)) {
                    if (typeof sessionId !== 'string' || sessionId.length === 0) continue;
                    try { await status.mark(sessionId, false); } catch { /* dot stays; retried on the next clear */ }
                  }
                }
              } catch {
                if (disposed) break;
                await delay(1000);
              }
            }
          }

          void poll();
          return () => {
            disposed = true;
            controller.abort();
          };
        });
      },
    };
  },
});
