function required(name: string): string {
  const value = process.env[name];
  if (!value) {
    throw new Error(`${name} must be set for the public e2e runner`);
  }
  return value;
}

export const publicHost = required('E2E_PUBLIC_HOST');
export const publicNode = required('E2E_PUBLIC_NODE');
export const origin = `https://${publicHost}`;
export const idpOrigin = `https://${publicHost}:8089`;
export const ownerEmail = 'owner@pellandmarsh.example.com';

// The command admin-tunnel.sh prints for the owner. The private project runs in the node's network, where sshd
// would connect from, so it uses the remote end of each -L option.
const tunnel = required('E2E_TUNNEL');

interface Endpoint {
  address: string;
  port: number;
}

function remoteEnd(localPort: number): Endpoint {
  const match = new RegExp(`-L 127\\.0\\.0\\.1:${localPort}:([\\d.]+):(\\d+) `).exec(tunnel);
  if (!match?.[1] || !match[2]) {
    throw new Error(`admin-tunnel.sh printed no forward for local port ${localPort}`);
  }
  return { address: match[1], port: Number(match[2]) };
}

const httpOrigin = ({ address, port }: Endpoint) => `http://${address}:${port}`;

export const forwarded = {
  https: remoteEnd(8443),
  idp: remoteEnd(8089),
  argocd: httpOrigin(remoteEnd(8080)),
  mailpit: httpOrigin(remoteEnd(8025)),
};

export function ownerPassword(): string {
  return required('SHOP_OWNER_PASSWORD');
}
