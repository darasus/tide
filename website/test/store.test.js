import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import Stripe from 'stripe';
import { PGlite } from '@electric-sql/pglite';
import { createApp } from '../store.js';

test('Amplify purchase and release flow', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec('create role anon; create role authenticated;');
  await db.exec(await readFile(new URL('../migrations/20261224143500_tide_purchases.sql', import.meta.url), 'utf8'));
  const query = async (text, args) => (await db.query(text, args)).rows;
  const env = {
    TIDE_MODE: 'test', STRIPE_LINK_ID: 'plink_test', TIDE_SENDER: 'test@example.org',
    TIDE_KEY_SECRET: 'example'.repeat(6), STRIPE_WEBHOOK_SECRET: 'whsec_example',
    STRIPE_LINK_URL: 'https://buy.stripe.com/test_example'
  };
  const sent = [];
  const server = createApp({ env, query, sendKey: async (...args) => sent.push(args),
    version: async () => '1.2.3', download: async key => 'https://example.org/' + key }).listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  const api = 'http://127.0.0.1:' + server.address().port + '/api/';
  const post = (path, body, extra) => fetch(api + path, { method: 'POST',
    headers: { 'content-type': 'application/json', ...extra }, body: JSON.stringify(body) });
  const token = 'f'.repeat(64);
  const session = { id: 'cs_test_1234567890123', payment_intent: 'pi_test', payment_status: 'paid',
    mode: 'payment', currency: 'eur', payment_link: env.STRIPE_LINK_ID, amount_total: 999,
    customer_details: { email: 'buyer@example.org' },
    client_reference_id: createHash('sha256').update(token).digest('hex') };
  const claim = (proof = token) => post('claim', { session: session.id, token: proof });
  function webhook(changes = {}, type = 'checkout.session.completed', live = false, age = 0) {
    const event = { type, livemode: live, data: { object: { ...session, ...changes } } };
    const signature = Stripe.webhooks.generateTestHeaderString({ payload: JSON.stringify(event),
      secret: env.STRIPE_WEBHOOK_SECRET, timestamp: Math.floor(Date.now()/1000) - age });
    return post('stripe', event, { 'stripe-signature': signature });
  }
  await t.test('rejects forged, stale, wrong-link, unpaid, mispriced and live events', async () => {
    assert.equal((await post('stripe', {})).status, 400);
    assert.equal((await webhook({}, undefined, false, 600)).status, 400);
    await webhook({}, undefined, true);
    for (const change of [{ payment_link: 'plink_other' }, { payment_status: 'unpaid' },
      { amount_total: 99 }, { currency: 'usd' }, { mode: 'subscription' }]) await webhook(change);
    assert.equal((await claim()).status, 202);
    assert.equal(sent.length, 0);
  });
  await t.test('delivers once and only discloses a key to the original browser', async () => {
    assert.equal((await webhook({}, 'checkout.session.async_payment_succeeded')).status, 200);
    assert.equal((await webhook()).status, 200);
    assert.equal((await claim('a'.repeat(64))).status, 202);
    assert.equal(sent.length, 1);
    assert.equal(sent[0][0], session.customer_details.email);
    assert.deepEqual(await (await claim()).json(), { key: sent[0][1] });
    assert.match(sent[0][1], /^TIDE(-[A-F0-9]{8}){4}$/);
    await db.exec("update tide_orders set created_at=now()-interval '31 minutes'");
    assert.equal((await claim()).status, 202);
  });
  await t.test('protects updates, serves both trial architectures and respects full refunds', async () => {
    const key = sent[0][1];
    assert.equal((await post('activate', { key })).status, 200);
    assert.equal((await post('updates', { key: 'bad' })).status, 403);
    assert.equal((await post('updates', { key, arch: '../' })).status, 400);
    for (const arch of ['arm64', 'x64']) {
      const trial = await fetch(api + 'trial/' + arch, { redirect: 'manual' });
      assert.equal(trial.status, 302);
      assert.ok(trial.headers.get('location').endsWith(arch + '.dmg'));
      const update = await (await post('updates', { key, arch })).json();
      assert.equal(update.assets[0].name, 'Tide-1.2.3-' + arch + '.zip');
    }
    await webhook({ refunded: false }, 'charge.refunded');
    assert.equal((await post('activate', { key })).status, 200);
    await webhook({ refunded: true }, 'charge.refunded');
    const denied = await post('activate', { key });
    assert.equal(denied.status, 403);
    assert.deepEqual(await denied.json(), { error: 'invalid_key' });
    assert.equal((await post('updates', { key, arch: 'x64' })).status, 403);
    await webhook({ payment_intent: 'pi_late', refunded: true }, 'charge.refunded');
    await webhook({ id: 'cs_test_other123456', payment_intent: 'pi_late' });
    assert.equal(sent.length, 1);
  });
});

test('checkout before an installer is restricted to sandbox links and test mode', async t => {
  for (const mode of ['live', 'test']) {
    const env = {
      TIDE_MODE: mode, TIDE_SITE: 'https://example.org', TIDE_SENDER: 'test@example.org',
      STRIPE_LINK_ID: 'plink_example', TIDE_KEY_SECRET: 'example'.repeat(6), STRIPE_WEBHOOK_SECRET: 'whsec_example'
    };
    let current = null;
    const server = createApp({ env, version: async () => current }).listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(() => server.close());
    const getStore = async () => (await fetch('http://127.0.0.1:' + server.address().port + '/api/store')).json();
    for (const sandbox of [true, false]) {
      env.STRIPE_LINK_URL = 'https://buy.stripe.com/' + (sandbox ? 'test_' : '') + 'example';
      current = null;
      assert.equal((await getStore()).checkout, sandbox && mode === 'test' ? env.STRIPE_LINK_URL : null);
      current = '1.0.0';
      if (mode === 'live') {
        assert.equal((await getStore()).checkout, null);
        assert.equal((await getStore()).site, env.TIDE_SITE);
        env.TIDE_SALES_ENABLED = 'true';
      }
      assert.equal((await getStore()).checkout, sandbox === (mode === 'test') ? env.STRIPE_LINK_URL : null);
      delete env.TIDE_SALES_ENABLED;
    }
  }
});
