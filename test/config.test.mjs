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
  });
  assert.equal(stack({ reminderDuration: 17 }).reminderDuration, 10);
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
