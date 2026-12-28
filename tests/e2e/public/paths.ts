// Paths the public listener must not serve.
export const unroutedPaths = [
  '/admin',
  '/api',
  '/api/admin/products',
  '/api/%61dmin/products',
  '/api//admin/products',
  '/api/payments/webhook',
  '/oauth2/authorization/keycloak',
  '/login/oauth2/code/keycloak',
  '/realms/shop',
  '/realms/master',
];

// Attempts to leave an allowed prefix (A16).
export const escapedSlashPath = '/api/products/..%2fadmin/products';
export const traversalPaths = [
  '/api/products/..;/admin/products',
  '/api/products/%2e%2e/admin/products',
  escapedSlashPath,
  '/api/products/%252e%252e/admin/products',
];
