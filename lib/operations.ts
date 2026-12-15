export function faultScope(value: string) {
  return ['render','route','proxy','database'].includes(value) ? value : 'unknown';
}
export function healthResult(ready: unknown, revision: string | undefined) {
  return {status: ready === true ? 'ok' : 'degraded', revision: /^[a-f0-9]{7,40}$/.test(revision || '') ? revision!.slice(0,12) : 'local'};
}
