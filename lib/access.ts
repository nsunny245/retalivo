export function callbackDestination(value: string | null) {
  return value === '/update-password' ? '/update-password' : '/app';
}
export function sameOrigin(origin: string | null, requestUrl: string) {
  return origin !== null && origin === new URL(requestUrl).origin;
}
export function canOperate(status: string, state: string | undefined, expires: string | undefined, now = Date.now()) {
  return status === 'active' && ['trial', 'active', 'grace'].includes(state || '') && !!expires && new Date(expires).getTime() > now;
}
