export type PublicTournamentStatusInput = {
  status: string;
  published: boolean;
  registrationEnabled: boolean;
  registrationStartsAt?: string | null;
  registrationEndsAt?: string | null;
};

export function publicTournamentStatus(tournament: PublicTournamentStatusInput, now = Date.now()): string {
  if (tournament.status === 'در حال برگزاری' || tournament.status === 'پایان‌یافته' || tournament.status === 'لغو شده') return tournament.status;
  const started = !tournament.registrationStartsAt || Date.parse(tournament.registrationStartsAt) <= now;
  const notEnded = !tournament.registrationEndsAt || Date.parse(tournament.registrationEndsAt) > now;
  if (tournament.published && tournament.registrationEnabled && tournament.status === 'بسته' && started && notEnded) return 'ثبت‌نام باز';
  if (tournament.registrationStartsAt && Date.parse(tournament.registrationStartsAt) > now) return 'ثبت‌نام هنوز آغاز نشده';
  if (tournament.registrationEndsAt && Date.parse(tournament.registrationEndsAt) <= now) return 'ثبت‌نام پایان یافته';
  return 'ثبت‌نام بسته';
}
