export const RECOVERY_COOLDOWN_MS = 60_000;

export class PasswordRecoveryError extends Error {
  constructor(message: string, public retryAfterMs = 0) {
    super(message);
    this.name = 'PasswordRecoveryError';
  }
}

export function recoveryRedirectUrl(url: string): string {
  const location = new URL(url);
  return `${location.origin}${location.hostname === 'apps.sacproh.gritnews.com.br' ? '/' : '/sacproh/'}`;
}

export function isPasswordRecoveryUrl(url: string): boolean {
  return new URLSearchParams(new URL(url).hash.slice(1)).get('type') === 'recovery';
}

export function passwordRecoveryError(cause: unknown): PasswordRecoveryError {
  if (cause instanceof PasswordRecoveryError) return cause;
  const error = cause as { message?: string; status?: number; code?: string } | null;
  const message = error?.message || '';
  if (error?.status === 429 || /rate.?limit|too many|over_email_send_rate_limit/i.test(`${message} ${error?.code || ''}`)) {
    return new PasswordRecoveryError('Limite temporário de envios atingido. Aguarde um minuto antes de tentar novamente.', RECOVERY_COOLDOWN_MS);
  }
  if (/fetch|network|load failed|timeout|timed out/i.test(message) || (error?.status || 0) >= 500) {
    return new PasswordRecoveryError('Não foi possível conectar ao serviço de acesso. Verifique a conexão e a disponibilidade do SACPROH com o administrador. O envio não foi confirmado; você pode tentar novamente.');
  }
  return new PasswordRecoveryError('Não foi possível enviar o link de recuperação. Tente novamente ou procure o administrador do SACPROH.');
}

// Shared by the administration screen and the public recovery form.
export async function requestPasswordRecovery(
  email: string,
  url: string,
  send: (email: string, options: { redirectTo: string }) => Promise<{ error: unknown }>,
): Promise<void> {
  try {
    const { error } = await send(email.trim().toLowerCase(), { redirectTo: recoveryRedirectUrl(url) });
    if (error) throw error;
  } catch (cause) {
    throw passwordRecoveryError(cause);
  }
}
