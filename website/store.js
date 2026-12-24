import express from 'express';
import { createHash, createHmac } from 'node:crypto';
import Stripe from 'stripe';

const hash = text => createHash('sha256').update(text).digest('hex');
const validArch = arch => ['arm64', 'x64'].includes(arch);
const paid = ['checkout.session.completed', 'checkout.session.async_payment_succeeded'];

// Deterministic per session so a retry can resend the same key. Store only its digest.
function activation(session, secret) {
  const hex = createHmac('sha256', secret).update('tide-v1/' + session).digest('hex');
  return 'TIDE-' + hex.slice(0, 32).toUpperCase().match(/.{8}/g).join('-');
}

export function createApp({ query, version, download, sendKey, env }) {
  const app = express();
  app.disable('x-powered-by');
  const live = env.TIDE_MODE === 'live';
  const configured = ['live', 'test'].includes(env.TIDE_MODE) &&
    /^plink_[A-Za-z0-9]+$/.test(env.STRIPE_LINK_ID || '') &&
    /^whsec_.+/.test(env.STRIPE_WEBHOOK_SECRET || '') &&
    env.TIDE_KEY_SECRET?.length >= 32 && (!live || (env.TIDE_SENDER && env.TIDE_SITE));
  app.use('/api', (req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });

  app.get('/api/store', async (_, res) => {
    const current = await version();
    const url = env.STRIPE_LINK_URL || '';
    const enabled = configured && (!live || (current && env.TIDE_SALES_ENABLED === 'true')) && /^https:\/\/buy\.stripe\.com\/(test_)?[a-zA-Z0-9]+$/.test(url)
      && url.includes('/test_') !== live;
    res.json({ version: current, checkout: enabled ? url : null, test: !live,
      site: live ? env.TIDE_SITE : undefined });
  });

  app.post('/api/stripe', express.raw({ type: 'application/json', limit: '256kb' }), async (req, res) => {
    if (!configured) return res.sendStatus(503);
    let event;
    try {
      event = Stripe.webhooks.constructEvent(req.body, req.get('stripe-signature'), env.STRIPE_WEBHOOK_SECRET);
    } catch { return res.sendStatus(400); }
    if (event.livemode !== live) return res.sendStatus(200);
    const obj = event.data.object;
    const payment = obj.payment_intent;
    if (typeof payment !== 'string') return res.sendStatus(200);
    // Refunds may precede the checkout event. Never resurrect a refunded license.
    if (event.type === 'charge.refunded' && obj.refunded === true) {
      await query('insert into tide_refunds(payment) values ($1) on conflict do nothing', [payment]);
    }
    if (!paid.includes(event.type) || obj.payment_status !== 'paid' || obj.mode !== 'payment'
      || obj.payment_link !== env.STRIPE_LINK_ID || obj.currency !== 'eur' || obj.amount_total !== 999)
      return res.sendStatus(200);

    const key = activation(obj.id, env.TIDE_KEY_SECRET);
    await query(`insert into tide_orders(payment, session_hash, key_hash, proof)
        values ($1, $2, $3, $4) on conflict (payment) do nothing`,
      [payment, hash(obj.id), hash(key), obj.client_reference_id || null]);
    const [order] = await query(`select sent_at, key_hash from tide_orders where payment=$1
      and not exists (select 1 from tide_refunds where payment=$1)`, [payment]);
    if (!order || order.sent_at) return res.sendStatus(200);
    if (order.key_hash !== hash(key)) return res.sendStatus(503);
    if (!env.TIDE_SENDER) return res.sendStatus(200); // test only
    // Lease delivery to one webhook. Stripe retries failures with the same key.
    const lease = await query(`update tide_orders set sending_until=now()+interval '60 seconds'
      where payment=$1 and sent_at is null and (sending_until is null or sending_until < now())
      returning payment`, [payment]);
    if (!lease.length) return res.sendStatus(503);
    await sendKey(obj.customer_details.email, key);
    await query('update tide_orders set sent_at=now() where payment=$1', [payment]);
    res.sendStatus(200);
  });

  app.use('/api', express.json({ limit: '2kb' }));
  app.post('/api/claim', async (req, res) => {
    const { session, token } = req.body || {};
    if (!configured) return res.sendStatus(503);
    if (typeof session !== 'string' || !/^cs_(test|live)_[a-zA-Z0-9]{10,200}$/.test(session)
        || typeof token !== 'string' || !/^[0-9a-f]{64}$/.test(token)) return res.sendStatus(400);
    const key = activation(session, env.TIDE_KEY_SECRET);
    const rows = await query(`select 1 from tide_orders o where session_hash=$1 and proof=$2 and key_hash=$3
      and created_at > now()-interval '30 minutes'
      and not exists (select 1 from tide_refunds where payment=o.payment)`, [hash(session), hash(token), hash(key)]);
    if (!rows.length) return res.sendStatus(202);
    res.json({ key });
  });

  async function authorized(req, res, next) {
    const key = req.body?.key;
    if (typeof key !== 'string' || !/^TIDE(-[A-F0-9]{8}){4}$/.test(key)) return res.sendStatus(403);
    const rows = await query(`select 1 from tide_orders o where key_hash=$1
      and not exists (select 1 from tide_refunds where payment=o.payment)`, [hash(key)]);
    if (!rows.length) return res.status(403).json({ error: 'invalid_key' });
    next();
  }
  app.post('/api/activate', authorized, (_, res) => res.json({ active: true }));
  app.post('/api/updates', authorized, async (req, res) => {
    const arch = req.body.arch;
    if (!validArch(arch)) return res.sendStatus(400);
    const current = await version();
    if (!current) return res.sendStatus(404);
    const name = `Tide-${current}-${arch}.zip`;
    const url = await download(`releases/${current}/${name}`);
    res.json({ tag_name: 'v' + current, assets: [{ name, browser_download_url: url }] });
  });
  app.get('/api/trial/:arch', async (req, res) => {
    const { arch } = req.params;
    if (!validArch(arch)) return res.sendStatus(400);
    const current = await version();
    if (!current) return res.sendStatus(404);
    res.redirect(302, await download(`releases/${current}/Tide-${current}-${arch}.dmg`));
  });

  app.use(express.static('public'));
  app.use((err, req, res, next) => {
    // Avoid logging Stripe payloads, customer data or database parameters.
    console.error('Request failed', req.route?.path || 'invalid request', err.name);
    res.sendStatus([400, 413].includes(err.status) ? err.status : 503);
  });
  return app;
}
