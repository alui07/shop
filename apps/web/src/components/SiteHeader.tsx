import { useQuery } from '@tanstack/react-query';
import { meQuery } from '@/api/session';
import { useIsPhone } from '@/hooks/useIsPhone';
import { useShowsRoute } from '@/hooks/useShowsRoute';
import { useStartDemo } from '@/hooks/useStartDemo';
import { PAGE_CONTAINER } from '@/lib/layout';
import { STORE_NAME } from '@/lib/store';
import { CartLink } from './CartLink';
import { CategoryNav } from './CategoryNav';
import { HeaderSearch } from './HeaderSearch';
import { HomeLink } from './HomeLink';
import { SignInLink } from './SignInLink';
import { DemoButton } from './TryDemoButton';
import { UserMenu } from './UserMenu';

const NAV_LINK_CLASS =
  'inline-flex min-h-10 items-center rounded-sm whitespace-nowrap hover:underline [&.active]:font-semibold';

export function SiteHeader() {
  const { data: me, isPending } = useQuery(meQuery);
  const inAdmin = useShowsRoute('/admin');

  const isPhone = useIsPhone();
  const account = !isPending && me?.authenticated && (
    <UserMenu me={me} linkClassName={NAV_LINK_CLASS} />
  );
  const demo = useStartDemo();
  const offersDemo = !isPending && !me?.authenticated && me?.demoAvailable === true && !inAdmin;
  const signedOutAction = offersDemo ? (
    <DemoButton className={NAV_LINK_CLASS} busy={demo.busy} onClick={demo.start} />
  ) : (
    <SignInLink className={NAV_LINK_CLASS} />
  );
  // On phones this sits beside the wordmark, so it has to come before the search in the DOM too.
  const shortcut = me?.roles.includes('customer') ? (
    <CartLink className={NAV_LINK_CLASS} />
  ) : (
    !isPending && !me?.authenticated && signedOutAction
  );

  return (
    <header className="border-b">
      <div
        className={`${PAGE_CONTAINER} flex flex-wrap items-center gap-x-4 gap-y-2 py-3 sm:gap-x-8 sm:gap-y-3 sm:py-4`}
      >
        <HomeLink className="rounded-sm text-2xl font-bold whitespace-nowrap">
          {STORE_NAME}
        </HomeLink>
        {isPhone && <div className="ml-auto">{shortcut}</div>}
        {!inAdmin && <HeaderSearch />}
        {(!isPhone || account) && (
          <nav
            aria-label="Main"
            className={`flex w-full min-w-0 flex-wrap items-center gap-x-4 gap-y-1 sm:w-auto sm:gap-x-5 ${inAdmin ? 'sm:ml-auto' : ''}`}
          >
            {account}
            {!isPhone && shortcut}
          </nav>
        )}
        {/* A row of its own, so a refused start moves nothing above it. */}
        {offersDemo && demo.failure && (
          <p role="alert" className="w-full text-right text-sm">
            {demo.failure}
          </p>
        )}
      </div>
      {!inAdmin && <CategoryNav />}
    </header>
  );
}
