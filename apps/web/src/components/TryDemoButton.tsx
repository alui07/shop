import { useStartDemo } from '@/hooks/useStartDemo';
import { cn } from '@/lib/utils';

export function DemoButton({
  label = 'Try the demo',
  className,
  busy,
  onClick,
}: {
  label?: string;
  className: string;
  busy: boolean;
  onClick: () => void;
}) {
  // aria-disabled rather than disabled, so the button keeps focus while the demo starts.
  return (
    <button
      type="button"
      aria-disabled={busy}
      className={cn(className, 'aria-disabled:pointer-events-none aria-disabled:opacity-50')}
      onClick={onClick}
    >
      {label}
    </button>
  );
}

export function TryDemoButton({
  label,
  className,
  wrapperClassName,
}: {
  label?: string;
  className: string;
  wrapperClassName: string;
}) {
  const { busy, failure, start } = useStartDemo();

  return (
    <div className={wrapperClassName}>
      <DemoButton label={label} className={className} busy={busy} onClick={start} />
      {failure && (
        <p role="alert" className="text-sm">
          {failure}
        </p>
      )}
    </div>
  );
}
