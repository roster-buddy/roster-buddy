import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import {
  apnsConfig, apnsOwnerMatches, iosEndpoint, iosSubscription, safePushRoute, sendApns,
} from './apns.mjs';

globalThis.crypto ??= webcrypto;
const owner = 'e8a10d2e-4d73-4d5d-8f68-17fc5939d96a';
const other = 'f7a10d2e-4d73-4d5d-8f68-17fc5939d96a';
const device = 'abcdef01'.repeat(8);
const keys = await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'}, true, ['sign','verify']);
const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', keys.privateKey)).toString('base64');
const pem = Buffer.from('-----BEGIN PRIVATE KEY-----\n'+pkcs8+'\n-----END PRIVATE KEY-----').toString('base64');
const config = {
  APNS_KEY_ID:'ABCDE12345', APNS_TEAM_ID:'TEAMX12345',
  APNS_TOPIC:'uk.rosterdemo.app', APNS_KEY_P8_BASE64:pem,
  APNS_SANDBOX_KEY_ID:'ABCDE12346', APNS_SANDBOX_TEAM_ID:'TEAMX12345',
  APNS_SANDBOX_TOPIC:'uk.rosterdemo.app', APNS_SANDBOX_KEY_P8_BASE64:pem,
};
const lookup = name => config[name];

test('APNs owner attribution requires the stored account, environment and token', () => {
  const subscription = iosSubscription('production',device,owner);
  const stored = {user_id:owner,endpoint:iosEndpoint('production',device)};
  assert.ok(apnsOwnerMatches(subscription,stored));
  assert.equal(apnsOwnerMatches({...subscription,userId:other},stored),false);
  assert.equal(apnsOwnerMatches({...subscription,environment:'development'},stored),false);
  assert.equal(apnsOwnerMatches(subscription,{...stored,endpoint:'https://web.push.apple.com/test'}),false);
  assert.equal(apnsOwnerMatches({...subscription,deviceToken:'ff'.repeat(32)},stored),false);
  assert.equal(apnsOwnerMatches(subscription,null),false);
  assert.equal(iosEndpoint('constructor',device),null);
  assert.equal(iosEndpoint('production','foo/../../'),null);
});
test('only valid shift dates and the notifications screen are accepted as tap routes', () => {
  assert.equal(safePushRoute('?shift=2028-02-29'),'?shift=2028-02-29');
  for (const route of ['?shift=2026-02-29','?shift=2026-02-30&url=a','https://elsewhere.test','//elsewhere.test',null]) {
    assert.equal(safePushRoute(route),'?notifications=1');
  }
});
test('provider sends Apple-hosted signed and account-routed alerts, without exposing duty details', async () => {
  const now = 1797000000000;
  for (const environment of ['production','development']) {
    let requested = false;
    await sendApns(iosSubscription(environment,device,owner), {
      title:'Shift starts at 04:00', body:'Private roster details',
      target_url:'?shift=2026-12-15', event_id:other, ttl:60,
    },lookup,async (url, options) => {
      requested = true;
      assert.equal(url, 'https://api.'+(environment==='development'?'sandbox.':'')+'push.apple.com/3/device/'+device);
      assert.equal(options.redirect,'error');
      assert.equal(options.headers['apns-push-type'],'alert');
      assert.equal(options.headers['apns-topic'],'uk.rosterdemo.app');
      assert.equal(options.headers['apns-collapse-id'],'roster-'+other);
      assert.equal(options.headers['apns-expiration'],String(now/1000+60));
      const body = JSON.parse(options.body);
      assert.equal(body.rosterRoute,'?shift=2026-12-15');
      assert.equal(body.rosterUser,owner);
      assert.doesNotMatch(options.body,/04:00|Private roster details/);
      const [header, payload, sig] = options.headers.authorization.split(' ')[1].split('.');
      assert.equal(JSON.parse(Buffer.from(header,'base64url')).kid,apnsConfig(environment,lookup).keyId);
      assert.equal(JSON.parse(Buffer.from(payload,'base64url')).iat,now/1000);
      assert.ok(await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},keys.publicKey,
        Buffer.from(sig,'base64url'),new TextEncoder().encode(header+'.'+payload)));
      return new Response(null,{status:200});
    },now);
    assert.ok(requested);
  }
});
test('only a confirmed Unregistered token is removed, not a wrong APNs topic', async () => {
  const subscription = iosSubscription('production',device,owner);
  for (const [status,reason,remove] of [[410,'Unregistered',true],[400,'DeviceTokenNotForTopic',false],[403,'ExpiredProviderToken',false],[410,'Other',false]]) {
    await assert.rejects(
      sendApns(subscription,{},lookup,async () => Response.json({reason},{status})),
      e => e.removeSubscription===remove && e.statusCode===status,
    );
  }
});
