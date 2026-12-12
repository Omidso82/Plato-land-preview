import assert from 'node:assert/strict';
import test from 'node:test';
import {
  canSubmitTournamentRegistration,
  isAuthenticatedSession,
  profileFromAuthUser,
  profileFromDbRow,
  profileLoadErrorMessage,
  syncPrimaryRegistrationIdentity,
} from '../src/authProfileState.js';

const authUser = {
  id: 'synthetic-user-a',
  user_metadata: { display_name: 'Test Player', plato_id: 'TEST_42' },
};

test('a valid Auth session remains signed in while profile resolution is pending', () => {
  assert.equal(isAuthenticatedSession('signed-in', authUser.id), true);
  assert.equal(isAuthenticatedSession('signed-in', null), false);
  assert.equal(isAuthenticatedSession('signed-out', authUser.id), false);
});

test('Auth metadata is only a display fallback and a database row remains authoritative', () => {
  const fallback = profileFromAuthUser(authUser);
  assert.deepEqual(fallback, { name: 'Test Player', platoId: 'TEST_42', avatar: '', loggedIn: true });
  assert.equal(profileFromDbRow({ display_name: 'Saved Name', plato_id: 'SAVED_7', avatar_url: null }).name, 'Saved Name');
  assert.equal(profileFromDbRow({ display_name: 'Saved Name', plato_id: 'SAVED_7', avatar_url: 'private/path' }).platoId, 'SAVED_7');
  assert.equal(profileFromDbRow({ display_name: 'Saved Name', plato_id: 'SAVED_7', avatar_url: 'private/path' }).avatar, '');
});

test('a duplicate Plato ID is reported without treating an unpersisted fallback as ready', () => {
  const message = profileLoadErrorMessage({ code: '23505' });
  assert.match(message, /از قبل به حساب دیگری متصل است/);
  const fallback = profileFromAuthUser(authUser);
  assert.equal(canSubmitTournamentRegistration({
    sessionStatus: 'signed-in', userId: authUser.id, profileReady: false,
    profileUserId: authUser.id, profile: fallback,
  }), false);
});

test('registration identity is filled from the signed-in user and preserves edits', () => {
  const base = {
    profile: profileFromAuthUser(authUser),
    profileUserId: authUser.id,
    userId: authUser.id,
    previousUserId: null,
    currentName: '',
    currentPlatoId: '',
    nameDirty: false,
    platoIdDirty: false,
  };
  assert.deepEqual(syncPrimaryRegistrationIdentity(base), {
    userId: authUser.id, name: 'Test Player', platoId: 'TEST_42', nameDirty: false, platoIdDirty: false,
  });
  assert.deepEqual(syncPrimaryRegistrationIdentity({
    ...base, previousUserId: authUser.id, currentName: 'Player edited', currentPlatoId: 'TEST_42',
    nameDirty: true, platoIdDirty: false,
  }), {
    userId: authUser.id, name: 'Player edited', platoId: 'TEST_42', nameDirty: true, platoIdDirty: false,
  });
});

test('registration identity clears on sign-out or account switch and ignores stale profiles', () => {
  assert.deepEqual(syncPrimaryRegistrationIdentity({
    profile: profileFromAuthUser(authUser), profileUserId: authUser.id, userId: null,
    previousUserId: authUser.id, currentName: 'Test Player', currentPlatoId: 'TEST_42',
    nameDirty: true, platoIdDirty: true,
  }), { userId: null, name: '', platoId: '', nameDirty: false, platoIdDirty: false });
  assert.deepEqual(syncPrimaryRegistrationIdentity({
    profile: profileFromAuthUser(authUser), profileUserId: authUser.id, userId: 'synthetic-user-b',
    previousUserId: 'synthetic-user-a', currentName: 'Old Player', currentPlatoId: 'OLD_1',
    nameDirty: true, platoIdDirty: true,
  }), { userId: 'synthetic-user-b', name: '', platoId: '', nameDirty: false, platoIdDirty: false });
});

test('registration requires a saved profile for the active authenticated user', () => {
  const profile = profileFromDbRow({ display_name: 'Test Player', plato_id: 'TEST_42' });
  assert.equal(canSubmitTournamentRegistration({
    sessionStatus: 'signed-in', userId: authUser.id, profileReady: true,
    profileUserId: authUser.id, profile,
  }), true);
  assert.equal(canSubmitTournamentRegistration({
    sessionStatus: 'signed-in', userId: authUser.id, profileReady: true,
    profileUserId: 'another-user', profile,
  }), false);
});
