import { useQueryClient } from '@tanstack/react-query';
import { Link } from '@tanstack/react-router';
import { useState } from 'react';
import type { components } from '@/api/schema';
import { meQuery } from '@/api/session';
import { Button } from '@/components/ui/button';
import { signOut } from '@/lib/signOut';

type Me = components['schemas']['Me'];

export function UserMenu({ me, linkClassName }: { me: Me; linkClassName: string }) {
  const queryClient = useQueryClient();
  const [failed, setFailed] = useState(false);

  const handleSignOut = async () => {
    setFailed(false);
    if (!(await signOut())) {
      setFailed(true);
      await queryClient.invalidateQueries({ queryKey: meQuery.queryKey });
    }
  };

  return (
    <div className="contents">
      <Link to="/orders" className={linkClassName}>
        Orders
      </Link>
      {me.roles.includes('admin') && (
        <Link to="/admin" className={linkClassName}>
          Admin
        </Link>
      )}
      <span
        data-testid="user-name"
        title={me.name ?? me.email ?? undefined}
        className="min-w-0 flex-1 truncate text-muted-foreground sm:max-w-[18ch] sm:flex-none"
      >
        {me.name ?? me.email ?? 'Signed in'}
      </span>
      <Button variant="outline" size="sm" onClick={() => void handleSignOut()}>
        Sign out
      </Button>
      {failed && (
        <span role="alert" className="basis-full sm:basis-auto">
          Sign out failed. Try again.
        </span>
      )}
    </div>
  );
}
