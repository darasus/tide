import pg from 'pg';
import { createDatabaseConnector } from '@aws-amplifygen3/db-js';
import { S3Client, GetObjectCommand } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import { SESv2Client, SendEmailCommand } from '@aws-sdk/client-sesv2';
import { createApp } from './store.js';

let pool;
async function query(sql, values) {
  if (!pool) {
    const config = await createDatabaseConnector().pgConfig();
    pool ??= new pg.Pool({ ...config, max: 3, connectionTimeoutMillis: 5000 });
    pool.on('error', () => console.error('Database connection interrupted'));
  }
  return (await pool.query(sql, values)).rows;
}

const s3 = new S3Client({ region: process.env.BUCKET_REGION });
const Bucket = process.env.BUCKET_NAME;
async function version() {
  if (!Bucket) return null;
  try {
    const { Body } = await s3.send(new GetObjectCommand({ Bucket, Key: 'releases/latest.txt' }));
    const current = (await Body.transformToString()).trim();
    if (!current) return null;
    if (/^\d+\.\d+\.\d+$/.test(current)) return current;
    throw new Error('Invalid release');
  } catch (error) {
    if (error.name === 'NoSuchKey') return null;
    throw error;
  }
}
function download(Key) {
  return getSignedUrl(s3, new GetObjectCommand({ Bucket, Key }), { expiresIn: 600 });
}

const ses = new SESv2Client({ region: 'eu-north-1' });
async function sendKey(email, key) {
  const message = `Thanks for buying Tide for Mac.\n\nYour activation key is\n\n${key}\n\n` +
    `Download Tide at ${process.env.TIDE_SITE}. Open Tide → Settings and enter your key. ` +
    'Keep this email for future installations. Never post the key in a public issue.';
  await ses.send(new SendEmailCommand({
    FromEmailAddress: process.env.TIDE_SENDER, Destination: { ToAddresses: [email] },
    Content: { Simple: { Subject: { Data: 'Your Tide activation key' },
      Body: { Text: { Data: message, Charset: 'UTF-8' } } } }
  }));
}

createApp({ query, version, download, sendKey, env: process.env })
  .listen(Number(process.env.PORT || 8471), process.env.HOST || '127.0.0.1');
