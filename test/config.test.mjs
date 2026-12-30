import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { normalizeConfig, Config } from '../src/host.js';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const ref = (get) => ({ get });
const stack = (value) => normalizeConfig(value);

test('edge snapping defaults on for existing saved profiles without the new key', () => {
  assert.equal(stack({}).edgeSnap, true);
  assert.equal(stack({ size: 48, opacity: 0.6, showBubble: true, reminderEnabled: true }).edgeSnap, true);
  assert.equal(stack({ edgeSnap: null }).edgeSnap, true);
});

test('edge snapping can be disabled explicitly, including through live config references', () => {
  assert.equal(stack({ edgeSnap: false }).edgeSnap, false);
  assert.equal(stack({ edgeSnap: true }).edgeSnap, true);
  assert.equal(stack({ edgeSnap: ref(() => false) }).edgeSnap, false);
});

test('new config preserves existing normalization, clamping and notification choices', () => {
  const cfg = stack({
    size: ref(() => 500), opacity: ref(() => 0.01), showCount: ref(() => false),
    edgeSnap: ref(() => false), showBubble: ref(() => false),
    reminderEnabled: ref(() => false), notifyWaiting: ref(() => false),
    notifyError: ref(() => false), notifyCompleted: ref(() => true),
    reminderDuration: ref(() => 20),
  });
  assert.deepEqual(cfg, {
    size: 96, opacity: 0.3, showCount: false, showBubble: false, edgeSnap: false,
    reminderEnabled: false, notifyWaiting: false, notifyError: false,
    notifyCompleted: true, reminderDuration: 20,
    waitForInteraction: false, soundEnabled: false,
    soundWaiting: 'soft', soundError: 'alert', soundCompleted: 'ding',
  });
  assert.equal(stack({ reminderDuration: 17 }).reminderDuration, 10);
});

test('interaction wait and sound config default off and accept only known sound ids', () => {
  assert.equal(stack({}).waitForInteraction, false);
  assert.equal(stack({}).soundEnabled, false);
  assert.equal(stack({ soundWaiting: 'ding' }).soundWaiting, 'ding');
  assert.equal(stack({ soundWaiting: 'bogus' }).soundWaiting, 'soft');
  assert.equal(stack({ soundError: 'crisp' }).soundError, 'crisp');
  assert.equal(stack({ soundError: 'nope' }).soundError, 'alert');
  assert.equal(stack({ soundCompleted: ref(() => 'none') }).soundCompleted, 'none');
  assert.equal(stack({ waitForInteraction: ref(() => true) }).waitForInteraction, true);
});

test('settings page normalization keeps edgeSnap, including an explicit false', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const defaultsSrc = client.match(/const DEFAULTS = Object\.freeze\(\{[\s\S]*?\}\);/);
  const clampSrc = client.match(/function clampNumber\([\s\S]*?\n    \}/);
  const normalizeSrc = client.match(/function normalizeValues\([\s\S]*?\n    \}/);
  assert.ok(defaultsSrc && clampSrc && normalizeSrc);
  const normalizeValues = new Function(`${defaultsSrc[0]}\n${clampSrc[0]}\n${normalizeSrc[0]}\nreturn normalizeValues;`)();
  assert.equal(normalizeValues({ edgeSnap: false }).edgeSnap, false);
  assert.equal(normalizeValues({ edgeSnap: true }).edgeSnap, true);
  assert.equal(normalizeValues({}).edgeSnap, true);
  assert.equal(normalizeValues({ edgeSnap: null }).edgeSnap, true);
  assert.equal(Object.hasOwn(normalizeValues({ edgeSnap: false }), 'edgeSnap'), true);
  assert.equal(Object.hasOwn(normalizeValues({}), 'suppressCurrentSession'), false);
});

test('Config schema validates and exposes a volatile edgeSnap field with an explanatory label', () => {
  assert.equal(Config.dict.edgeSnap.type, 'boolean');
  assert.equal(Config.dict.edgeSnap.meta.default, true);
  assert.equal(Config.dict.edgeSnap.meta.volatile, true);
  assert.match(Config.dict.edgeSnap.meta.description, /竖条/);
  const result = Config['~standard'].validate({ edgeSnap: false });
  assert.equal(result.value.edgeSnap.get(), false);
  assert.equal(result.value.edgeSnap[Symbol.for('cosmokit.volatile.write')] instanceof Function, true);
  assert.equal(Config['~standard'].validate({}).value.edgeSnap.get(), true);
});

test('Config schema exposes the wait-for-interaction and sound fields as volatile', () => {
  assert.equal(Config.dict.waitForInteraction.type, 'boolean');
  assert.equal(Config.dict.waitForInteraction.meta.default, false);
  assert.equal(Config.dict.soundEnabled.type, 'boolean');
  assert.equal(Config.dict.soundEnabled.meta.default, false);
  assert.equal(Config.dict.soundWaiting.type, 'string');
  assert.equal(Config.dict.soundWaiting.meta.default, 'soft');
  assert.equal(Config.dict.soundError.meta.default, 'alert');
  assert.equal(Config.dict.soundCompleted.meta.default, 'ding');
  const result = Config['~standard'].validate({ waitForInteraction: true, soundWaiting: 'ding' });
  assert.equal(result.value.waitForInteraction.get(), true);
  assert.equal(result.value.soundWaiting.get(), 'ding');
});

test('settings page includes the interaction wait, sound sections and both locales', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  assert.match(client, /waitForInteractionLabel: '等我操作后再自动关闭'/);
  assert.match(client, /waitForInteractionLabel: 'Wait for me before auto-closing'/);
  assert.match(client, /soundEnabledLabel: '启用提示音'/);
  assert.match(client, /soundEnabledLabel: 'Enable notification sounds'/);
  assert.match(client, /sectionAppearance: '外观'/);
  assert.match(client, /sectionSound: 'Sound'/);
  assert.match(client, /edit\('waitForInteraction', value\)/);
  assert.match(client, /edit\('soundWaiting', value\)/);
  assert.match(client, /\.dsb-menu\{/);
  assert.match(client, /\.dsb-option\[aria-selected="true"\]\{background:#2563eb;color:#fff;font-weight:500\}/);
  assert.match(client, /background:var\(--dsw-alias-bg-layer-2\)/);
  assert.doesNotMatch(client, /--dsw-alias-bg-primary/);
  assert.match(client, /isTransparent\(styles\.backgroundColor\)/);
  assert.match(client, /isLightText \? '#2c2c2e' : '#ffffff'/);
  assert.match(client, /role: 'combobox'/);
  assert.match(client, /role: 'listbox'/);
  assert.match(client, /aria-activedescendant/);
  assert.doesNotMatch(client, /h\('select',/);
  assert.match(client, /onChange\(option\.value\)/);
  assert.match(client, /new Audio\(SOUND_PREVIEW_BASE/);
  assert.match(client, /\/__dsh\/desktop-ball\/sounds\//);
  assert.match(client, /previewNamed/);
  assert.match(client, /data-playing/);
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  assert.match(overlay, /LastInputTick/);
  assert.match(overlay, /footerWaitInteraction/);
  assert.match(overlay, /function Invoke-NotifySound/);
  assert.match(overlay, /sounds\\'/);
});

test('the current-session mute setting and its presence link are gone from every layer', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const host = readFileSync(resolve(root, 'src/host.js'), 'utf8');
  const bridge = readFileSync(resolve(root, 'src/bridge.js'), 'utf8');
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const status = readFileSync(resolve(root, 'src/status.js'), 'utf8');
  const readme = readFileSync(resolve(root, 'README.md'), 'utf8');
  assert.equal(Config.dict.suppressCurrentSession, undefined);
  assert.equal(Object.hasOwn(stack({}), 'suppressCurrentSession'), false);
  for (const [name, source] of [['client', client], ['host', host], ['bridge', bridge], ['overlay', overlay], ['status', status], ['README', readme]]) {
    assert.doesNotMatch(source, /suppressCurrentSession|suppressReminder|suppress-reminder|currentSessionId|presenceLine|handlePresence|desktop-ball\/presence|PRESENCE_PATH|Test-SuppressCurrentReminder/, name);
  }
});

test('plugin descriptions omit setup guidance and keep their feature summary', () => {
  const zh = JSON.parse(readFileSync(resolve(root, 'locale/zh.json'), 'utf8'));
  const en = JSON.parse(readFileSync(resolve(root, 'locale/en.json'), 'utf8'));
  assert.match(zh.meta.description, /DSH 状态悬浮球/);
  assert.doesNotMatch(zh.meta.description, /调整外观或通知|插件 → 已安装|设置就在/);
  assert.match(en.meta.description, /Windows desktop status ball/);
  assert.doesNotMatch(en.meta.description, /To adjust its appearance|Plugins → Installed|Settings.*tab/i);
});

test('notification panel exposes a manual close control wired to Hide-Panel', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const ui = JSON.parse(readFileSync(resolve(root, 'src/ui/zh.json'), 'utf8'));
  assert.match(overlay, /x:Name="PinButton" Grid\.Column="2"/);
  assert.match(overlay, /x:Name="CloseButton" Grid\.Column="3"[\s\S]*?Content="&#xE711;"/);
  assert.match(overlay, /\$script:closeButton = \$script:panelWindow\.FindName\('CloseButton'\)/);
  assert.match(overlay, /function Invoke-PanelClose \{[\s\S]*?Hide-Panel/);
  assert.match(overlay, /\$script:closeButton\.Add_Click\(\{[\s\S]*?Invoke-PanelClose/);
  assert.match(overlay, /\$script:closeButton\.ToolTip = \[string\]\$script:ui\.closeTip/);
  assert.equal(ui.closeName, '关闭浮窗');
  assert.equal(ui.closeTip, '关闭浮窗，通知仍会保留');
});

test('session status linkage is wired end to end: subscribe, push unread, drive reminders, write back read state', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const host = readFileSync(resolve(root, 'src/host.js'), 'utf8');
  const bridge = readFileSync(resolve(root, 'src/bridge.js'), 'utf8');
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const status = readFileSync(resolve(root, 'src/status.js'), 'utf8');
  const readState = readFileSync(resolve(root, 'src/read-state.js'), 'utf8');
  // Client: subscribes to DSH's session status table (same source as the sidebar dot).
  assert.match(client, /ctx\.get\('uiSession:sessionStatus'\)/);
  assert.match(client, /state\.completionUnread === true/);
  assert.match(client, /failed: state\.completionFailed === true/);
  assert.match(client, /status\.subscribe\(\(\) =>/);
  assert.match(client, /state\.running === true/);
  assert.match(client, /row\.origin === 'subagent' \|\| row\.origin === 'side'/);
  assert.match(client, /if \(hidden\.has\(sessionId\)\) continue;/);
  assert.match(client, /status\.readingReady/);
  assert.match(client, /if \(!statusReady\(current\)\) return/);
  assert.match(client, /\/__dsh\/desktop-ball\/session-status/);
  // Client: the retry handle does not settle for an empty one-time snapshot when
  // the status service is installed after this plugin applies.
  assert.match(client, /retryTimer = setTimeout\(attach, 1000\)/);
  // Client: clearing from the ball writes read state back to DSH.
  assert.match(client, /command\.type === 'mark-read'/);
  assert.match(client, /await status\.mark\(sessionId, false\)/);
  // Bridge: authenticated route carries bounded unread completions.
  assert.match(bridge, /SESSION_STATUS_PATH = '\/__dsh\/desktop-ball\/session-status'/);
  assert.match(bridge, /async function sessionStatusHandler\(req, res\)/);
  assert.match(bridge, /typeof failed !== 'boolean'/);
  assert.match(bridge, /invalid-running/);
  // Host: debounced read-state arbitration, shared by completion and error.
  assert.match(host, /const readState = createReadStateSync\(\{ agg, publish, log: hostLog, isHiddenSession: isAuxiliarySession \}\)/);
  assert.match(host, /isHiddenSession: isAuxiliarySession/);
  assert.match(host, /onSessionStatus: readState\.handleSessionStatus/);
  assert.match(readState, /const READ_STATE_DEBOUNCE_MS = 300/);
  assert.match(readState, /agg\.markCompleted\(sessionId, \{ failed \}\)/);
  assert.match(host, /if \(readState\.known\) return;\s*agg\.setError/);
  assert.doesNotMatch(host, /sessionStatusKnown/);
  assert.match(host, /readState\.scheduleCompletion\(id, false\)/);
  assert.match(host, /agg\.endTurn\(id, \{ kind: 'status-driven' \}\)/);
  assert.match(readState, /if \(!runningNow\.has\(sessionId\)\) scheduleCompletion\(sessionId, failed\)/);
  // Regression: the shared snapshot's running flag must not rewrite the ball's
  // running state; a stale running=true push would otherwise surface as
  // "thinking" once the completed reminder is acknowledged.
  assert.doesNotMatch(readState, /agg\.setStatus\(sessionId, 'running'\)/);
  assert.doesNotMatch(readState, /agg\.setStatus\(/);
  // Host: clearing a reminder also drops the sidebar dot, and opening a
  // conversation explicitly confirms read state.
  assert.match(host, /row\.reminder === 'completed' \|\| row\.reminder === 'error'/);
  assert.match(host, /type: 'mark-read'/);
  // Status layer: read-state completions can create rows DSH knows about.
  assert.match(status, /function markCompleted\(id, \{ failed = false \} = \{\}\)/);
  // Overlay needs no protocol change: the Host refresh drives its rows.
  assert.match(overlay, /\$script:seenReminders = \$currentKeys/);
});

test('background subagent activity is preserved across parent turn end and disposal', () => {
  const host = readFileSync(resolve(root, 'src/host.js'), 'utf8');
  const status = readFileSync(resolve(root, 'src/status.js'), 'utf8');
  assert.match(host, /agg\.inspect\(agent\.id\)\?\.subagents\.size > 0\) \{\s*agg\.markDisposed\(agent\.id\)/);
  assert.match(status, /disposed: false/);
  assert.match(status, /function markDisposed\(id\)/);
  assert.match(status, /if \(s\.subagents\.size > 0\) return 'running';/);
  assert.match(status, /if \(s\.subagents\.size === 0 && s\.disposed\) \{ sessions\.delete\(parentSessionId\); return; \}/);
});

test('settings page registers on the DSH 0.4 bundle config slot with the row config retained', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  assert.match(client, /const BUNDLE_NAME = '@dingniuniu\/dsh-desktop-ball';/);
  assert.match(client, /const CONFIG_ID = 'dsh-desktop-ball';/);
  assert.match(client, /configForms = typeof ctx\.get === 'function' \? ctx\.get\('configForms'\) : undefined/);
  assert.match(client, /const settings = configForms\.get\(CONFIG_ID\)/);
  assert.match(client, /name: 'plugins\.bundle\.config'/);
  assert.match(client, /key: BUNDLE_NAME/);
  assert.match(client, /hooks: \{ settings \}/);
  assert.match(client, /DesktopBallBundleSettings/);
  assert.match(client, /name: 'plugins\.row\.config'/);
});

test('bundled sounds start and end at digital silence with a smooth release tail', () => {
  for (const id of ['soft', 'crisp', 'ding', 'alert']) {
    const buffer = readFileSync(resolve(root, 'assets/sounds', id + '.wav'));
    assert.equal(buffer.subarray(0, 4).toString('ascii'), 'RIFF');
    assert.equal(buffer.subarray(8, 12).toString('ascii'), 'WAVE');
    const samples = buffer.readUInt32LE(40) / 2;
    assert.ok(samples > 4000, id + ' should have a real release tail');
    const sample = (index) => buffer.readInt16LE(44 + index * 2);
    assert.equal(sample(0), 0);
    assert.equal(sample(samples - 1), 0);
    let tailPeak = 0;
    let peak = 0;
    for (let i = 0; i < samples; i += 1) {
      const abs = Math.abs(sample(i));
      if (abs > peak) peak = abs;
      if (i >= samples - 64 && abs > tailPeak) tailPeak = abs;
    }
    assert.ok(peak > 3000, id + ' should be audible');
    assert.ok(tailPeak < 120, id + ' should taper to silence instead of ending abruptly');
  }
});

test('settings page includes the edge switch and both locales, while overlay stays ASCII-only', () => {
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  assert.match(client, /edgeSnapLabel: '靠边吸附'/);
  assert.match(client, /edgeSnapLabel: 'Edge snapping'/);
  assert.match(client, /edit\('edgeSnap', value\)/);
  assert.match(client, /current\.edgeSnap/);
  assert.match(client, /edgeSnap: true/);
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  assert.equal(/[^\x00-\x7F]/.test(overlay), false);
  const ui = JSON.parse(readFileSync(resolve(root, 'src/ui/zh.json'), 'utf8'));
  assert.equal(ui.dockHintRight, '松手，吸附到右侧');
  assert.equal(ui.dockHintLeft, '松手，吸附到左侧');
});

test('docked count is a number-only ghost badge with the restored YaHei UI font', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const ui = JSON.parse(readFileSync(resolve(root, 'src/ui/zh.json'), 'utf8'));
  assert.equal(ui.barCount, '{0}');
  assert.match(overlay, /x:Name="DockBadgeRing"/);
  assert.match(overlay, /Background="Transparent" BorderThickness="1"/);
  assert.match(overlay, /FontFamily="Microsoft YaHei UI, Segoe UI" FontWeight="SemiBold"/);
  assert.doesNotMatch(overlay, /Noto Sans SC/);
  assert.doesNotMatch(client, /条通知/);
  assert.match(client, /只显示数量数字/);
});

test('docked panel sits 16 DIP from the card by trimming only the rail-facing transparent gutter', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  assert.match(overlay, /\$script:panelPad = 24\s+\$script:panelRailPad = 10\b/);
  assert.match(overlay, /\$barGap = 16\.0[\s\S]*?\$leftPad = \[double\]\$script:panelRailPad[\s\S]*?\$cardLeft = \$barRight \+ \$barGap/);
  assert.match(overlay, /\$rightPad = \[double\]\$script:panelRailPad[\s\S]*?\$cardLeft = \$barLeft - \$barGap - \$cardW/);
  assert.match(overlay, /\$script:panelWindow\.Width = \[double\]\$script:panelWidth \+ \[double\]\$p\.leftPad \+ \[double\]\$p\.rightPad/);
});

test('resting on the transparent number badge also schedules the hover panel', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  assert.match(overlay, /\$script:dockBadgeRect = @\{[\s\S]*?left = \[double\]\$badgeLeft[\s\S]*?width = \[double\]\$badgeW/);
  assert.match(overlay, /Test-DockBadgeHit -CursorX \$cx -CursorY \$cy -Badge \$script:dockBadgeRect -Inflate 4\.0/);
  assert.match(overlay, /if \(-not \$over\) \{ \$script:previewTimer\.Stop\(\) \}[\s\S]*?\$script:previewTimer\.Stop\(\); \$script:previewTimer\.Start\(\)/);
  assert.match(client, /透明底数字徽标上约 0\.25 秒/);
  assert.match(client, /The badge itself stays click-through/);
});

test('rail is slightly narrower, can fold horizontally at the top, and keeps panels closed while dragged', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const ui = JSON.parse(readFileSync(resolve(root, 'src/ui/zh.json'), 'utf8'));
  assert.match(overlay, /\$bw = \[Math\]::Max\(6\.0, \[Math\]::Round\(\$sz \* 0\.12, 1\)\)/);
  assert.match(overlay, /x:Name="BarGlassRotate"/);
  assert.match(overlay, /\$script:barGlassRotate\.Angle = \$\(if \(\$horizontal\) \{ 90\.0 \} else \{ 0\.0 \}\)/);
  assert.match(overlay, /\$normalized -ne 'left' -and \$normalized -ne 'right' -and \$normalized -ne 'top'/);
  assert.match(overlay, /if \(\$script:dockSide -eq 'top'\) \{[\s\S]*?\$topPad = \[double\]\$script:panelRailPad[\s\S]*?\$cardTop = \$ballCenterY \+ \$script:barW \/ 2\.0 \+ \$barGap/);
  assert.match(overlay, /\$script:panelWindow\.Height = \[double\]\$script:panelCardHeight \+ \[double\]\$p\.topPad \+ \[double\]\$p\.bottomPad/);
  assert.match(overlay, /Mark the drag first[\s\S]*?\$script:dragging = \$true[\s\S]*?if \(\$script:panelOpen\) \{ Hide-Panel \}[\s\S]*?Exit-BarMode -PreservePosition/);
  assert.match(overlay, /\(\$mode -eq 'preview' -or \$mode -eq 'auto'\) -and \(\$script:dragging -or \$script:pressActive\)/);
  assert.equal(ui.dockHintTop, '松手，吸附到顶部');
  assert.match(client, /左边缘、右边缘或顶部边缘/);
  assert.match(client, /left, right or top edge/);
});

test('side badge is smaller than the rail tab and release docs require changelog notes', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const readme = readFileSync(resolve(root, 'README.md'), 'utf8');
  const releasing = readFileSync(resolve(root, 'RELEASING.md'), 'utf8');
  assert.match(overlay, /\$script:barCountText\.FontSize = \[Math\]::Max\(10\.5, \[Math\]::Min\(13\.5, \[Math\]::Round\(\$sz \* 0\.22, 1\)\)\)/);
  assert.match(overlay, /\$ringPadX = 6\.5 \* \$typeScale\s+\$ringPadY = 4\.0 \* \$typeScale/);
  assert.match(readme, /img\.shields\.io\/github\/v\/release\/DingLiPlus\/dsh-desktop-ball/);
  assert.match(readme, /github\.com\/DingLiPlus\/dsh-desktop-ball\/releases/);
  assert.match(releasing, /更新日志/);
  assert.match(releasing, /--notes-file/);
});

test('opening a session from the panel also clears its error reminder', () => {
  const status = readFileSync(resolve(root, 'src/status.js'), 'utf8');
  const host = readFileSync(resolve(root, 'src/host.js'), 'utf8');
  const readme = readFileSync(resolve(root, 'README.md'), 'utf8');
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const driver = readFileSync(resolve(root, 'tools/drive.mjs'), 'utf8');
  assert.match(status, /acknowledge its completion[\s\S]*?sticky error display[\s\S]*?still-pending wait keeps its reminder/);
  assert.match(status, /if \(s\.error\) \{ s\.error = false; s\.errorAt = 0; changed = true; \}/);
  assert.match(host, /drops that session's sticky error display/);
  assert.match(readme, /清除该会话的“已完成”与“出错”提醒/);
  assert.match(client, /点击该会话打开或一键清零可提前解除提醒/);
  assert.match(driver, /activate-session/);
});

test('visual review round keeps rail, ball and badge changes while the panel stays classic', () => {
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  const client = readFileSync(resolve(root, 'src/client.js'), 'utf8');
  const ui = JSON.parse(readFileSync(resolve(root, 'src/ui/zh.json'), 'utf8'));
  // Rails diverge on the blue-violet axis and glow is halved, not neon.
  assert.match(overlay, /BarBrushIdle[\s\S]*?#DB96A1B3/);
  assert.match(overlay, /BarBrushSubagent[\s\S]*?#F01F0E96/);
  assert.match(overlay, /\$script:barShadow\.Opacity = \[Math\]::Min\(1\.0, \[double\]\$cfg\.shadowOpacity \* 0\.45\)/);
  assert.match(overlay, /\$script:barShadow\.BlurRadius = \[Math\]::Max\(6\.0, \$bw \* 0\.8\)/);
  // Error caustic blinks fast; idle rail breathes over 20 s; no idle rim sweep.
  assert.match(overlay, /\$mode -eq 'flash'[\s\S]*?\$script:barFlowShift\.Y = \[double\]\$script:barH \* 0\.42/);
  assert.match(overlay, /\$mode -eq 'breathe'[\s\S]*?0\.90, 1\.0, \[TimeSpan\]::FromSeconds\(\$seconds\)/);
  assert.match(overlay, /error = @\{ flow = '#FFE0DA'; mode = 'flash'; opacity = 0\.90; seconds = 0\.35 \}/);
  assert.match(overlay, /idle = @\{ ball = 'BallBrushIdle'; ring = '#8CA2C0'; ringOpacity = 0\.50; dash = \$null; rotate = 0/);
  // The top rail rotates its glass canvas +90 degrees, so its travel runs
  // backwards to keep the glow sweeping left-to-right on screen.
  assert.match(overlay, /if \(\$script:dockSide -eq 'top'\) \{ \$from = \[double\]\$script:barH; \$to = -\[double\]\$script:barFlowHeight \}/);
  // Lighter glass ball, etched whale, idle whale bob stay.
  assert.match(overlay, /BallBrushActive[\s\S]*?#81071A3C/);
  assert.match(overlay, /x:Name="Logo"[\s\S]*?Opacity="0\.85"[\s\S]*?Stroke="#C8FFFFFF"/);
  assert.match(overlay, /x:Name="LogoBob"/);
  // The ghost badge echoes the current tone.
  assert.match(overlay, /function New-BadgeRingBrush/);
  assert.match(overlay, /function New-BadgeTintBrush/);
  assert.match(overlay, /\$script:dockBadgeRing\.BorderBrush = New-BadgeRingBrush \$toneHex/);
  // By default every fresh reminder auto-opens the panel; foreground muting
  // is opt-in through the separate current-session setting.
  assert.match(overlay, /-not \$script:notificationsPaused -and -not \$script:sessionLocked\) \{\r?\nif \(-not \$script:panelOpen\) \{\r?\nShow-Panel 'auto'/);
  assert.doesNotMatch(overlay, /auto panel hidden: DSH foreground/);
  assert.doesNotMatch(overlay, /autoFromCompletion/);
  assert.match(readFileSync(resolve(root, 'tools/drive.mjs'), 'utf8'), /dshpid /);
  // The notification panel keeps its classic row layout after the revert.
  assert.doesNotMatch(overlay, /\$statusPill|New-AlphaBrush|x:Name="ReminderChip"|x:Name="HeaderWhale"|\$emptyWrap|\$script:logoPathData/);
  assert.equal(ui.emptyList, '暂时没有运行中的任务或通知');
  // Settings page brand header stays.
  assert.match(client, /const WHALE_PATH = 'M48\./);
  assert.match(client, /dsb-brand-bar/);
  assert.match(client, /brandTitle: 'DSH 桌面悬浮球'/);
});

test('review fixes keep supervision, locked labels, timers and top-rail tone rebuilds wired', () => {
  const host = readFileSync(resolve(root, 'src/host.js'), 'utf8');
  const overlay = readFileSync(resolve(root, 'src/overlay.ps1'), 'utf8');
  // A process that failed to spawn only emits close, so supervision listens there.
  assert.match(host, /proc\.on\('close', \(code, signal\) =>/);
  assert.doesNotMatch(host, /proc\.on\('exit',/);
  // Nested subagent lifecycle payloads carry the child id; session transcripts are skipped.
  assert.match(host, /sessionRoots\.link\(info\.id, root\)/);
  assert.match(host, /session\?\.header\?\.origin === 'subagent'\) return/);
  // A new reminder resets auto countdowns and pinned-from-auto saved time.
  assert.match(overlay, /auto panel countdown refreshed for new reminder/);
  assert.match(overlay, /pinned auto countdown refreshed for new reminder/);
  assert.match(overlay, /rowTimeSlots\.Add\(@\{ block = \$time; at = \$row\.at \}\)/);
  assert.match(overlay, /function Update-PanelRowTimes/);
  // Lock screen and unlock both update the independent label window.
  assert.match(overlay, /if \(\$script:sessionLocked\) \{ Hide-DockLabel; return \}/);
  assert.match(overlay, /Hide-Panel\r?\n\s+Hide-DockLabel/);
  assert.match(overlay, /Update-HotState\r?\n\s+Update-DockLabel/);
  // Resized dock geometry is persisted; top/exit rebuild animations after orientation.
  assert.match(overlay, /if \(\$script:hasShown\) \{ Save-Position \}/);
  assert.match(overlay, /Set-BarOrientation \$normalized[\s\S]*?Apply-BarTone \$script:tone/);
  assert.match(overlay, /Set-BarOrientation ''[\s\S]*?Apply-BarTone \$script:tone/);
  assert.match(overlay, /Get-PanelLeftForWork -LeftEdge/);
});
