export function profileFromAuthUser(user) {
  const metadata = user?.user_metadata && typeof user.user_metadata === 'object' ? user.user_metadata : {};
  return {
    name: typeof metadata.display_name === 'string' ? metadata.display_name : '',
    platoId: typeof metadata.plato_id === 'string' ? metadata.plato_id : '',
    avatar: '',
    loggedIn: Boolean(user?.id),
  };
}

export function profileFromDbRow(row) {
  return {
    name: typeof row?.display_name === 'string' ? row.display_name : '',
    platoId: typeof row?.plato_id === 'string' ? row.plato_id : '',
    avatar: typeof row?.avatar_url === 'string' ? row.avatar_url : '',
    loggedIn: true,
  };
}

// Auth metadata is display-only fallback. It never grants access or marks the profile persisted.
export function profileLoadErrorMessage(error) {
  if (error?.code === '23505') {
    return 'پروفایل ذخیره نشد، چون این Plato ID از قبل به حساب دیگری متصل است. برای جلوگیری از ادغام اشتباه حساب‌ها، اطلاعات تغییر نکرده است؛ با مدیر سایت تماس بگیر.';
  }
  if (error?.code === '42501' || error?.status === 403) {
    return 'دسترسی امن به پروفایل از دیتابیس تأیید نشد. هیچ سیاستی تغییر نکرده است؛ مدیر سایت باید حساب را بررسی کند.';
  }
  if (error?.status === 401) {
    return 'نشست ورود برای دریافت پروفایل معتبر نیست. دوباره وارد شو و تلاش کن.';
  }
  return 'خطا در دریافت اطلاعات حساب از سامانه. نشست ورود برقرار است؛ دوباره تلاش کن.';
}

export function isAuthenticatedSession(sessionStatus, userId) {
  return sessionStatus === 'signed-in' && typeof userId === 'string' && userId.length > 0;
}

export function syncPrimaryRegistrationIdentity({
  profile, profileUserId, userId, previousUserId,
  currentName, currentPlatoId, nameDirty, platoIdDirty,
}) {
  if (!userId) {
    return { userId: null, name: '', platoId: '', nameDirty: false, platoIdDirty: false };
  }
  const changedUser = previousUserId !== userId;
  const profileBelongsToSession = profileUserId === userId && profile?.loggedIn === true;
  return {
    userId,
    name: profileBelongsToSession
      ? (changedUser || !nameDirty ? profile.name || '' : currentName)
      : (changedUser ? '' : currentName),
    platoId: profileBelongsToSession
      ? (changedUser || !platoIdDirty ? profile.platoId || '' : currentPlatoId)
      : (changedUser ? '' : currentPlatoId),
    nameDirty: changedUser ? false : nameDirty,
    platoIdDirty: changedUser ? false : platoIdDirty,
  };
}

export function canSubmitTournamentRegistration({sessionStatus, userId, profileReady, profileUserId, profile}) {
  return isAuthenticatedSession(sessionStatus, userId) &&
    profileReady === true &&
    profileUserId === userId &&
    profile?.loggedIn === true &&
    typeof profile.name === 'string' && profile.name.trim().length > 0 &&
    typeof profile.platoId === 'string' && profile.platoId.trim().length > 0;
}
