import { useId } from 'react';
import { present } from '@/lib/present';

export interface SelectOption<V extends string = string> {
  value: V;
  label: string;
}

export function LabeledSelect<V extends string>({
  label,
  value,
  options,
  onChange,
  busy = false,
  inline = false,
  hiddenSuffix,
}: {
  label: string;
  hiddenSuffix?: string;
  value: V;
  options: ReadonlyArray<SelectOption<V>>;
  onChange: (value: V) => void;
  busy?: boolean;
  inline?: boolean;
}) {
  const id = useId();
  return (
    <div
      className={`flex min-w-0 flex-col gap-1 ${inline ? 'sm:flex-row sm:items-center sm:gap-2' : ''}`}
    >
      <label htmlFor={id} className="text-sm font-medium">
        {label}
        {hiddenSuffix !== undefined && (
          <>
            {' '}
            <span className="sr-only">{hiddenSuffix}</span>
          </>
        )}
      </label>
      <select
        id={id}
        value={value}
        aria-disabled={busy || undefined}
        onChange={(event) =>
          onChange(present(options[event.target.selectedIndex], 'the selected option').value)
        }
        className="h-10 max-w-full min-w-0 rounded-md border border-input bg-background px-2 text-base shadow-xs sm:px-3 pointer-fine:text-sm focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50"
      >
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    </div>
  );
}
