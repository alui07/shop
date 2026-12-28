import { expect, test } from '@playwright/test';
import { createServer } from 'node:http';
import { traversalPaths, unroutedPaths } from './paths';
import { send } from './raw';
import assert from 'node:assert';

// Needs no stack: the edge checks mean something only if these paths leave the client unchanged.
test('the raw client sends every probed path unnormalised', async () => {
  const received: Array<string> = [];
  const server = createServer((request, response) => {
    received.push(request.url ?? '');
    response.end();
  });
  await new Promise<void>((resolve) => {
    server.listen(0, '127.0.0.1', resolve);
  });
  try {
    const address = server.address();
    assert.ok(address !== null && typeof address === 'object');
    const paths = [...unroutedPaths, ...traversalPaths];
    for (const path of paths) {
      await send({ secure: false, address: '127.0.0.1', port: address.port, host: 'probe', path });
    }
    expect(received).toEqual(paths);
  } finally {
    server.close();
  }
});
