// DSH desktop status ball — Client half.
//
// Registers the Plugins-page configuration page of the `dsh-desktop-ball` row
// (`plugins.row.config` slot). The visual controls talk to the Host through the
// page-owned ConfigPageForm (`view` / `form` owner props): values come from the
// Host settings mirror and every save is a path operation fenced by a revision.
window.__ModuleLoader__.load({
  id: '@dingniuniu/dsh-desktop-ball',
  factory(require) {
    const React = require('react');
    const h = React.createElement;
    const { useCallback, useEffect, useId, useRef, useState } = React;

    const NS = 'desktopBallSettings';
    const ROW_KEY = '@dingniuniu/dsh-desktop-ball#dsh-desktop-ball';
    const FIELDS = ['size', 'opacity', 'showCount', 'showBubble', 'reminderEnabled', 'notifyWaiting', 'notifyError', 'notifyCompleted', 'reminderDuration'];
    const DEFAULTS = Object.freeze({
      size: 50, opacity: 0.6, showCount: true, showBubble: true,
      reminderEnabled: true, notifyWaiting: true, notifyError: true, notifyCompleted: true,
      reminderDuration: 10,
    });
    const AUTO_SAVE_DELAY_MS = 250;

    const zh = {
      summary: '调整 DSH 悬浮球外观、通知徽标、通知浮窗、通知类型与自动收起时长。',
      intro: '修改会自动保存并立即应用，无需重载插件。会话标题只在本机浮窗内存中显示，不写入日志。',
      sizeLabel: '悬浮球直径',
      sizeHint: '范围 48–96 DIP，默认 50。',
      sizeValue: '{value} DIP',
      opacityLabel: '不透明度',
      opacityHint: '同步控制悬浮球与整张通知浮窗，范围 30%–100%，默认 60%；指针移入后恢复实心。',
      opacityValue: '{value}%',
      countLabel: '显示通知数',
      countHint: '在悬浮球右上角只显示通知数量，运行中的任务不计入；为 0 时自动隐藏，超过 99 显示 99+。数字保持清晰，不随球体透明度变淡；悬停悬浮球可展开浮窗查看任务与通知。',
      bubbleLabel: '悬停气泡',
      bubbleHint: '鼠标停在球上约 0.25 秒后显示可点击的浮窗；不用固定也能直接交互，点右上角的图钉图标可保持展开（固定后图钉变蓝）。关闭后仍可单击悬浮球打开列表、双击唤回 DSH。',
      reminderLabel: '通知浮窗',
      reminderHint: 'DSH 不在前台时，有新通知自动展开可点击列表，并在底部显示关闭倒计时；关闭后仍可悬停或单击查看、点右上角图钉图标保持展开与双击唤回。',
      waitingLabel: '等待确认 / 回答',
      waitingHint: '会话需要你确认或回答时发出通知。',
      errorLabel: '任务出错',
      errorHint: '会话出错时发出通知，直到下一次运行开始才解除底层错误状态。',
      completedLabel: '任务完成',
      completedHint: '仅当一轮任务成功完成时发出通知；打开该会话或点「一键清零」后移除。',
      durationLabel: '自动收起',
      durationHint: '自动通知时在浮窗底部显示关闭倒计时；悬停、键盘操作、滚动列表或菜单展开时暂停计时；超时只收起，不视为已处理。',
      duration5: '5 秒',
      duration10: '10 秒',
      duration20: '20 秒',
      duration30: '30 秒',
      durationNever: '不自动收起',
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
      summary: 'Adjust the desktop ball, notification badge, notification panel, notification types and auto-collapse time.',
      intro: 'Changes are saved and applied automatically without reloading. Session titles stay in local overlay memory and are never logged.',
      sizeLabel: 'Ball diameter',
      sizeHint: '48–96 DIP, default 50.',
      sizeValue: '{value} DIP',
      opacityLabel: 'Opacity',
      opacityHint: 'Controls the ball and the entire notification panel together: 30%–100%, default 60%. Hovering makes them solid.',
      opacityValue: '{value}%',
      countLabel: 'Show notification count',
      countHint: 'Show only the notification count at the top-right of the ball; running tasks are not included. Hidden at zero; values above 99 appear as 99+. The digits stay crisp regardless of ball opacity. Hover the ball to see running tasks and notifications in the panel.',
      bubbleLabel: 'Hover bubble',
      bubbleHint: 'Show a clickable panel after hovering about 0.25 s. The panel is interactive without pinning; click the pushpin icon at the top right to keep it open (it turns blue while pinned). Single-click opening and double-click return still work when off.',
      reminderLabel: 'Notification panel',
      reminderHint: 'Automatically show a clickable list for new notifications while DSH is not in the foreground, with a closing countdown in the footer. When off, hover or click the ball to inspect, click the top-right pushpin icon to keep the panel open, or double-click to return.',
      waitingLabel: 'Waiting for confirmation / answer',
      waitingHint: 'Notify when a session needs your confirmation or answer.',
      errorLabel: 'Task error',
      errorHint: 'Notify on a session error; the underlying error state stays until the next run starts.',
      completedLabel: 'Task completed',
      completedHint: 'Notify only when a turn completes successfully; opening the session or choosing Clear all dismisses it.',
      durationLabel: 'Auto-collapse',
      durationHint: 'Automatic notifications show a closing countdown in the footer. Hovering, keyboard focus, scrolling or an open menu pauses the timer. Collapsing is not the same as resolving.',
      duration5: '5 seconds',
      duration10: '10 seconds',
      duration20: '20 seconds',
      duration30: '30 seconds',
      durationNever: 'Never auto-collapse',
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

    const CSS = [
      '.dsb-root{display:flex;flex-direction:column;gap:12px;max-width:680px;color:var(--dsw-alias-label-primary);font-size:13px;line-height:1.5}',
      '.dsb-intro{margin:0;font-size:12px;color:var(--dsw-alias-label-tertiary)}',
      '.dsb-rows{border-top:0.5px solid var(--dsw-alias-border-l2)}',
      '.dsb-row{display:flex;align-items:flex-start;justify-content:space-between;gap:24px;padding:14px 0;border-bottom:0.5px solid var(--dsw-alias-border-l2)}',
      '.dsb-text{flex:1;min-width:0}',
      '.dsb-label{display:block;margin:0;font-size:13px;font-weight:500;color:var(--dsw-alias-label-primary)}',
      '.dsb-hint{margin:4px 0 0;font-size:12px;color:var(--dsw-alias-label-tertiary)}',
      '.dsb-control{display:flex;align-items:center;gap:10px;flex:none}',
      '.dsb-range{width:150px;accent-color:var(--dsw-alias-brand-primary);cursor:pointer}',
      '.dsb-range:disabled{opacity:.5;cursor:default}',
      '.dsb-select{height:30px;min-width:122px;padding:0 8px;border-radius:8px;border:1px solid var(--dsw-alias-border-l2);background:var(--dsw-alias-bg-primary);color:var(--dsw-alias-label-primary);font-size:12px;cursor:pointer}',
      '.dsb-select:disabled{opacity:.45;cursor:default}',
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

    function clampNumber(value, min, max, fallback) {
      const n = Number(value);
      if (!Number.isFinite(n)) return fallback;
      return Math.min(max, Math.max(min, n));
    }

    function normalizeValues(value) {
      const v = value !== null && typeof value === 'object' ? value : {};
      const duration = Number(v.reminderDuration);
      return {
        size: Math.round(clampNumber(v.size, 48, 96, DEFAULTS.size)),
        opacity: Math.round(clampNumber(v.opacity, 0.3, 1, DEFAULTS.opacity) * 100) / 100,
        showCount: v.showCount === undefined ? DEFAULTS.showCount : Boolean(v.showCount),
        showBubble: v.showBubble === undefined ? DEFAULTS.showBubble : Boolean(v.showBubble),
        reminderEnabled: v.reminderEnabled === undefined ? DEFAULTS.reminderEnabled : Boolean(v.reminderEnabled),
        notifyWaiting: v.notifyWaiting === undefined ? DEFAULTS.notifyWaiting : Boolean(v.notifyWaiting),
        notifyError: v.notifyError === undefined ? DEFAULTS.notifyError : Boolean(v.notifyError),
        notifyCompleted: v.notifyCompleted === undefined ? DEFAULTS.notifyCompleted : Boolean(v.notifyCompleted),
        reminderDuration: [0, 5, 10, 20, 30].includes(duration) ? duration : DEFAULTS.reminderDuration,
      };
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

    function SelectRow({ id, label, hint, value, options, disabled, onChange }) {
      const hintId = id + '-hint';
      return h('div', { className: 'dsb-row' },
        h('div', { className: 'dsb-text' },
          h('label', { className: 'dsb-label', htmlFor: id }, label),
          h('p', { className: 'dsb-hint', id: hintId }, hint),
        ),
        h('div', { className: 'dsb-control' },
          h('select', {
            className: 'dsb-select', id, value: String(value),
            'aria-describedby': hintId, disabled,
            onChange: (event) => onChange(Number(event.target.value)),
          }, options.map((option) => h('option', { key: String(option.value), value: String(option.value) }, option.label))),
        ),
      );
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
      const bubbleId = baseId + '-bubble';
      const reminderId = baseId + '-reminder';
      const waitingId = baseId + '-waiting';
      const errorId = baseId + '-error';
      const completedId = baseId + '-completed';
      const durationId = baseId + '-duration';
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
        h('p', { className: 'dsb-intro' }, t('intro')),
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
            id: bubbleId,
            label: t('bubbleLabel'),
            hint: t('bubbleHint'),
            checked: current.showBubble,
            disabled,
            onChange: (value) => edit('showBubble', value),
          }),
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

    return {
      inject: ['slots', 'locale', 'uiWorkspace'],
      apply(ctx) {
        ctx.effect(() => ctx.locale.register(NS, { zh, en }));
        ctx.slots.inject('plugins.row.config', () => ctx.slots.register({
          name: 'plugins.row.config',
          key: ROW_KEY,
          locale: NS,
        }, DesktopBallSettings));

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
