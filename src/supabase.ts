import { createClient } from '@supabase/supabase-js';
import {createBoundedSupabaseFetch} from './readPerformance';

// Preview builds can target an isolated Supabase project via VITE_SUPABASE_*.
// Production builds keep the reviewed main-project defaults below.
const configuredSupabaseUrl = import.meta.env.VITE_SUPABASE_URL?.trim() || '';
const configuredPublishableKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim() || '';
if (Boolean(configuredSupabaseUrl) !== Boolean(configuredPublishableKey)) {
  throw new Error('Both VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY must be configured together.');
}

export const SUPABASE_URL = configuredSupabaseUrl || 'https://dfrppbapaaydbjeflozw.supabase.co';
export const SUPABASE_PUBLISHABLE_KEY = configuredPublishableKey || 'sb_publishable_fuY9xR6e5pGB-6SnoV4-Hg_LNr23RzE';

const localSupabaseUrl = import.meta.env.VITE_SUPABASE_LOCAL_TEST === 'true' && /^http:\/\/(?:127\.0\.0\.1|localhost):54321$/.test(SUPABASE_URL);
export const supabaseConfigured =
  (SUPABASE_URL.startsWith('https://') || localSupabaseUrl) &&
  (SUPABASE_PUBLISHABLE_KEY.startsWith('sb_publishable_') ||
    (localSupabaseUrl && SUPABASE_PUBLISHABLE_KEY.startsWith('eyJ')));

export const supabase = supabaseConfigured
  ? createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      global: {fetch:createBoundedSupabaseFetch(SUPABASE_URL,(input,init)=>globalThis.fetch(input,init))},
    })
  : null;
