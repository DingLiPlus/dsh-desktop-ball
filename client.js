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
    const { useCallback, useEffect, useId, useState } = React;

    const NS = 'desktopBallSettings';
    const ROW_KEY = '@dingniuniu/dsh-desktop-ball#dsh-desktop-ball';

    const zh = {
      summary: '调整 DSH 悬浮球的直径、不透明度与悬停气泡。',
      intro: '修改保存后立即应用到桌面上的悬浮球，无需重载插件。',
      sizeLabel: '悬浮球直径',
      sizeHint: '范围 48–96 DIP，默认 50。',
      sizeValue: '{value} DIP',
      opacityLabel: '不透明度',
      opacityHint: '范围 30%–100%，默认 60%；数值越低越淡。',
      opacityValue: '{value}%',
      bubbleLabel: '悬停气泡',
      bubbleHint: '鼠标停在球上时显示状态气泡；关闭后仍可拖动和右键菜单。',
      save: '保存',
      saving: '正在保存…',
      discard: '撤销修改',
      saved: '已保存并立即生效。',
      saveFailed: '保存失败，请重试。',
      dirty: '有未保存的修改',
      loading: '正在读取配置…',
      unavailable: '配置暂不可用。请确认插件已启用，然后重新打开本页。',
      readonly: '当前配置为只读。',
    };

    const en = {
      summary: 'Adjust the desktop ball diameter, opacity and hover bubble.',
      intro: 'Saved changes apply to the desktop ball immediately; the plugin is not reloaded.',
      sizeLabel: 'Ball diameter',
      sizeHint: '48–96 DIP, default 50.',
      sizeValue: '{value} DIP',
      opacityLabel: 'Opacity',
      opacityHint: '30%–100%, default 60%. Lower values make the ball fainter.',
      opacityValue: '{value}%',
      bubbleLabel: 'Hover bubble',
      bubbleHint: 'Show the status bubble while hovering the ball. Dragging and the context menu stay available when off.',
      save: 'Save',
      saving: 'Saving…',
      discard: 'Discard changes',
      saved: 'Saved and applied.',
      saveFailed: 'Save failed. Please try again.',
      dirty: 'Unsaved changes',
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
      '.dsb-value{min-width:62px;text-align:right;font-size:12px;font-variant-numeric:tabular-nums;color:var(--dsw-alias-label-secondary)}',
      '.dsb-switch{position:relative;display:inline-flex;align-items:center;width:34px;height:20px;padding:0;border:0;border-radius:999px;background:var(--dsw-alias-border-l3);cursor:pointer;transition:background .15s ease;flex:none}',
      '.dsb-switch:disabled{opacity:.45;cursor:default}',
      '.dsb-switch[aria-checked="true"]{background:var(--dsw-alias-brand-primary)}',
      '.dsb-knob{position:absolute;left:2px;width:16px;height:16px;border-radius:50%;background:#fff;box-shadow:0 1px 2px rgba(0,0,0,.25);transition:transform .15s ease}',
      '.dsb-switch[aria-checked="true"] .dsb-knob{transform:translateX(14px)}',
      '.dsb-footer{display:flex;align-items:center;flex-wrap:wrap;gap:8px}',
      '.dsb-btn{display:inline-flex;align-items:center;justify-content:center;height:30px;padding:0 14px;border-radius:8px;font-size:13px;font-weight:500;line-height:1;cursor:pointer;border:1px solid transparent}',
      '.dsb-btn:disabled{opacity:.45;cursor:default}',
      '.dsb-btn-primary{background:var(--dsw-alias-button-primary-fill);color:var(--dsw-alias-label-primary-foreground)}',
      '.dsb-btn-primary:not(:disabled):hover{background:var(--dsw-alias-button-primary-hover)}',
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
      return {
        size: Math.round(clampNumber(v.size, 48, 96, 50)),
        opacity: Math.round(clampNumber(v.opacity, 0.3, 1, 0.6) * 100) / 100,
        showBubble: v.showBubble === undefined ? true : Boolean(v.showBubble),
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

      const [draft, setDraft] = useState(null);
      const [saving, setSaving] = useState(false);
      const [message, setMessage] = useState(null);
      const baseId = useId();

      // A new Host revision (our save or another client's edit) replaces the draft.
      useEffect(() => {
        setDraft(null);
      }, [revision]);

      const current = draft === null ? saved : draft;
      const dirty = draft !== null && (
        current.size !== saved.size || current.opacity !== saved.opacity || current.showBubble !== saved.showBubble
      );

      const edit = useCallback((field, value) => {
        setMessage(null);
        setDraft((prev) => ({ ...(prev === null ? normalizeValues(form && form.state ? form.state.value : undefined) : prev), [field]: value }));
      }, [form]);

      const discard = useCallback(() => {
        setDraft(null);
        setMessage(null);
      }, []);

      const save = useCallback(async () => {
        if (!dirty || saving || !writable || !form) return;
        const ops = [];
        if (current.size !== saved.size) ops.push({ op: 'set', path: ['size'], value: current.size });
        if (current.opacity !== saved.opacity) ops.push({ op: 'set', path: ['opacity'], value: current.opacity });
        if (current.showBubble !== saved.showBubble) ops.push({ op: 'set', path: ['showBubble'], value: current.showBubble });
        if (ops.length === 0) return;
        setSaving(true);
        setMessage(null);
        try {
          const ok = await form.mutate(ops, revision);
          setMessage(ok ? 'saved' : 'saveFailed');
        } catch {
          setMessage('saveFailed');
        } finally {
          setSaving(false);
        }
      }, [dirty, saving, writable, form, current, saved, revision]);

      if (status === 'loading') return h(Note, { text: t('loading') });
      if (status !== 'ready' || !form) return h(Note, { text: t('unavailable') });

      const disabled = !writable || saving;
      const sizeId = baseId + '-size';
      const opacityId = baseId + '-opacity';
      const bubbleId = baseId + '-bubble';
      const messageText = message === 'saved' ? t('saved') : message === 'saveFailed' ? t('saveFailed') : dirty ? t('dirty') : !writable ? t('readonly') : '';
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
            id: bubbleId,
            label: t('bubbleLabel'),
            hint: t('bubbleHint'),
            checked: current.showBubble,
            disabled,
            onChange: (value) => edit('showBubble', value),
          }),
        ),
        h('div', { className: 'dsb-footer' },
          h('button', {
            type: 'button', className: 'dsb-btn dsb-btn-primary',
            disabled: disabled || !dirty, onClick: save,
          }, saving ? t('saving') : t('save')),
          h('button', {
            type: 'button', className: 'dsb-btn dsb-btn-ghost',
            disabled: disabled || !dirty, onClick: discard,
          }, t('discard')),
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
      inject: ['slots', 'locale'],
      apply(ctx) {
        ctx.effect(() => ctx.locale.register(NS, { zh, en }));
        ctx.slots.inject('plugins.row.config', () => ctx.slots.register({
          name: 'plugins.row.config',
          key: ROW_KEY,
          locale: NS,
        }, DesktopBallSettings));
      },
    };
  },
});
