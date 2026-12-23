import { createContext, useContext, useEffect } from 'react';
import { STORE_NAME } from '@/lib/store';

export const StoreNameInTitle = createContext(true);

export function useDocumentTitle(pageName: string): void {
  const withStoreName = useContext(StoreNameInTitle);
  useEffect(() => {
    document.title = withStoreName ? `${pageName} | ${STORE_NAME}` : pageName;
  }, [pageName, withStoreName]);
}
