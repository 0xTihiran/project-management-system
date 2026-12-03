
import { QueryClient } from '@tanstack/react-query';

const NON_RETRYABLE_CODES = new Set([
  '42501',
  '22023',
  '23514',
  '23505',
  '40001',
  'PGRST301',
  'PGRST302',
]);

function shouldRetry(
  failureCount: number,
  error: unknown,
): boolean {
  if (typeof error === 'object' && error !== null) {
    const candidate = error as {
      code?: string;
      status?: number | string;
    };

    if (
      candidate.code &&
      NON_RETRYABLE_CODES.has(candidate.code)
    ) {
      return false;
    }

    const status = Number(candidate.status);

    if (status >= 400 && status < 500 && status !== 429) {
      return false;
    }
  }

  return failureCount < 1;
}

export const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * 60_000,
      retry: shouldRetry,
      refetchOnWindowFocus: true,
      refetchOnReconnect: true,
    },

    mutations: {
      retry: false,
    },
  },
});
