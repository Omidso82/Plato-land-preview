/** Normalize public Persian prose for display only. Never use for IDs or player names. */
export function persianDisplayText(value: string): string {
  return value.replace(/\u064A/g, '\u06CC').replace(/\u0643/g, '\u06A9');
}
