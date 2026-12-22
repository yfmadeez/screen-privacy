// TEMPORARY: real VB-CABLE check. Sound path: fake mic in Edge -> tray app -> CABLE Input -> CABLE Output -> another app (Edge).
const src = require('fs').readFileSync(__dirname + '/remote-mic.test.js','utf8');
const mod = src.slice(0, src.indexOf("(async () => {")); 
eval(mod.replace("'use strict';",'') + `;(async()=>{
  const app = await chromium.connectOverCDP('http://127.0.0.1:9333'); const receiver = app.contexts()[0].pages()[0];
  await until(receiver, /Ready/, 90000);
  console.log('Outputs:', await receiver.$$eval('#outSelect option', (o) => o.map((x) => (x.selected?'* ':'')+x.label)), 'warning:', await receiver.textContent('#warning'));
  const e1 = await chromium.launch({ channel:'msedge', args:['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream'] });
  const e2 = await chromium.launch({ channel:'msedge', args:['--use-fake-ui-for-media-stream'] });
  const slack = await e2.newPage(); await slack.goto('http://localhost:8080/mic/');
  console.log('mic seen by other app:', await slack.evaluate(async()=>{ let s=await navigator.mediaDevices.getUserMedia({audio:true}); s.getTracks().forEach(t=>t.stop());
    const d=(await navigator.mediaDevices.enumerateDevices()).filter(d=>d.kind==='audioinput'); const c=d.find(x=>/CABLE Output/.test(x.label)&&x.deviceId!=='default'&&x.deviceId!=='communications');
    startMeter(await navigator.mediaDevices.getUserMedia({audio:{deviceId:{exact:c.deviceId}}})); return d.map(x=>x.label); }));
  console.log('level before connecting', await loudest(slack));
  const sender = await e1.newPage(); await sender.goto(await receiver.evaluate(()=>link())); await sender.click('#connect'); await until(sender,/live/); await until(receiver,/^Connected/);
  console.log(await text(receiver)); const on=await loudest(slack); console.log('level while talking', on);
  await sender.click('#connect'); await sender.waitForTimeout(1500); const off=await loudest(slack); console.log('level after stop', off);
  console.log(on>5&&off<=2?'CABLE OK':'CABLE FAILED'); process.exit(on>5&&off<=2?0:1);
})().catch(e=>{console.error(e);process.exit(1)});`);
