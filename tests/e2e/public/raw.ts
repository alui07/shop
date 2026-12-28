import http from 'node:http';
import https from 'node:https';

// node:http writes `path` to the request line as given. Playwright's request context and fetch resolve dot
// segments first, which would hide what the server does with them (raw-client.spec.ts proves the difference).
export interface RawRequest {
  secure: boolean;
  address: string;
  port: number;
  host: string;
  path: string;
  method?: string;
  headers?: Record<string, string>;
  body?: string;
}

export interface RawResponse {
  status: number;
  headers: http.IncomingHttpHeaders;
  body: string;
}

export function send(request: RawRequest): Promise<RawResponse> {
  const { secure, address, port, host, path, method = 'GET', headers = {}, body } = request;
  const allHeaders: http.OutgoingHttpHeaders = { Host: host, ...headers };
  if (body !== undefined) {
    allHeaders['Content-Length'] = String(Buffer.byteLength(body));
  }
  const options: https.RequestOptions = {
    host: address,
    port,
    path,
    method,
    agent: false,
    timeout: 10_000,
    headers: allHeaders,
  };
  if (secure) {
    options.servername = host.split(':')[0];
    // The local proof's certificate is self-signed.
    options.rejectUnauthorized = false;
  }
  return new Promise((resolve, reject) => {
    const outgoing = (secure ? https : http).request(options, (response) => {
      const chunks: Array<Buffer> = [];
      response.on('data', (chunk: Buffer) => chunks.push(chunk));
      response.on('end', () => {
        resolve({
          status: response.statusCode ?? 0,
          headers: response.headers,
          body: Buffer.concat(chunks).toString(),
        });
      });
      response.on('error', reject);
    });
    outgoing.on('timeout', () => outgoing.destroy(new Error(`timeout: ${method} ${path}`)));
    outgoing.on('error', reject);
    outgoing.end(body);
  });
}
