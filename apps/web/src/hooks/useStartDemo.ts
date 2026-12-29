import { useIsMutating, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';
import { START_DEMO_KEY, startDemo } from '@/api/demo';
import { toProblemError } from '@/api/problemError';
import { meQuery } from '@/api/session';
import { demoStartFailureMessage } from '@/lib/demoMessages';

export function useStartDemo() {
  const queryClient = useQueryClient();
  const mutation = useMutation({
    mutationKey: START_DEMO_KEY,
    mutationFn: () => startDemo(queryClient),
  });
  const busy = useIsMutating({ mutationKey: START_DEMO_KEY }) > 0;
  const { data: me } = useQuery(meQuery);

  // The header never unmounts, so a refusal would otherwise come back once it is signed out again.
  const outdated = mutation.isError && (busy || me?.authenticated === true);
  const { reset } = mutation;
  useEffect(() => {
    if (outdated) {
      reset();
    }
  }, [outdated, reset]);

  return {
    busy,
    failure: mutation.error ? demoStartFailureMessage(toProblemError(mutation.error)) : undefined,
    start: () => {
      // `busy` lags a render behind, so a double click is checked against the client itself.
      if (queryClient.isMutating({ mutationKey: START_DEMO_KEY }) === 0) {
        mutation.mutate();
      }
    },
  };
}
