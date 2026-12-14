import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Button, Dialog, Field, Icon, Menu, SegmentedControl, Switch, TextArea, TextInput } from '@desktop/ui';
import { formatInterfaceMessage } from './localization.mjs';

const ui = (text, values) => formatInterfaceMessage({ defaultMessage: text }, values);

const INTERVALS = [
  { value: 'every 30m', label: '30分钟' },
  { value: 'every 1h', label: '1小时' },
  { value: 'every 2h', label: '2小时' },
  { value: 'every 6h', label: '6小时' },
  { value: 'every 12h', label: '12小时' },
];

const WEEKDAYS = [
  { day: 1, label: '一' },
  { day: 2, label: '二' },
  { day: 3, label: '三' },
  { day: 4, label: '四' },
  { day: 5, label: '五' },
  { day: 6, label: '六' },
  { day: 0, label: '日' },
];

const TIME_SLOTS = [
  '07:00', '08:00', '08:30', '09:00', '09:30', '10:00', '11:00', '12:00',
  '13:00', '14:00', '15:00', '16:00', '17:00', '18:00', '19:00', '20:00',
  '21:00', '22:00', '23:00', '00:00',
];

const CUSTOM_PRESETS = [
  { expr: '0 9 * * 1-5', label: '工作日 09:00' },
  { expr: '0 8 * * *', label: '每天 08:00' },
  { expr: '0 16 * * 5', label: '周五 16:00' },
  { expr: '0 9 1 * *', label: '每月 1 日 09:00' },
  { expr: 'every 2h', label: '每 2 小时' },
  { expr: 'in 30m', label: '30 分钟后一次' },
];

function parseSchedule(raw) {
  const trimmed = (raw || '').trim();
  const lower = trimmed.toLowerCase();
  if (INTERVALS.some(item => item.value === lower)) {
    return { cadence: 'interval', hour: 9, minute: 0, weekdays: [1], intervalSpec: lower };
  }
  const parts = trimmed.split(/\s+/);
  if (parts.length === 5 && parts[2] === '*' && parts[3] === '*') {
    const m = Number(parts[0]);
    const h = Number(parts[1]);
    if (Number.isInteger(m) && m >= 0 && m <= 59 && Number.isInteger(h) && h >= 0 && h <= 23) {
      const dow = parts[4];
      if (dow === '*') return { cadence: 'daily', hour: h, minute: m, weekdays: [1], intervalSpec: 'every 2h' };
      if (dow === '1-5') return { cadence: 'weekdays', hour: h, minute: m, weekdays: [1, 2, 3, 4, 5], intervalSpec: 'every 2h' };
      const rawDays = dow.split(',');
      const days = rawDays.map(Number).filter(n => Number.isInteger(n) && n >= 0 && n <= 6);
      if (days.length > 0 && days.length === rawDays.length) {
        return { cadence: 'weekly', hour: h, minute: m, weekdays: [...new Set(days)], intervalSpec: 'every 2h' };
      }
    }
  }
  return { cadence: 'custom', hour: 9, minute: 0, weekdays: [1], intervalSpec: 'every 2h' };
}

function buildSchedule(parsed, customText) {
  switch (parsed.cadence) {
    case 'daily':
      return `${parsed.minute} ${parsed.hour} * * *`;
    case 'weekdays':
      return `${parsed.minute} ${parsed.hour} * * 1-5`;
    case 'weekly': {
      const sorted = (parsed.weekdays.length ? parsed.weekdays : [1]).slice().sort((a, b) => a - b);
      return `${parsed.minute} ${parsed.hour} * * ${sorted.join(',')}`;
    }
    case 'interval':
      return parsed.intervalSpec;
    default:
      return customText;
  }
}

function formatClock(hour, minute) {
  return `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`;
}

function shortFolder(path) {
  const clean = (path || '').trim().replace(/\/+$/, '');
  if (!clean) return '';
  const parts = clean.split('/').filter(Boolean);
  if (parts.length <= 2) return clean;
  return `…/${parts.slice(-2).join('/')}`;
}

export function ScheduledEditor({ snapshot, action }) {
  const editor = snapshot.scheduledEditor || null;
  const open = Boolean(editor?.open);
  const lastDraftRef = useRef(null);
  if (editor?.draft) lastDraftRef.current = editor.draft;
  const sourceDraft = editor?.draft || lastDraftRef.current;

  const [name, setName] = useState('');
  const [prompt, setPrompt] = useState('');
  const [schedule, setSchedule] = useState('0 9 * * 1-5');
  const [parsed, setParsed] = useState(() => parseSchedule('0 9 * * 1-5'));
  const [workdir, setWorkdir] = useState('');
  const [enabled, setEnabled] = useState(true);
  const [editingPath, setEditingPath] = useState(false);

  const nameRef = useRef(null);
  const promptRef = useRef(null);
  const loadedIdRef = useRef(null);

  const draftId = sourceDraft?.id || '';
  const isEditingExisting = Boolean(sourceDraft?.jobID);
  const saving = Boolean(editor?.saving);
  const error = editor?.error || '';

  // Sync fresh draft whenever a new editor session opens
  useLayoutEffect(() => {
    if (!open || !sourceDraft || loadedIdRef.current === sourceDraft.id) return;
    loadedIdRef.current = sourceDraft.id;
    const nextSchedule = sourceDraft.schedule || '0 9 * * 1-5';
    setName(sourceDraft.name || '');
    setPrompt(sourceDraft.prompt || '');
    setSchedule(nextSchedule);
    setParsed(parseSchedule(nextSchedule));
    setWorkdir(sourceDraft.workdir || '');
    setEnabled(sourceDraft.enabled !== false);
    setEditingPath(false);
  }, [open, draftId]);

  // Accept directory chosen from native NSOpenPanel
  useEffect(() => {
    if (open && editor?.pickedWorkdir && editor.pickedWorkdirRevision) {
      setWorkdir(editor.pickedWorkdir);
      setEditingPath(false);
    }
  }, [open, editor?.pickedWorkdir, editor?.pickedWorkdirRevision]);

  // Focus first empty field cleanly when opened
  useLayoutEffect(() => {
    if (!open) return;
    const frame = requestAnimationFrame(() => {
      const target = !(sourceDraft?.name || '').trim() ? nameRef.current : promptRef.current;
      target?.focus();
    });
    return () => cancelAnimationFrame(frame);
  }, [open, draftId]);

  const effectiveSchedule = useMemo(
    () => (parsed.cadence === 'custom' ? schedule : buildSchedule(parsed, schedule)),
    [parsed, schedule]
  );

  const valid = Boolean(name.trim() && prompt.trim() && effectiveSchedule.trim());

  const cue = (kind) => action('scheduledCue', kind);

  const updateCadence = (next) => {
    if (next === parsed.cadence || saving) return;
    const updated = { ...parsed, cadence: next };
    setParsed(updated);
    if (next !== 'custom') setSchedule(buildSchedule(updated, schedule));
    cue('workspaceTab');
  };

  const selectTime = (hhmm) => {
    const [h, m] = hhmm.split(':').map(Number);
    if (!Number.isInteger(h) || !Number.isInteger(m)) return;
    const updated = { ...parsed, hour: h, minute: m };
    setParsed(updated);
    setSchedule(buildSchedule(updated, schedule));
    cue('menuSelect');
  };

  const toggleWeekday = (day) => {
    if (saving) return;
    const exists = parsed.weekdays.includes(day);
    let nextDays = parsed.weekdays;
    if (exists && parsed.weekdays.length > 1) {
      nextDays = parsed.weekdays.filter(d => d !== day);
    } else if (!exists) {
      nextDays = [...parsed.weekdays, day];
    }
    const updated = { ...parsed, weekdays: nextDays };
    setParsed(updated);
    setSchedule(buildSchedule(updated, schedule));
    cue('softTap');
  };

  const selectInterval = (value) => {
    if (saving || value === parsed.intervalSpec) return;
    const updated = { ...parsed, intervalSpec: value };
    setParsed(updated);
    setSchedule(value);
    cue('softTap');
  };

  const handleClose = () => {
    if (saving) return;
    action('scheduledClose', draftId);
  };

  const handleSubmit = (event) => {
    event?.preventDefault();
    if (!valid || saving) return;
    action('scheduledSave', {
      id: draftId,
      jobID: sourceDraft?.jobID || null,
      name: name.trim(),
      prompt: prompt.trim(),
      schedule: effectiveSchedule.trim(),
      workdir: workdir.trim(),
      enabled,
    });
  };

  const cadenceSegments = useMemo(() => [
    { value: 'weekdays', label: ui('工作日') },
    { value: 'daily', label: ui('每天') },
    { value: 'weekly', label: ui('每周') },
    { value: 'interval', label: ui('间隔') },
    { value: 'custom', label: ui('自定义') },
  ], []);

  const intervalSegments = useMemo(
    () => INTERVALS.map(item => ({ value: item.value, label: ui(item.label) })),
    []
  );

  const currentClock = formatClock(parsed.hour, parsed.minute);
  const timeOptions = useMemo(() => (
    TIME_SLOTS.includes(currentClock) ? TIME_SLOTS : [...TIME_SLOTS, currentClock].sort()
  ), [currentClock]);

  const timeMenu = (
    <Menu.Root onOpenChange={opened => { if (opened) cue('menuOpen'); }}>
      <Menu.Trigger
        render={
          <Button
            type="button"
            variant="secondary"
            size="sm"
            disabled={saving}
            className="scheduled-time-trigger"
          >
            <Icon name="Clock" size="xs" />
            <span className="scheduled-tabular">{currentClock}</span>
            <Icon name="CaretDown" size="xs" />
          </Button>
        }
      />
      <Menu.Popup align="start" sideOffset={4} className="scheduled-time-menu">
        {timeOptions.map(slot => (
          <Menu.Item
            key={slot}
            onClick={() => selectTime(slot)}
            className="scheduled-tabular"
          >
            <span className="scheduled-menu-row">
              <span>{slot}</span>
              {slot === currentClock && <Icon name="Check" size="xs" />}
            </span>
          </Menu.Item>
        ))}
      </Menu.Popup>
    </Menu.Root>
  );

  if (!sourceDraft) return null;

  return (
    <Dialog.Root
      open={open}
      onOpenChange={(next) => { if (!next) handleClose(); }}
    >
      <Dialog.Popup
        size="md"
        className="scheduled-dialog"
        initialFocus={!(sourceDraft.name || '').trim() ? nameRef : promptRef}
      >
        <Dialog.Header>
          {ui(isEditingExisting ? '编辑定时任务' : '新建定时任务')}
        </Dialog.Header>

        <form
          className="scheduled-form"
          onSubmit={handleSubmit}
          onKeyDown={(event) => {
            if ((event.metaKey || event.ctrlKey) && event.key === 'Enter' && valid && !saving) {
              event.preventDefault();
              handleSubmit();
            }
          }}
        >
          <Field>
            <label htmlFor="scheduled-name" className="scheduled-label">{ui('名称')}</label>
            <TextInput
              ref={nameRef}
              id="scheduled-name"
              value={name}
              disabled={saving}
              placeholder={ui('每日简报')}
              onChange={(event) => setName(event.target.value)}
            />
          </Field>

          <Field>
            <label htmlFor="scheduled-prompt" className="scheduled-label">{ui('指令')}</label>
            <TextArea
              ref={promptRef}
              id="scheduled-prompt"
              rows={4}
              value={prompt}
              disabled={saving}
              placeholder={ui('每次运行时要做的事…')}
              className="scheduled-textarea"
              onChange={(event) => setPrompt(event.target.value)}
            />
          </Field>

          <Field>
            <span className="scheduled-label">{ui('频率')}</span>
            <SegmentedControl
              fullWidth
              size="sm"
              aria-label={ui('频率')}
              disabled={saving}
              value={parsed.cadence}
              onChange={updateCadence}
              segments={cadenceSegments}
            />

            <div className="scheduled-cadence-detail" key={parsed.cadence}>
              {(parsed.cadence === 'weekdays' || parsed.cadence === 'daily') && (
                <div className="scheduled-inline-row">
                  {timeMenu}
                </div>
              )}

              {parsed.cadence === 'weekly' && (
                <div className="scheduled-inline-row scheduled-weekly-row">
                  <div className="scheduled-weekdays" role="group" aria-label={ui('星期')}>
                    {WEEKDAYS.map(({ day, label }) => {
                      const active = parsed.weekdays.includes(day);
                      return (
                        <button
                          key={day}
                          type="button"
                          disabled={saving}
                          data-active={active ? 'true' : 'false'}
                          className="scheduled-day-pill"
                          onClick={() => toggleWeekday(day)}
                        >
                          {ui(label)}
                        </button>
                      );
                    })}
                  </div>
                  {timeMenu}
                </div>
              )}

              {parsed.cadence === 'interval' && (
                <SegmentedControl
                  fullWidth
                  size="sm"
                  aria-label={ui('间隔')}
                  disabled={saving}
                  value={parsed.intervalSpec}
                  onChange={selectInterval}
                  segments={intervalSegments}
                />
              )}

              {parsed.cadence === 'custom' && (
                <div className="scheduled-inline-row">
                  <TextInput
                    value={schedule}
                    disabled={saving}
                    placeholder="0 9 * * 1-5"
                    className="scheduled-cron-input"
                    onChange={(event) => setSchedule(event.target.value)}
                  />
                  <Menu.Root onOpenChange={opened => { if (opened) cue('menuOpen'); }}>
                    <Menu.Trigger
                      render={
                        <Button type="button" variant="secondary" size="sm" disabled={saving}>
                          <span>{ui('常用')}</span>
                          <Icon name="CaretDown" size="xs" />
                        </Button>
                      }
                    />
                    <Menu.Popup align="end" sideOffset={4}>
                      {CUSTOM_PRESETS.map(preset => (
                        <Menu.Item
                          key={preset.expr}
                          onClick={() => {
                            setSchedule(preset.expr);
                            cue('menuSelect');
                          }}
                        >
                          <span className="scheduled-preset-item">
                            <span>{ui(preset.label)}</span>
                            <span className="scheduled-preset-expr">{preset.expr}</span>
                          </span>
                        </Menu.Item>
                      ))}
                    </Menu.Popup>
                  </Menu.Root>
                </div>
              )}
            </div>
          </Field>

          <Field>
            <span className="scheduled-label">{ui('目录')}</span>
            {editingPath ? (
              <div className="scheduled-inline-row">
                <TextInput
                  value={workdir}
                  disabled={saving}
                  placeholder="/path/to/folder"
                  className="scheduled-cron-input"
                  autoFocus
                  onChange={(event) => setWorkdir(event.target.value)}
                  onKeyDown={(event) => {
                    if (event.key === 'Enter') {
                      event.preventDefault();
                      setEditingPath(false);
                    }
                  }}
                />
                <Button
                  type="button"
                  variant="secondary"
                  size="sm"
                  disabled={saving}
                  onClick={() => { setEditingPath(false); cue('softTap'); }}
                >
                  {ui('完成')}
                </Button>
              </div>
            ) : (
              <div className="scheduled-folder-row">
                <button
                  type="button"
                  className="scheduled-folder-display"
                  disabled={saving}
                  title={workdir || ui('默认工作区')}
                  onClick={() => { setEditingPath(true); cue('softTap'); }}
                >
                  <Icon name="Folder" size="sm" />
                  <span className="scheduled-folder-text">
                    {workdir ? shortFolder(workdir) : ui('默认工作区')}
                  </span>
                </button>
                <Button
                  type="button"
                  variant="secondary"
                  size="sm"
                  disabled={saving}
                  onClick={() => action('scheduledChooseFolder', workdir)}
                >
                  {ui('更改')}
                </Button>
              </div>
            )}
          </Field>

          {error && (
            <p role="alert" className="scheduled-error">{error}</p>
          )}

          <Dialog.Footer className="scheduled-footer">
            <label className="scheduled-switch">
              <Switch
                checked={enabled}
                disabled={saving}
                onCheckedChange={(next) => {
                  setEnabled(next);
                  cue(next ? 'toggleOn' : 'toggleOff');
                }}
              />
              <span>{ui('启用')}</span>
            </label>
            <div className="scheduled-footer-actions">
              <Button type="button" variant="secondary" disabled={saving} onClick={handleClose}>
                {ui('取消')}
              </Button>
              <Button type="submit" variant="primary" disabled={!valid || saving}>
                {ui(saving ? '正在保存…' : isEditingExisting ? '保存' : '创建')}
              </Button>
            </div>
          </Dialog.Footer>
        </form>
      </Dialog.Popup>
    </Dialog.Root>
  );
}
