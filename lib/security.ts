// Pure policy helpers: never accept a caller-provided CSP or nonce.
export function securityHeaders(nonce: string, production: boolean, supabaseUrl?: string) {
  const connections = ["'self'"];
  if (supabaseUrl) {
    const u = new URL(supabaseUrl);
    if (u.protocol === 'https:') connections.push(u.origin, u.origin.replace('https:', 'wss:'));
  }
  if (!production) connections.push('ws:', 'http://localhost:*', 'http://127.0.0.1:*');
  return {
    'Content-Security-Policy': [
      "default-src 'self'", `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${production ? '' : " 'unsafe-eval'"}`,
      // React's responsive visualizations use style attributes; scripts still require a nonce.
      "style-src 'self' 'unsafe-inline'", "img-src 'self' data: blob:", "font-src 'self'", `connect-src ${connections.join(' ')}`,
      "object-src 'none'", "base-uri 'self'", "form-action 'self'", "frame-ancestors 'none'", ...(production ? ['upgrade-insecure-requests'] : []),
    ].join('; '),
    'X-Content-Type-Options': 'nosniff', 'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'strict-origin-when-cross-origin',
    'Permissions-Policy': 'camera=(), microphone=(), geolocation=(), payment=(), usb=()',
    ...(production ? {'Strict-Transport-Security': 'max-age=31536000'} : {}),
  };
}
export async function boundedJson(request: Request, maxBytes = 4096): Promise<unknown> {
  const length = request.headers.get('content-length');
  if (length && (!/^\d+$/.test(length) || Number(length) > maxBytes)) throw Error('Request too large.');
  if (!request.body) throw Error('Empty request.');
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = []; let size = 0;
  try {
    for (;;) {
      const {value, done} = await reader.read(); if (done) break;
      size += value.byteLength;
      if (size > maxBytes) { await reader.cancel(); throw Error('Request too large.'); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes));
}
