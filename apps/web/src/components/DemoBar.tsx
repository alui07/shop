import { useEffect, useRef, useState } from 'react';
import type { DemoSession } from '@/hooks/useDemoSession';
import { demoTimeLeft } from '@/lib/demoMessages';
import { PAGE_CONTAINER } from '@/lib/layout';
import { TryDemoButton } from './TryDemoButton';

const MINUTE_MS = 60_000;

function TimeLeft({ endsAt }: { endsAt: string }) {
  const end = new Date(endsAt).getTime();
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    const remaining = end - Date.now();
    if (remaining <= 0) {
      return undefined;
    }
    const timer = setTimeout(() => setNow(Date.now()), remaining % MINUTE_MS || MINUTE_MS);
    return () => clearTimeout(timer);
  }, [end, now]);

  return <p className="tabular-nums">{demoTimeLeft(end - now)}</p>;
}

/** Stays mounted without a demo, so that it can tell a demo that starts from one already running. */
export function DemoBar({ demo }: { demo: DemoSession }) {
  const barRef = useRef<HTMLElement>(null);
  const previousKind = useRef(demo.kind);

  useEffect(() => {
    const previous = previousKind.current;
    previousKind.current = demo.kind;
    // The control the visitor pressed can disappear with the change; take over the focus it dropped.
    if (
      previous !== 'unknown' &&
      previous !== demo.kind &&
      document.activeElement === document.body
    ) {
      barRef.current?.focus();
    }
  }, [demo.kind]);

  if (demo.kind !== 'active' && demo.kind !== 'ended') {
    return null;
  }

  return (
    <section
      ref={barRef}
      tabIndex={-1}
      aria-label="Demo"
      className="border-b bg-muted text-sm focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ring"
    >
      <div className={`${PAGE_CONTAINER} flex flex-wrap items-center gap-x-4 gap-y-2 py-2`}>
        {demo.kind === 'active' && <TimeLeft key={demo.endsAt} endsAt={demo.endsAt} />}
        <p role="status" className="font-medium">
          {demo.kind === 'ended' && 'Your demo has ended'}
        </p>
        {demo.kind === 'ended' && demo.canRestart && (
          <TryDemoButton
            label="Start a new demo"
            className="inline-flex h-9 items-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground"
            wrapperClassName="flex flex-wrap items-center gap-x-4 gap-y-2"
          />
        )}
      </div>
    </section>
  );
}
