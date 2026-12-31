// CFG-CORE: the group of `parameters` rows (one of `groups`), moved out of SettingsView so each settings section can
// show its own. Rows change at once and offer 「已生效 · 撤销」 (规范 1.2).
// UNIFY: an `OptionGroup` of shared rows (UI-0.6.1: it stands on the slab, so no card around it); the groups are named by id and their titles come from the dictionary.
import { useRef, type ReactNode } from 'react'
import type { Catalog } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { useUndo } from '../pad/undo'
import { AmountRow, ChoiceRow, OptionGroup, RareRows, Row, Rows, SwitchRow } from '../blocks'
import { t } from '../i18n'
import { OverrideMark } from '../components/ProfileBar'
import { clock } from '../components/RemindersPanel'
import { NumberSetting, amountProps, changeText, parameterUnit, shownNumber, shownValue } from './SettingRows'

type Parameter = Catalog['parameters'][number]
export type ParameterGroup = 'cursor' | 'repeat' | 'touchpad' | 'alarms' | 'controller' | 'trigger'
// Unknown parameters fall into the first group so nothing editable disappears.
const groups: [ParameterGroup, (path: string) => boolean][] = [
  ['cursor', path => /^(cursor|scroll|zoom|slow|fast|invert|stickEdge|gyro)/.test(path)],
  // CFG-INPUT: the timing constants (design 4.2) sit with the long-press rows.
  ['repeat', path => /^(repeat|optionsHold|combo|web|padShoulder)/.test(path) || /^(l1HoldTime|r1HoldTime|stickClickTime)$/.test(path)],
  ['touchpad', path => path.startsWith('touchpad')],
  ['alarms', path => path.endsWith('ReminderMinutes') || path.startsWith('workday') || path === 'reminderVolume'],
  // Drawn by 设置 › 手柄 (手柄锁) and 设置 › Agent (the reaction window), each by name.
  ['controller', path => ['swapConfirm', 'idleSleepMinutes', 'lockScreenOnLock', 'agentStepDelay'].includes(path)],
  // CFG-CORE: the safety wall's threshold (was --safe-threshold) sits with the trigger rows, not in the first group.
  ['trigger', path => path === 'safeThreshold' || path === 'pressThreshold'],
]
/** The group a parameter belongs to (unknown ones fall into the first, so nothing editable disappears). */
export const parameterGroup = (path: string): ParameterGroup => (groups.find(([, test]) => test(path)) ?? groups[0])[0]
/** 规范 1.1：很少改、又容易改坏的，收在各组最后一行「更多」里。 */
const rare = new Set(['zoomDeadzone', 'zoomInterval', 'slowReduction', 'fastIncrease', 'comboWindow', 'touchpadAcceleration', 'touchpadHoldThreshold',
  // CFG-INPUT
  'cursorOuterDeadzone', 'scrollOuterDeadzone', 'cursorAxisDeadzone', 'scrollAxisDeadzone', 'stickClickTime', 'comboDoubleWindow', 'padShoulderHold',
  'webTapTime', 'webChordWindow', 'webRepeatDelay', 'webPadInterval', 'webStickInterval', 'touchpadMaxGap', 'stickEdge'])
/** 数字框编辑中 ↑ ↓ 每次加减多少。没写的按范围自己定。 */
export const steps: Record<string, number> = {
  cursorSpeed: 50, scrollSpeed: 50, cursorDeadzone: 0.01, scrollDeadzone: 0.01, slowReduction: 0.05, fastIncrease: 0.1,
  zoomDeadzone: 0.01, zoomInterval: 0.05, repeatDelay: 0.05, repeatInterval: 0.01, touchpadSensitivity: 0.05, touchpadDeadzone: 1,
  touchpadAcceleration: 0.1, optionsHoldThreshold: 0.05, comboWindow: 0.01, touchpadHoldThreshold: 0.05, reminderVolume: 5, safeThreshold: 0.01,
  cursorCurve: 0.1, scrollCurve: 0.1, cursorOuterDeadzone: 0.01, scrollOuterDeadzone: 0.01, cursorAxisDeadzone: 0.01, scrollAxisDeadzone: 0.01,
  pressThreshold: 0.01, l1HoldTime: 0.05, r1HoldTime: 0.05, stickClickTime: 0.05, comboHoldTime: 0.05, comboDoubleWindow: 0.01,
  webTapTime: 0.01, webChordWindow: 0.01, webRepeatDelay: 0.05, webPadInterval: 0.01, webStickInterval: 0.01, padShoulderHold: 0.05, touchpadMaxGap: 0.01, stickEdge: 0.01, gyroSpeed: 1, gyroSideways: 0.1, gyroSmoothing: 0.01,
}
/** 参数自己的单位和改完后的反馈（例如提醒音量停下来后放一句试听）。 */
const sliders: Record<string, { unit: string; after?: (model: DSControlModel) => void }> = {
  reminderVolume: { unit: '%', after: model => void model.previewReminder('water') },
}
const minutes = (value: number) => value === 0 ? t('duration.never.label') : value % 60 === 0 ? t('duration.hours.label', { count: value / 60 }) : t('duration.minutes.label', { count: value })
export const optionLabel = (parameter: Parameter, option: number) => parameter.path.startsWith('workday') ? clock(option)
  : option === 0 && parameter.path.endsWith('ReminderMinutes') ? t('value.off.label') : minutes(option)
/** 组内先后：开工、下班在前，再是各个提醒。没写的保持原来的顺序。 */
const order = ['workdayStart', 'workdayEnd', 'standReminderMinutes', 'waterReminderMinutes', 'reminderVolume']
const rank = (path: string) => order.includes(path) ? order.indexOf(path) : -1
const shown = (parameter: Parameter, value: unknown) => shownNumber(parameter.path, parameter.label, value)
  ?? shownValue(value, parameter.options && typeof value === 'number' ? optionLabel(parameter, value) : undefined)

/** TASTE-507: one parameter's option row (`parameters.<path>`), as the cards and the 「选项 + 情境」 pages draw it. Null
 *  while there is no draft, or for a path the native catalog does not have. */
export function useParameterRow(model: DSControlModel): (path: string) => ReactNode {
  const offer = useUndo()
  // ← → change the value at every step: the feedback after it (a sample of the reminder voice) waits until they stop.
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  const settle = (run: () => void) => { clearTimeout(timer.current); timer.current = setTimeout(run, 400) }
  return (name: string) => {
    const parameter = model.envelope?.catalog.parameters.find(item => item.path === name)
    if (!model.draft || !parameter) return null
    const { draft } = model
    /** 规范 1.2：改了马上生效，底部出「已生效 · 撤销」。 */
    const change = (before: unknown, next: unknown) => {
      const path = `parameters.${parameter.path}`
      if (before === next) return
      void model.applyParameter(path, next)
      offer(changeText(parameter.label, shown(parameter, before), shown(parameter, next)), () => void model.applyParameter(path, before))
    }
    const path = `parameters.${parameter.path}`, value = draft.parameters[parameter.path]
    const common = { setting: path, mark: <OverrideMark model={model} path={path} />, error: model.field(path) }
    if (parameter.kind === 'boolean') return <SwitchRow key={path} {...common} title={parameter.label} checked={value === true} onChange={next => change(value, next)} />
    if (parameter.options) return <ChoiceRow key={path} {...common} title={parameter.label} value={Number(value)}
      options={parameter.options.map(option => ({ value: option, label: optionLabel(parameter, option) }))} onChange={next => change(value, next)} />
    if (parameter.min == null || parameter.max == null) return <Row key={path} {...common} title={parameter.label}>
      <NumberSetting label={parameter.label} value={value as number} min={parameter.min} max={parameter.max} step={steps[parameter.path]}
        onCommit={next => { if (next !== undefined) change(value, next) }} />
    </Row>
    const own = sliders[parameter.path], { title, unit, scale } = own ? { title: parameter.label, unit: own.unit, scale: 1 } : parameterUnit(parameter.path, parameter.label)
    return <AmountRow key={path} {...common} title={title} unit={unit}
      {...amountProps({ value: Number(value), min: parameter.min, max: parameter.max, step: steps[parameter.path] }, scale,
        next => { if (next === undefined) return; change(value, next); if (own?.after) settle(() => own.after!(model)) })} />
  }
}

/** One group (the 提醒 page's 通用, on the slab): its rows, then `extra`, then the rare ones under 「更多」. Nothing when the group has no rows. */
export function ParameterRows({ model, group, extra, exclude = [] }: { model: DSControlModel; group: ParameterGroup; extra?: ReactNode; exclude?: string[] }) {
  const draw = useParameterRow(model)
  if (!model.draft || !model.envelope) return null
  const { catalog } = model.envelope
  const row = (parameter: Parameter) => draw(parameter.path)
  const belongs = groups.find(([name]) => name === group)![1]
  const members = catalog.parameters.filter(parameter => !exclude.includes(parameter.path) && (groups.find(([, test]) => test(parameter.path))?.[1] ?? groups[0][1]) === belongs)
    .sort((a, b) => rank(a.path) - rank(b.path))
  const more = members.filter(parameter => rare.has(parameter.path))
  if (members.length === 0 && !extra) return null
  return <div data-group={group}><OptionGroup title={t.of('settings.group', `${group}.title`)}>
    <Rows>{members.filter(parameter => !rare.has(parameter.path)).map(row)}</Rows>
    {extra}
    <RareRows count={more.length} pageRows={members.length}>{more.map(row)}</RareRows>
  </OptionGroup></div>
}
