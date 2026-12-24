# Tide website

[Production](https://itstide.com/) · [Preview](https://preview-f2lk--tide.amplify.app/)

The website runs on AWS Amplify Gen 3 in eu-north-1. The store uses the Node.js adapter for /api, static assets under public/, and managed Postgres. The website and its checkout share one origin. Each environment uses its own database, S3 bucket, IAM role, Stripe configuration and key secret. Never point a production build at preview.

## Develop and deploy

Use Node.js 24. From website/ run `npm ci`, `npm test`, `npm run build` and `npm start`. The unconfigured local site runs at http://127.0.0.1:8471 with sales disabled. Tests use Stripe SDK test signatures and in-process Postgres. The server uses Amplify database credentials and the deployment applies timestamped SQL migrations. Never edit a deployed migration.

Deploy this directory as **source code** to Amplify preview. `python3 website/package_site.py` from the repository root produces dist/tide-website.zip for manual source uploads. The previous static-only package cannot run the store. Keep fork deployments off. Check the build and migration, /api/store, both processor links, and a sandbox purchase before a separate production deployment.

Connect an S3 integration for the environment. The server reads BUCKET_NAME and BUCKET_REGION. Allow only GetObject under releases/ plus the environment's database connectivity. See [release setup](../aws/README.md). The trial endpoint issues a ten-minute DMG URL. ZIP URLs require activation. An empty releases/latest.txt leaves downloads and live checkout disabled. Test checkout remains available with a configured sandbox link.

## Stripe Payment Links

Live sales default to off. Set TIDE_SITE to https://itstide.com and use that same origin for Stripe’s redirect. Set TIDE_SALES_ENABLED to true and redeploy only after verifying delivery and the notarized installers. Turning this flag off hides checkout while allowing existing orders to be fulfilled. Also deactivate the Payment Link in Stripe to stop direct purchases.

1. In Tide’s own sandbox create a single €9.99 EUR one-time price. Make a hosted link with fixed quantity one, no discount codes or optional extras, and a fixed total of €9.99. Make sure tax settings preserve that total. The webhook rejects any other total.
2. Redirect after payment to `https://preview-f2lk--tide.amplify.app/#session={CHECKOUT_SESSION_ID}` in preview. Use the production origin for live mode. Start from the website so the same tab keeps its random proof. Direct payment links rely on email.
3. Register `/api/stripe` on the same origin for checkout.session.completed, checkout.session.async_payment_succeeded and charge.refunded. Use the webhook signing secret for that destination. No Stripe account API key goes into Tide.
4. Configure Amplify environment variables TIDE_MODE (test or live), TIDE_SITE (origin), STRIPE_LINK_ID (plink_…), STRIPE_LINK_URL (https://buy.stripe.com/…), and TIDE_SENDER (verified SES address). Use Amplify secrets for STRIPE_WEBHOOK_SECRET and a separate random TIDE_KEY_SECRET of at least 32 bytes. Keep the latter stable and backed up. It derives the original key on payment retries. Never share it between environments.
5. For email use SES in eu-north-1, verify the sender and request production access before opening sales. Sandbox mail can only go to verified destinations. For direct SES access use a dedicated least-privilege environment role allowing ses:SendEmail only from that identity, in addition to the database and S3 reads. Amplify scoped sessions exclude SES, so this needs an explicit role-mode change after reviewing the entire role. Leave the existing preview scoped while email is off.
6. Redeploy after changing variables. Verify a test purchase, email, activation on a clean Mac, signed update and full refund before enabling a live link. Payment events are retried by Stripe on delivery failure. Check failed webhook deliveries and resend the original event after fixing email. A rare crash after sending may repeat the email with the same key.

The browser proof expires after 30 minutes. The key stays reusable on reinstalls with no hardware tracking or device cap. A full refund blocks new activations and updates. A running, offline activated app keeps working until it receives an explicit invalid-key response. Use a new isolated production environment for the live credentials and data. Never copy test orders into production.

## Artwork

`tide.png` is a 160px export of `../assets/icon.png`. The app preview uses a copy of
`../assets/swell.svg` and local demonstration data. The toolbar opens short guides and
does not read the visitor's clipboard or filesystem.

The built-in image generation tool created [the backdrop](public/fjord.webp). It was encoded
with `cwebp -q 91 -m 6`. The generation prompt was

> Create a stunning cinematic landscape wallpaper, WIDE landscape aspect ratio 16:10, full bleed edge to edge, no text, no graphics. A peaceful Nordic coastal fjord opening out to the ocean at late blue hour just after sunset. Precisely horizontal distant horizon at 47 percent down the picture. The top half is a huge beautiful pristine indigo twilight sky, rich inky midnight navy and ultramarine blue at top gently grading through intense luminous periwinkle, then a thin band of soft apricot pink twilight glowing along the distant horizon. Dozens of delicate tiny faint pinpoint stars scattered naturally in the upper dark blue sky. A few subtle thin wispy streaks of mauve and peach-lit clouds very low over the horizon, mostly on the left and right. Keep the entire upper center clean deep blue and empty. The outer left and right edges show multiple layers of atmospheric rugged dramatic blue mountain headlands descending towards the distant center, with pine trees barely visible in silhouette on the nearest headland on the right, like the Pacific northwest or Norway. The peaks only rise to 33 percent from top of frame at outermost edges, clear open horizon in the middle. Below is a vast deep sapphire blue ocean with gorgeous fine rippling gentle rolling small waves, atmospheric realistic rippled reflections of the violet blue sky and soft blush pink light on the water near horizon, fading to deep dark navy in foreground. Art direction: extremely high-end fine art nature landscape photography with the rich smooth colors and dreamlike art-directed quality of a premium macOS wallpaper. Peaceful and minimal, exquisite sharp details, natural light. No people, boats, sun, moon, buildings or lights. No typography or UI or borders.
