export type PublicRegistrationState = {
  published: boolean;
  registrationEnabled: boolean;
  status: string;
  registrationStartsAt?: string | null;
  registrationEndsAt?: string | null;
};

export function getPublicRegistrationStatus(tournament: PublicRegistrationState, now = Date.now()): string {
  const startsAt = tournament.registrationStartsAt ? Date.parse(tournament.registrationStartsAt) : null;
  const endsAt = tournament.registrationEndsAt ? Date.parse(tournament.registrationEndsAt) : null;
  const registrationOpen = tournament.published && tournament.registrationEnabled && tournament.status === 'بسته'
    && (startsAt === null || startsAt <= now) && (endsAt === null || endsAt > now);
  if (registrationOpen) return 'ثبت‌نام باز';
  if (endsAt !== null && endsAt <= now) return 'ثبت‌نام پایان یافته';
  if (startsAt !== null && startsAt > now) return 'ثبت‌نام به‌زودی';
  return tournament.status;
}
