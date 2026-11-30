import { createClient } from '@supabase/supabase-js';
import { isPasswordRecoveryUrl } from './passwordRecovery';

// Capture before the SDK consumes and removes the recovery fragment.
export const passwordRecoveryRedirect = typeof window !== 'undefined' && isPasswordRecoveryUrl(window.location.href);

const supabaseUrl = (import.meta as any).env?.VITE_SUPABASE_URL || '';
const supabaseAnonKey = (import.meta as any).env?.VITE_SUPABASE_PUBLISHABLE_KEY || '';

export const isSupabaseConfigured = Boolean(
  supabaseUrl && 
  supabaseAnonKey && 
  supabaseUrl !== 'https://your-supabase-project.supabase.co'
);

export const supabase = createClient(
  isSupabaseConfigured ? supabaseUrl : 'https://placeholder.supabase.co',
  isSupabaseConfigured ? supabaseAnonKey : 'placeholder-anon-key'
);
