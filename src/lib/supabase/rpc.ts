
import { z } from 'zod';

import {
  ApplicationError,
  normalizeDatabaseError,
} from './errors';

interface RpcResult {
  data: unknown;
  error: unknown;
}

export async function executeRpc<T>(
  request: PromiseLike<RpcResult>,
  responseSchema: z.ZodType<T>,
): Promise<T> {
  let result: RpcResult;

  try {
    result = await request;
  } catch (error) {
    throw normalizeDatabaseError(error);
  }

  if (result.error) {
    throw normalizeDatabaseError(result.error);
  }

  const parsed = responseSchema.safeParse(
    result.data,
  );

  if (!parsed.success) {
    throw new ApplicationError(
      'The server returned an unexpected response.',
      {
        kind: 'unexpected',
        code: 'INVALID_RPC_RESPONSE',
        cause: parsed.error,
      },
    );
  }

  return parsed.data;
}
