'use strict';
// End-to-end test of the remote mic on Windows, run by .github/workflows/remote-mic.yml.
// The receiver is the real tray app (reached through its debugging port); the sender is Edge with a
// fake microphone that beeps. They connect through the real ntfy server.
const { chromium } = require('playwright-core');
const assert = require('assert');

const text = (p) => p.textContent('#status');
async function until(p, re, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end; await p.waitForTimeout(200)) if (re.test(await text(p))) return;
  throw new Error(`Expected ${re}, but the page says: ${await text(p)}`);
}
async function loudest(p) {
  let max = 0;
  for (let i = 0; i < 30; i++, await p.waitForTimeout(100)) max = Math.max(max, parseFloat(await p.evaluate(() => $('level').style.width)) || 0);
  return max;
}

(async () => {
  const app = await chromium.connectOverCDP('http://127.0.0.1:9333');
  const receiver = app.contexts()[0].pages()[0];
  await until(receiver, /Ready/);
  console.log('Outputs:', await receiver.$$eval('#outSelect option', (o) => o.map((x) => x.label)));
  const link = await receiver.evaluate(() => link());

  const edge = await chromium.launch({ channel: 'msedge', args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
  const sender = await edge.newPage();
  await sender.goto(link);
  await sender.click('#connect');
  await until(sender, /mic is live/);
  await until(receiver, /^Connected/);
  console.log('Receiver:', await text(receiver));
  assert(await loudest(receiver) > 5, 'the receiver hears the mic');
  await sender.click('#mute');
  await sender.waitForTimeout(1000);
  assert(await loudest(receiver) <= 2, 'mute is silent');
  await sender.click('#mute');
  if (process.env.HOLD_SECONDS) await sender.waitForTimeout(1000 * process.env.HOLD_SECONDS);

  await receiver.evaluate(() => makeNewLink());
  await until(sender, /ended the connection/);
  assert.notStrictEqual(await receiver.evaluate(() => link()), link);
  console.log('OK');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
