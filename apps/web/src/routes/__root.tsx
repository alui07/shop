import type { QueryClient } from '@tanstack/react-query';
import { createRootRouteWithContext, Outlet } from '@tanstack/react-router';
import { DemoBar } from '@/components/DemoBar';
import { LoginFailedAlert } from '@/components/LoginFailedAlert';
import { SiteFooter } from '@/components/SiteFooter';
import { SiteHeader } from '@/components/SiteHeader';
import { useDemoSession } from '@/hooks/useDemoSession';
import { StoreNameInTitle } from '@/hooks/useDocumentTitle';
import { useReturnToRestore } from '@/hooks/useReturnToRestore';
import { useShowsRoute } from '@/hooks/useShowsRoute';
import { PAGE_CONTAINER } from '@/lib/layout';

export const Route = createRootRouteWithContext<{ queryClient: QueryClient }>()({
  component: RootLayout,
});

function RootLayout() {
  useReturnToRestore();
  const demo = useDemoSession();
  const isPaymentProvider = useShowsRoute('/fake-psp');
  // Admin and status pages keep their narrower layout.
  const showsAdmin = useShowsRoute('/admin');
  const showsStatus = useShowsRoute('/status');
  const isNarrow = showsAdmin || showsStatus;

  if (isPaymentProvider) {
    return (
      <StoreNameInTitle value={false}>
        <main className="mx-auto w-full max-w-md px-4 py-8 font-system">
          <LoginFailedAlert />
          <Outlet />
        </main>
      </StoreNameInTitle>
    );
  }

  return (
    <div className="flex min-h-screen flex-col">
      <a
        href="#main"
        className="sr-only focus:not-sr-only focus:absolute focus:top-2 focus:left-2 focus:z-10 focus:rounded-md focus:bg-primary focus:px-4 focus:py-2 focus:text-primary-foreground"
      >
        Skip to content
      </a>
      <SiteHeader />
      <DemoBar demo={demo} />
      <main
        id="main"
        tabIndex={-1}
        className={`${isNarrow ? 'mx-auto w-full max-w-6xl px-4' : PAGE_CONTAINER} flex-1 py-6`}
      >
        <LoginFailedAlert />
        <Outlet />
      </main>
      <SiteFooter />
    </div>
  );
}
