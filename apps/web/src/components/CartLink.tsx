import { useQuery } from '@tanstack/react-query';
import { Link } from '@tanstack/react-router';
import { useState } from 'react';
import { cartQuery } from '@/api/cart';

export function CartLink({ className }: { className: string }) {
  const { data: cart } = useQuery(cartQuery);
  const count = cart?.itemCount;
  const [shown, setShown] = useState(count);
  const [grew, setGrew] = useState(false);
  if (count !== shown) {
    setShown(count);
    setGrew(shown !== undefined && count !== undefined && count > shown);
  }

  return (
    <Link to="/cart" className={`${className} tabular-nums`}>
      <span>
        Cart
        {shown !== undefined && (
          <>
            {' '}
            <span
              key={shown}
              className={
                grew
                  ? 'inline-block transition-[opacity,translate] duration-200 ease-out starting:opacity-0 motion-safe:starting:-translate-y-1'
                  : undefined
              }
            >
              ({shown})
            </span>
          </>
        )}
      </span>
    </Link>
  );
}
