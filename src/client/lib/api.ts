export class ApiError extends Error {
  status: number;
  code: string;
  reason?: string;
  details: Record<string, any>;

  constructor(status: number, body: any) {
    super(body?.error || 'Something went wrong. Try again.');
    this.name = 'ApiError';
    this.status = status;
    this.code = body?.code || 'ERROR';
    this.reason = body?.reason;
    this.details = body || {};
  }
}

export async function api<T = any>(path: string, options: { method?: string; body?: unknown } = {}): Promise<T> {
  const res = await fetch(`/api${path}`, {
    method: options.method || 'GET',
    credentials: 'same-origin',
    headers: {
      Accept: 'application/json',
      ...(options.body !== undefined ? { 'Content-Type': 'application/json' } : {}),
    },
    body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
  });
  const text = await res.text();
  let body: any = null;
  if (text) {
    try {
      body = JSON.parse(text);
    } catch {
      body = { error: text };
    }
  }
  if (!res.ok) throw new ApiError(res.status, body);
  return body as T;
}

export function errorMessage(err: unknown): string {
  if (err instanceof ApiError) return err.message;
  if (err instanceof Error) return err.message;
  return 'Something went wrong. Try again.';
}

export function isForbidden(err: unknown): boolean {
  return err instanceof ApiError && (err.status === 403 || err.status === 401);
}
