'use strict';

// Remote Mic, the part both sides share. The page on the computer (or phone) you sit at sends its
// microphone; the Remote Mic app on the computer you control receives it and plays it into a virtual
// cable, which apps there use as their microphone.
//
// The sound goes directly between the two over encrypted WebRTC. To find each other they swap a few
// short messages through a public ntfy server. Those messages are encrypted with a key made from the
// code in the link, so the server can neither read nor fake them.

const ROLE = document.body.dataset.role;         // send or receive
const MAX_CLOCK_DIFFERENCE_MS = 300000;          // older messages are ignored
const MAX_MESSAGE = 4096;                        // ntfy's limit
const DEFAULT_SERVER = 'https://ntfy.sh';
const DEFAULT_STUN = 'stun:stun.l.google.com:19302';

const $ = (id) => document.getElementById(id);

const load = (key, def) => {
  const v = localStorage.getItem(key);
  return v === null ? def : JSON.parse(v);
};
const save = (key, value) => localStorage.setItem(key, JSON.stringify(value));

let server = DEFAULT_SERVER;
let stun = DEFAULT_STUN;
let code = '';                 // the secret in the link
let channel = null;            // { topic, key, events } while there is a code
let pc = null;
let meter = null;

// state: off, busy, live, muted or error. Each side adds what else has to follow it.
function setStatus(state, text) {
  $('status').className = state;
  $('status').textContent = text;
  statusChanged(state, text);
}

function connected() {
  return !!pc && pc.connectionState === 'connected';
}

function warn(text) {
  $('warning').textContent = text;
  $('warning').hidden = !text;
}

// ---------- the code in the link ----------

const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';  // no I, L, O or U, which are easy to misread
const CODE_LENGTH = 26;                               // 130 random bits

function newCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(CODE_LENGTH));
  return Array.from(bytes, (b) => ALPHABET[b % 32]).join('');
}

function cleanCode(text) {
  const c = text.toUpperCase().replace(/[^0-9A-Z]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
  return c.length === CODE_LENGTH && !c.includes('U') ? c : '';
}

const prettyCode = (c) => c.replace(/(.{5})(?=.{5})/g, '$1-');

const bytesOf = (text) => new TextEncoder().encode(text);

async function openChannel() {
  if (channel) channel.events.close();
  channel = null;
  if (!code) return;
  const forCode = code;
  const base = await crypto.subtle.importKey('raw', bytesOf(code), 'HKDF', false, ['deriveBits', 'deriveKey']);
  const derive = (info) => ({ name: 'HKDF', hash: 'SHA-256', salt: bytesOf('screen-privacy remote mic'), info: bytesOf(info) });
  const id = new Uint8Array(await crypto.subtle.deriveBits(derive('topic'), base, 128));
  const key = await crypto.subtle.deriveKey(derive('key'), base, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
  if (forCode !== code) return;  // the code was changed meanwhile
  const topic = 'spmic-' + Array.from(id, (b) => b.toString(16).padStart(2, '0')).join('');
  const events = new EventSource(`${server}/${topic}/sse`);
  channel = { topic, key, events };
  // Both the browser and ntfy fire an "open" event. Only ntfy's means that messages will now arrive.
  events.addEventListener('open', (ev) => { if (ev instanceof MessageEvent) onChannelOpen(); });
  events.addEventListener('error', () => {
    if (!connected()) setStatus('error', 'Cannot reach the pairing server. Trying again…');
    // The browser gives up for good after some errors, for example "too many requests".
    if (events.readyState === EventSource.CLOSED) {
      setTimeout(() => { if (channel && channel.events === events) openChannel(); }, 60000);
    }
  });
  events.onmessage = async (ev) => {
    let msg;
    try {
      msg = await unseal(JSON.parse(ev.data).message, key);
    } catch (e) {
      return;  // not from our other computer
    }
    if (!channel || channel.events !== events || msg.from === ROLE) return;
    if (Math.abs(Date.now() - msg.t) > MAX_CLOCK_DIFFERENCE_MS) {
      if (!connected()) setStatus('error', 'The clocks of the two computers differ by more than 5 minutes. Correct the time and try again.');
      return;
    }
    onMessage(msg);
  };
}

async function pipe(bytes, transform) {
  return new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(transform)).arrayBuffer());
}

async function seal(msg, key) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const packed = await pipe(bytesOf(JSON.stringify(msg)), new CompressionStream('deflate-raw'));
  const box = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, packed));
  return btoa(String.fromCharCode(...iv, ...box));
}

async function unseal(text, key) {
  const all = Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  const packed = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: all.slice(0, 12) }, key, all.slice(12));
  return JSON.parse(new TextDecoder().decode(await pipe(packed, new DecompressionStream('deflate-raw'))));
}

async function send(msg) {
  if (!channel) throw new Error('There is no link yet.');
  const body = await seal(Object.assign({ from: ROLE, t: Date.now() }, msg), channel.key);
  if (body.length > MAX_MESSAGE) throw new Error('The connection details are too long to send.');
  // cache=no, firebase=no: the server passes the message on and does not keep it.
  const r = await fetch(`${server}/${channel.topic}?cache=no&firebase=no`, { method: 'POST', body })
    .catch(() => { throw new Error(`The pairing server (${new URL(server).host}) refused or cannot be reached from this network.`); });
  if (r.status === 429) throw new Error('The pairing server is limiting messages.');
  if (!r.ok) throw new Error(`The pairing server answered with error ${r.status}.`);
}

// ---------- the connection ----------

function closeConnection() {
  if (pc) pc.close();
  pc = null;
}

function newConnection(onLost) {
  closeConnection();
  const conn = new RTCPeerConnection({ iceServers: [{ urls: stun }] });
  pc = conn;
  conn.addEventListener('connectionstatechange', () => {
    if (conn !== pc) return;
    const s = conn.connectionState;
    if (s === 'connected') {
      onConnected();
    } else if (s === 'failed') {
      onLost();
    } else if (s === 'disconnected') {
      setStatus('busy', 'Connection interrupted…');
      setTimeout(() => { if (conn === pc && !connected()) onLost(); }, 8000);
    }
  });
  return conn;
}

// Wait until the network addresses are in the description, so one message is enough.
function gathered(conn) {
  return new Promise((resolve) => {
    if (conn.iceGatheringState === 'complete') { resolve(); return; }
    const timer = setTimeout(resolve, 4000);
    conn.addEventListener('icegatheringstatechange', () => {
      if (conn.iceGatheringState !== 'complete') return;
      clearTimeout(timer);
      resolve();
    });
  });
}

// ---------- level meter ----------

function startMeter(stream) {
  stopMeter();
  const ctx = new AudioContext();
  const analyser = ctx.createAnalyser();
  analyser.fftSize = 1024;
  ctx.createMediaStreamSource(stream).connect(analyser);
  const buf = new Uint8Array(analyser.fftSize);
  const timer = setInterval(() => {
    analyser.getByteTimeDomainData(buf);
    const peak = buf.reduce((max, v) => Math.max(max, Math.abs(v - 128)), 0);
    $('level').style.width = Math.min(100, Math.round((peak / 128) * 160)) + '%';
  }, 100);
  meter = { ctx, timer };
}

function stopMeter() {
  if (!meter) return;
  clearInterval(meter.timer);
  meter.ctx.close();
  meter = null;
  $('level').style.width = '0';
}
