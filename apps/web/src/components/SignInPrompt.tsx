import { useQuery } from '@tanstack/react-query';
import { meQuery } from '@/api/session';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { SignInLink } from './SignInLink';
import { TryDemoButton } from './TryDemoButton';

const ACTION_CLASS =
  'inline-flex h-9 items-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground';

export function SignInPrompt({
  message = 'You need to sign in to use the admin area.',
  offersDemo = false,
}: {
  message?: string;
  offersDemo?: boolean;
}) {
  const { data: me } = useQuery(meQuery);
  const showsDemo = offersDemo && me?.demoAvailable === true;
  const heading = showsDemo ? 'Start a demo' : 'Sign in';
  useDocumentTitle(heading);
  return (
    <section className="space-y-4">
      <h1 className="text-2xl font-[650]">{heading}</h1>
      <p>{showsDemo ? 'You need a demo account to shop. No email or password.' : message}</p>
      {showsDemo ? (
        <TryDemoButton className={ACTION_CLASS} wrapperClassName="space-y-2" />
      ) : (
        <SignInLink className={ACTION_CLASS} />
      )}
    </section>
  );
}
