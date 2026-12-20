export type Series4PublicationGate =
  | { ok: true; status: 'closed' }
  | { ok: false; reason: 'responses_open' | 'invalid_status' };

/**
 * Final-result publication is permitted only after responses are closed.
 * A published-but-closed campaign must transition to closed in the same
 * guarded write that publishes its result, matching the database contract.
 */
export function series4PublicationGate(status: string, isOpen: boolean): Series4PublicationGate {
  if (isOpen) return { ok: false, reason: 'responses_open' };
  if (status === 'published' || status === 'closed') return { ok: true, status: 'closed' };
  return { ok: false, reason: 'invalid_status' };
}
