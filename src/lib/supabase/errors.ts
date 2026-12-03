
export type ApplicationErrorKind =
  | 'authentication'
  | 'authorization'
  | 'validation'
  | 'conflict'
  | 'integrity'
  | 'not_found'
  | 'rate_limit'
  | 'network'
  | 'unexpected';

interface ErrorOptions {
  kind: ApplicationErrorKind;
  code?: string;
  status?: number;
  details?: string;
  hint?: string;
  cause?: unknown;
}

export class ApplicationError extends Error {
  readonly kind: ApplicationErrorKind;

  readonly code?: string;

  readonly status?: number;

  readonly details?: string;

  readonly hint?: string;

  constructor(
    message: string,
    options: ErrorOptions,
  ) {
    super(message, {
      cause: options.cause,
    });

    this.name = 'ApplicationError';

    this.kind = options.kind;
    this.code = options.code;
    this.status = options.status;
    this.details = options.details;
    this.hint = options.hint;
  }
}

function readString(
  value: unknown,
): string | undefined {
  return typeof value === 'string'
    ? value
    : undefined;
}

export function normalizeDatabaseError(
  error: unknown,
): ApplicationError {
  if (error instanceof ApplicationError) {
    return error;
  }

  const candidate =
    typeof error === 'object' && error !== null
      ? (error as Record<string, unknown>)
      : {};

  const code = readString(candidate.code);

  const rawStatus = Number(
    candidate.status ?? candidate.statusCode,
  );

  const status = Number.isFinite(rawStatus)
    ? rawStatus
    : undefined;

  const message =
    readString(candidate.message) ??
    'An unexpected error occurred.';

  const options = {
    code,
    status,
    details: readString(candidate.details),
    hint: readString(candidate.hint),
    cause: error,
  };

  if (
    code === 'PGRST301' ||
    code === 'PGRST302' ||
    status === 401
  ) {
    return new ApplicationError(
      'Your session is unavailable or has expired. Please sign in again.',
      {
        ...options,
        kind: 'authentication',
      },
    );
  }

  if (code === '42501' || status === 403) {
    return new ApplicationError(
      'You do not have permission to perform this operation.',
      {
        ...options,
        kind: 'authorization',
      },
    );
  }

  if (
    code === '22023' ||
    code === '22P02' ||
    code === '23502' ||
    code === '22001'
  ) {
    return new ApplicationError(message, {
      ...options,
      kind: 'validation',
    });
  }

  if (code === '40001') {
    return new ApplicationError(
      'This record has changed. Refresh the information before trying again.',
      {
        ...options,
        kind: 'conflict',
      },
    );
  }

  if (code === '23505') {
    return new ApplicationError(
      'A conflicting record already exists.',
      {
        ...options,
        kind: 'conflict',
      },
    );
  }

  if (
    code === '23514' ||
    code === '23503'
  ) {
    return new ApplicationError(
      'This operation violates a project or data integrity rule.',
      {
        ...options,
        kind: 'integrity',
      },
    );
  }

  if (
    code === 'PGRST116' ||
    status === 404
  ) {
    return new ApplicationError(
      'The requested information is unavailable.',
      {
        ...options,
        kind: 'not_found',
      },
    );
  }

  if (status === 429) {
    return new ApplicationError(
      'Too many requests. Please try again shortly.',
      {
        ...options,
        kind: 'rate_limit',
      },
    );
  }

  if (
    error instanceof TypeError ||
    /failed to fetch|network error|network request failed/i.test(
      message,
    )
  ) {
    return new ApplicationError(
      'Unable to connect to the server. Check your connection and try again.',
      {
        ...options,
        kind: 'network',
      },
    );
  }

  return new ApplicationError(
    'The operation could not be completed. Please try again.',
    {
      ...options,
      kind: 'unexpected',
    },
  );
}

export function getErrorMessage(
  error: unknown,
): string {
  return normalizeDatabaseError(error).message;
}
