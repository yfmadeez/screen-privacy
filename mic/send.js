'use strict';

// The page on the computer or phone you sit at. The link carries the code after the "#", which
// browsers never send to the website. Nothing about the link is saved here.

const ANSWER_WAIT_MS = 20000;            // how long to wait for an answer
const RETRY_FIRST_MS = 5000;             // pause before trying again; doubles each time...
const RETRY_MAX_MS = 600000;             // ...up to this, to stay under the server's daily limit

let wanted = false;            // keep the connection up
let muted = false;
let mic = null;                // the open microphone track
let session = '';              // id of the latest call
let attempts = 0;
let retryTimer = null;
let wakeLock = null;

function statusChanged() {
  $('connect').textContent = wanted ? 'Stop mic' : 'Start mic';
  $('mute').disabled = !wanted;
  $('mute').textContent = muted ? 'Unmute' : 'Mute';
}

function onConnected() {
  attempts = 0;
  clearTimeout(retryTimer);
  setStatus(muted ? 'muted' : 'live', muted ? 'Connected. Your mic is muted.' : 'Connected. Your mic is live.');
}

// ---------- microphone ----------

async function openMic() {
  if (mic && mic.readyState === 'live') return;
  const id = load('micId', '');
  const options = {
    noiseSuppression: load('noise', true),
    echoCancellation: load('echo', true),
    autoGainControl: true,
    channelCount: 1,
  };
  const known = (await navigator.mediaDevices.enumerateDevices()).some((d) => d.kind === 'audioinput' && d.deviceId === id);
  if (id && known) options.deviceId = { exact: id };
  const stream = await navigator.mediaDevices.getUserMedia({ audio: options });
  const [track] = stream.getAudioTracks();
  if (!wanted || (mic && mic.readyState === 'live')) { track.stop(); return; }  // stopped, or opened twice, meanwhile
  closeMic();
  mic = track;
  mic.enabled = !muted;
  // Unplugged: carry on with another microphone.
  mic.addEventListener('ended', () => { if (mic === track) switchMic(); });
  startMeter(stream);
  await listMics();  // the names are known only after the mic was allowed
}

function closeMic() {
  if (mic) mic.stop();
  mic = null;
  stopMeter();
}

// Change the microphone or its options without dropping the connection.
async function switchMic() {
  if (!wanted) return;
  try {
    closeMic();
    await openMic();
    if (pc && mic) await pc.getSenders()[0].replaceTrack(mic);
  } catch (e) {
    disconnect(micError(e));
  }
}

function micError(e) {
  if (e.name === 'NotAllowedError') return 'This browser is not allowed to use the microphone. Allow it in the address bar or in Windows settings, or open the link on your phone instead.';
  if (e.name === 'NotFoundError') return 'No microphone was found on this device.';
  return 'Could not start the microphone: ' + e.message;
}

async function listMics() {
  const mics = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audioinput' && d.deviceId !== 'communications');
  const chosen = mic ? mic.getSettings().deviceId : load('micId', '');
  $('micSelect').replaceChildren(...mics.map((d) => new Option(d.label || 'Default microphone', d.deviceId, false, d.deviceId === chosen)));
}

// ---------- calling the remote computer ----------

function connect() {
  wanted = true;
  attempts = 0;
  keepAwake();
  call();
}

function disconnect(reason) {
  if (session) send({ kind: 'bye', s: session }).catch(() => {});
  wanted = false;
  session = '';
  clearTimeout(retryTimer);
  closeConnection();
  closeMic();
  if (wakeLock) wakeLock.release().catch(() => {});
  wakeLock = null;
  setStatus(reason ? 'error' : 'off', reason || 'Your mic is off.');
}

async function call() {
  clearTimeout(retryTimer);
  const mine = session = crypto.randomUUID();
  const current = () => wanted && session === mine;
  setStatus('busy', 'Calling the remote computer…');
  try {
    await openMic();
  } catch (e) {
    if (current()) disconnect(micError(e));
    return;
  }
  if (!current()) return;
  const conn = newConnection(() => { attempts = 0; retry('Connection lost.'); });
  try {
    conn.addTransceiver(mic, { direction: 'sendonly' });
    await conn.setLocalDescription(await conn.createOffer());
    await gathered(conn);
    if (!current()) return;
    await send({ kind: 'offer', s: mine, sdp: conn.localDescription.sdp });
  } catch (e) {
    if (current()) retry(e.message);
    return;
  }
  if (!current() || connected()) return;
  retryTimer = setTimeout(() => {
    if (!current() || connected()) return;
    // An answer arrived but no sound path was found: the usual sign of a strict network.
    retry(conn.signalingState === 'stable'
      ? 'The remote computer answered, but this network blocks the direct connection. Your phone on mobile data may work.'
      : 'The remote computer did not answer. Is this its newest link?');
  }, ANSWER_WAIT_MS);
}

function retry(reason) {
  clearTimeout(retryTimer);
  if (!wanted) return;
  const pause = Math.min(RETRY_FIRST_MS * 2 ** attempts, RETRY_MAX_MS);
  attempts += 1;
  setStatus('error', `${reason} Trying again…`);
  retryTimer = setTimeout(call, pause);
}

function onChannelOpen() {
  if (wanted && !connected()) call();
}

function onMessage(msg) {
  if (!wanted) return;
  if (msg.kind === 'ready') {
    attempts = 0;
    call();
  } else if (msg.kind === 'answer' && msg.s === session && pc && pc.signalingState === 'have-local-offer') {
    pc.setRemoteDescription({ type: 'answer', sdp: msg.sdp }).catch((e) => retry(e.message));
  } else if (msg.kind === 'bye') {
    session = '';
    disconnect('The remote computer ended the connection. Your mic is off.');
  }
}

// A phone that locks its screen stops the mic, so keep the screen on.
async function keepAwake() {
  try {
    if (wanted && navigator.wakeLock) wakeLock = await navigator.wakeLock.request('screen');
  } catch (e) { /* not essential */ }
}

// ---------- page ----------

// Accepts a whole link or just the code.
function readLink(text) {
  const p = new URLSearchParams(text.includes('#') ? text.slice(text.indexOf('#') + 1) : 'c=' + text.trim());
  code = cleanCode(p.get('c') || '');
  server = p.get('s') || DEFAULT_SERVER;
  stun = p.get('u') || DEFAULT_STUN;
  return !!code;
}

function openLink() {
  $('codePanel').hidden = true;
  $('sendPanel').hidden = false;
  openChannel().catch((e) => setStatus('error', 'Could not start: ' + e.message));
}

$('optNoise').checked = load('noise', true);
$('optEcho').checked = load('echo', true);
$('connect').onclick = () => (wanted ? disconnect() : connect());
$('mute').onclick = () => {
  muted = !muted;
  if (mic) mic.enabled = !muted;
  if (connected()) onConnected(); else statusChanged();
};
$('micSelect').onchange = (ev) => { save('micId', ev.target.value); switchMic(); };
$('optNoise').onchange = (ev) => { save('noise', ev.target.checked); switchMic(); };
$('optEcho').onchange = (ev) => { save('echo', ev.target.checked); switchMic(); };
$('useCode').onclick = () => {
  if (readLink($('codeIn').value)) openLink();
  else $('codeNote').textContent = 'That is not a complete link or code. Copy it again on the remote computer.';
};
document.addEventListener('visibilitychange', () => { if (!document.hidden) keepAwake(); });
window.addEventListener('online', () => { if (wanted && !connected()) { attempts = 0; call(); } });
window.addEventListener('hashchange', () => location.reload());

if (readLink(location.hash)) openLink();
else $('codePanel').hidden = false;
if (navigator.mediaDevices) {
  navigator.mediaDevices.addEventListener('devicechange', listMics);
  listMics();
}
