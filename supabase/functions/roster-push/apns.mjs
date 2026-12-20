// The client never supplies an APNs host, topic, key or an arbitrary URL.
const appleHosts = Object.freeze({
  production: 'https://api.push.apple.com',
  development: 'https://api.sandbox.push.apple.com',
});
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export const validDeviceToken = value => typeof value === 'string' &&
  /^(?:[0-9a-f]{2}){16,256}$/.test(value);
export const validEnvironment = value => typeof value === 'string' &&
  Object.hasOwn(appleHosts, value);
export function iosEndpoint(environment, deviceToken) {
  if (!validEnvironment(environment) || !validDeviceToken(deviceToken)) return null;
  return 'apns:' + environment + ':' + deviceToken;
}
export function iosSubscription(environment, deviceToken, userId) {
  if (!iosEndpoint(environment, deviceToken) || !uuidPattern.test(userId)) return null;
  return { transport: 'apns', environment, deviceToken, userId };
}
export function apnsOwnerMatches(subscription, stored) {
  const endpoint = iosEndpoint(subscription?.environment, subscription?.deviceToken);
  return endpoint !== null && typeof stored?.user_id === 'string' &&
    uuidPattern.test(stored.user_id) && stored.user_id === subscription?.userId &&
    stored.endpoint === endpoint;
}
export function safePushRoute(target) {
  if (typeof target !== 'string') return '?notifications=1';
  if (target === '?notifications=1') return target;
  const date = /^\?shift=(\d{4}-\d{2}-\d{2})$/.exec(target)?.[1];
  if (!date) return '?notifications=1';
  const time = Date.parse(date);
  return Number.isFinite(time) && new Date(time).toISOString().slice(0, 10) === date
    ? target : '?notifications=1';
}
export function apnsConfig(environment, lookup) {
  if (!validEnvironment(environment)) return null;
  const prefix = environment === 'development' ? 'APNS_SANDBOX_' : 'APNS_';
  const field = name => lookup(prefix + name)?.trim();
  const keyId = field('KEY_ID');
  const team = field('TEAM_ID');
  const topic = field('TOPIC');
  const privateKeyBase64 = field('KEY_P8_BASE64');
  if (!/^[A-Z0-9]{10}$/.test(keyId ?? '') || !/^[A-Z0-9]{10}$/.test(team ?? '') ||
      !/^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/.test(topic ?? '') || !privateKeyBase64) return null;
  return { keyId, team, topic, privateKeyBase64 };
}
const text = new TextEncoder();
function base64Url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}
function fromBase64(encoded) {
  return Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
}
const tokenCache = new Map();
async function providerToken(environment, config, now) {
  const cached = tokenCache.get(environment);
  if (cached?.keyId === config.keyId && cached?.team === config.team && now - cached.created < 45 * 60) return cached.token;
  const pem = new TextDecoder().decode(fromBase64(config.privateKeyBase64));
  const keyBytes = fromBase64(pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s+/g, ''));
  const key = await crypto.subtle.importKey('pkcs8', keyBytes, {name: 'ECDSA', namedCurve: 'P-256'}, false, ['sign']);
  const encode = value => base64Url(text.encode(JSON.stringify(value)));
  const signed = encode({alg: 'ES256', kid: config.keyId}) + '.' + encode({iss: config.team, iat: now});
  const signature = await crypto.subtle.sign({name: 'ECDSA', hash: 'SHA-256'}, key, text.encode(signed));
  const token = signed + '.' + base64Url(new Uint8Array(signature));
  tokenCache.set(environment, {keyId: config.keyId, team: config.team, created: now, token});
  return token;
}

export async function sendApns(subscription, item, lookup, send = fetch, time = Date.now()) {
  if (!iosSubscription(subscription.environment, subscription.deviceToken, subscription.userId)) throw new Error('Invalid iOS push subscription');
  const config = apnsConfig(subscription.environment, lookup);
  if (!config) throw new Error('This iOS push environment is not configured');
  const now = Math.floor(time / 1000);
  const ttl = Math.max(1, Math.min(3600, Number(item.ttl) || 3600));
  const test = item.title === 'Roster Buddy test notification';
  const response = await send(appleHosts[subscription.environment] + '/3/device/' + subscription.deviceToken, {
    method: 'POST',
    redirect: 'error',
    signal: AbortSignal.timeout(10000),
    headers: {
      authorization: 'bearer ' + await providerToken(subscription.environment, config, now),
      'apns-topic': config.topic,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-expiration': String(now + ttl),
      'content-type': 'application/json',
      ...(uuidPattern.test(item.event_id) ? {'apns-collapse-id': 'roster-' + item.event_id} : {}),
    },
    // Don’t leave duty/leave/pay details in a notification when a device went
    // offline during sign-out. The app only opens the route for its owner.
    body: JSON.stringify({
      aps: { alert: {
        title: test ? 'Roster Buddy test notification' : 'Roster Buddy',
        body: test ? 'Push notifications are working.' : 'Open Roster Buddy to view your latest update.',
      }, sound: 'default' },
      rosterUser: subscription.userId,
      rosterRoute: safePushRoute(item.target_url),
    }),
  });
  if (response.ok) return;
  const provider = await response.json().catch(() => ({}));
  const error = new Error('Apple push delivery failed');
  // Do not delete when APNs credentials/topic/environment are misconfigured.
  error.removeSubscription = response.status === 410 && provider?.reason === 'Unregistered';
  error.statusCode = response.status;
  throw error;
}
