import { z } from 'zod';

export { z };

/** Parses a JSON body against the shape a spec relies on, so an API change fails with a clear message. */
export function parseBody<Schema extends z.ZodType>(schema: Schema, body: string): z.infer<Schema> {
  return schema.parse(JSON.parse(body));
}
