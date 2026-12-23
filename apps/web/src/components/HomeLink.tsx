import { useLinkProps } from '@tanstack/react-router';

/** A catalog link whose current state the caller decides; the router would mark it on every query. */
export function HomeLink({
  category,
  current = false,
  className,
  children,
}: {
  category?: string;
  current?: boolean;
  className: string;
  children: string;
}) {
  const linkProps = useLinkProps({ to: '/', search: { category } });
  return (
    <a {...linkProps} className={className} aria-current={current ? 'page' : undefined}>
      {children}
    </a>
  );
}
