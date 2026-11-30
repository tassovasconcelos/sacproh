import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  isPasswordRecoveryUrl, passwordRecoveryError, PasswordRecoveryError,
  RECOVERY_COOLDOWN_MS, requestPasswordRecovery,
} from '../src/lib/passwordRecovery.ts';

test('admin recovery normalizes the address and returns to the dedicated SAC', async () => {
  await requestPasswordRecovery(' Gizele.Rocha@procirurgica.com.br ',
    'https://apps.sacproh.gritnews.com.br/admin#ignored', async (email, options) => {
      assert.equal(email, 'gizele.rocha@procirurgica.com.br');
      assert.equal(options.redirectTo, 'https://apps.sacproh.gritnews.com.br/');
      return { error: null };
    });
});

test('network failures, including SDK errors, allow an immediate retry', async () => {
  for (const thrown of [false, true]) {
    await assert.rejects(requestPasswordRecovery('user@example.com', 'https://apps.sacproh.gritnews.com.br/', async () => {
      const error = new TypeError('Failed to fetch');
      if (thrown) throw error;
      return { error };
    }), (error: unknown) => {
      assert.ok(error instanceof PasswordRecoveryError);
      assert.equal(error.retryAfterMs, 0);
      assert.match(error.message, /envio não foi confirmado/);
      return true;
    });
  }
});

test('only confirmed rate limits request a cooldown', () => {
  assert.equal(passwordRecoveryError({ status: 429 }).retryAfterMs, RECOVERY_COOLDOWN_MS);
  assert.equal(passwordRecoveryError({ code: 'over_email_send_rate_limit' }).retryAfterMs, RECOVERY_COOLDOWN_MS);
  assert.equal(passwordRecoveryError({ status: 503 }).retryAfterMs, 0);
  assert.equal(passwordRecoveryError({ message: 'SMTP unavailable' }).retryAfterMs, 0);
});

test('legacy host retains the SAC path and a recovery token opens password definition', async () => {
  await requestPasswordRecovery('user@example.com', 'https://gritnews.com.br/admin', async (_email, options) => {
    assert.equal(options.redirectTo, 'https://gritnews.com.br/sacproh/');
    return { error: null };
  });
  assert.equal(isPasswordRecoveryUrl('https://apps.sacproh.gritnews.com.br/#access_token=example&type=recovery'), true);
  assert.equal(isPasswordRecoveryUrl('https://apps.sacproh.gritnews.com.br/'), false);
  assert.equal(isPasswordRecoveryUrl('https://apps.sacproh.gritnews.com.br/#type=signup'), false);
});
