// CFG-CORE: rows for the configuration blocks (`haptics`, `light`, `triggerUses`, `dictation`, `handBackRules`, `input`),
// drawn from the native `catalog.settings` alone. A section names which rows it shows by path prefix; a new setting in
// a block appears in its section without page code. Changes apply at once and offer 「已生效 · 撤销」 (规范 1.2).
// UNIFY: every row is the shared `Row` with one of the shared fields (docs/ui-rules.md §积木).
import type { ReactNode } from 'react'
import type { Config, SettingRow } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { useUndo } from '../pad/undo'
import { AmountRow, ChoiceRow, ColorField, DecimalField, IntegerField, Row, Rows, SwitchRow, TextField } from '../blocks'
import { t } from '../i18n'

/** The value at `path` (`light.meter.gateDB`) in a configuration. */
export function settingValue(config: Config | null | undefined, path: string): unknown {
  let node: unknown = config
  for (const part of path.split('.')) node = (node as Record<string, unknown> | undefined)?.[part]
  return node
}
/** The rows under these prefixes (`light.`, `dictation.autoSend`), in the native order, without the excluded paths. */
export function settingRows(rows: SettingRow[] | undefined, prefixes: string[], exclude: string[] = []): SettingRow[] {
  return (rows ?? []).filter(row => prefixes.some(prefix => row.path === prefix || row.path.startsWith(prefix)) && !exclude.includes(row.path))
}
/** How a value reads in 「已生效 · 撤销」. */
export const shownValue = (value: unknown, label?: string) => value === undefined ? t('field.auto.label') : typeof value === 'boolean' ? t(value ? 'value.on.label' : 'value.off.label') : label ?? String(value)
/** 「光标速度 1600 → 1800」. */
export const changeText = (name: string, before: string, after: string) => t('undo.change.status', { name, before, after })
const whole = (...values: (number | null | undefined)[]) => values.every(value => value == null || Number.isInteger(value))
const decimalsOf = (step: number | undefined) => step === undefined ? undefined : (String(step).split('.')[1] ?? '').length

/**
 * TASTE-204: a number's unit goes with its value (「0.4 秒」), not after its name. The native labels still end in it
 * (「重复间隔（秒）」): a short bracket at the end, without a space, is taken as the unit. A longer one (「起亮音量（超底噪 dB）」)
 * stays in the name. Until the catalog carries a unit of its own.
 */
export function splitUnit(label: string): { title: string; unit?: string } {
  const match = /^(.*?)\s*[\uff08(]([^\s\uff08\uff09()]{1,4})[\uff09)]$/.exec(label)
  if (!match) return { title: label }
  const unit = match[2]
  return { title: match[1], unit: /^[%\u2030]$/.test(unit) ? unit : ` ${unit}` }
}

/** UI-0.6.1: the numbers that are a share of something (a press, a push, a speed), read and set in percent, as `dsctl`
 *  does (`Setting.Unit.percent` in CLISettings.swift). The configuration keeps the fraction. */
const percent = new Set(['cursorDeadzone', 'scrollDeadzone', 'zoomDeadzone', 'cursorOuterDeadzone', 'scrollOuterDeadzone', 'cursorAxisDeadzone', 'scrollAxisDeadzone',
  'slowReduction', 'gyroFine', 'stickEdge', 'safeThreshold', 'pressThreshold', 'light.brightness'])
const perSecond = new Set(['cursorSpeed', 'scrollSpeed'])
/** How a number (a parameter's name, or a `catalog.settings` path) is read: its name without the unit, the unit, and what the stored number is multiplied by. */
export function parameterUnit(path: string, label: string): { title: string; unit: string; scale: number } {
  if (percent.has(path)) return { title: label, unit: '%', scale: 100 }
  if (perSecond.has(path)) return { title: label, unit: t('unit.pointsPerSecond.label'), scale: 1 }
  const { title, unit = '' } = splitUnit(label)
  return { title, unit, scale: 1 }
}
/** A stored number as its row shows it, without the noise of the multiplication (0.29 × 100). */
export const scaled = (value: number, scale: number) => scale === 1 ? value : Number((value * scale).toFixed(4))
/** An `AmountRow`'s numbers for a stored value: what it shows is scaled, what it commits is the stored number again. */
export function amountProps({ value, min, max, step }: { value: number | undefined; min: number; max: number; step?: number }, scale: number, commit: (next: number | undefined) => void) {
  const shown = value === undefined ? undefined : scaled(value, scale)
  return { value: shown, min: scaled(min, scale), max: scaled(max, scale), step: step === undefined ? undefined : scaled(step, scale),
    decimals: scale === 1 || shown === undefined || Number.isInteger(shown) ? undefined : 1,
    onCommit: (next: number | undefined) => commit(next === undefined ? undefined : scaled(next, 1 / scale)) }
}

/** A scaled number in 「已生效 · 撤销」 (「92%」); anything else: undefined, read as it is stored. */
export function shownNumber(path: string, label: string, value: unknown): string | undefined {
  const { unit, scale } = parameterUnit(path, label)
  return typeof value === 'number' && scale !== 1 ? `${scaled(value, scale)}${unit}` : undefined
}

/** The field for a number setting: whole numbers when its range and step are whole, else decimals to the step. */
export function NumberSetting({ label, value, min, max, step, optional, disabled, onCommit }: { label: string; value: number | undefined; min?: number | null; max?: number | null; step?: number; optional?: boolean; disabled?: boolean; onCommit: (next: number | undefined) => void }) {
  return whole(min, max, step) && (step !== undefined || (min != null && max != null && max - min >= 10))
    ? <IntegerField label={label} value={value} min={min} max={max} step={step} optional={optional as true} disabled={disabled} onCommit={onCommit} />
    : <DecimalField label={label} value={value} min={min} max={max} step={step} decimals={decimalsOf(step) === undefined ? undefined : Math.max(2, decimalsOf(step)!)} optional={optional as true} disabled={disabled} onCommit={onCommit} />
}

/** TASTE-507: one `catalog.settings` row's option row, as `SettingRows` and the 「选项 + 情境」 pages draw it. Null while
 *  there is no draft, or for a path the native catalog does not have. */
export function useSettingRow(model: DSControlModel): (path: string) => ReactNode {
  const offer = useUndo()
  return (path: string) => {
    const row = model.envelope?.catalog.settings?.find(item => item.path === path)
    if (!model.draft || !model.envelope || !row) return null
    const draft = model.fullDraft ?? model.draft, defaults = model.envelope.defaults
    const shown = (value: unknown) => shownNumber(row.path, row.label, value) ?? shownValue(value, row.options?.find(option => option.value === value)?.label)
    const change = (before: unknown, next: unknown) => {
      if (before === next) return
      void model.applyParameter(row.path, next)
      offer(changeText(row.label, shown(before), shown(next)), () => void model.applyParameter(row.path, before))
    }
    const stored = settingValue(draft, row.path), value = stored === undefined && !row.optional ? settingValue(defaults, row.path) : stored
    const common = { setting: row.path, error: model.field(row.path) }
    if (row.kind === 'boolean') return <SwitchRow key={row.path} {...common} title={row.label} checked={value === true} onChange={next => change(value, next)} />
    if (row.options) return <ChoiceRow key={row.path} {...common} title={row.label} value={String(value ?? '')} options={row.options} onChange={next => change(value, next)} />
    if (row.kind === 'number' && row.min != null && row.max != null) {
      const { title, unit, scale } = parameterUnit(row.path, row.label)
      return <AmountRow key={row.path} {...common} title={title} unit={unit} optional={row.optional}
        {...amountProps({ value: value as number | undefined, min: row.min, max: row.max, step: row.step }, scale, next => change(value, next))} />
    }
    return <Row key={row.path} {...common} title={row.label}>
      {row.kind === 'color' ? <ColorField label={row.label} value={String(value ?? '#ffffff')} onCommit={next => change(value, next)} />
        : row.kind === 'number' ? <NumberSetting label={row.label} value={value as number | undefined} min={row.min} max={row.max} step={row.step} optional={row.optional}
          onCommit={next => change(value, next)} />
        : <TextField label={row.label} value={String(value ?? '')} onCommit={next => change(value, next)} />}
    </Row>
  }
}

export function SettingRows({ model, prefixes, exclude }: { model: DSControlModel; prefixes: string[]; exclude?: string[] }) {
  const draw = useSettingRow(model)
  const rows = settingRows(model.envelope?.catalog.settings, prefixes, exclude)
  if (!model.draft || !model.envelope || rows.length === 0) return null
  return <Rows>{rows.map(row => draw(row.path))}</Rows>
}
