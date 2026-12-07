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
}: {
  label: string;
  value: V;
  options: ReadonlyArray<SelectOption<V>>;
  onChange: (value: V) => void;
  busy?: boolean;
}) {
  const id = useId();
  return (
    <div className="flex flex-col gap-1">
      <label htmlFor={id} className="text-sm font-medium">
        {label}
      </label>
      <select
        id={id}
        value={value}
        aria-disabled={busy || undefined}
        onChange={(event) =>
          onChange(present(options[event.target.selectedIndex], 'the selected option').value)
        }
        className="h-9 rounded-md border border-input bg-background px-3 text-sm shadow-xs focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50"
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
