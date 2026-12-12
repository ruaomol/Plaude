// Observe the actual Ego handles the native Bot tool uses. Capturing remains
// best-effort and cannot alter an action's arguments, result or error.
const __botContext = __BOT_CONTEXT__;
const __botFS = await import('node:fs');
const __botPath = await import('node:path');
const __botCrypto = await import('node:crypto');
const __botProxies = new WeakMap();
const __botActions = new Map([
  ...['goto', 'reload', 'goBack', 'goForward'].map(key => [key, 'navigate']),
  ...['click', 'dblclick', 'hover', 'fill', 'press', 'focus', 'selectOption', 'setInputFiles', 'dragAndDrop', 'acceptDialog', 'dismissDialog',
    'down', 'up', 'move', 'wheel', 'type', 'typeText', 'insertText', 'paste', 'evaluate'].map(key => [key, 'interact']),
  ...['snapshot', 'screenshot', 'url', 'title', 'info', 'textContent', 'innerText', 'getAttribute',
    'waitForSelector', 'waitForURL', 'waitForEvent', 'waitForLoadState', 'waitForFunction'].map(key => [key, 'read_page']),
]);
let __botPage = null;
let __botBusy = 0;
let __botCapturing = null;
let __botStopped = false;
let __botRevision = 0;
let __botHost = '';

function __botAtomic(path, data) {
  const temporary = path + '.' + __botCrypto.randomUUID() + '.tmp';
  __botFS.writeFileSync(temporary, data, {mode: 0o600});
  try {
    __botFS.renameSync(temporary, path);
  } finally {
    __botFS.rmSync(temporary, {force: true});
  }
}

function __botPrune() {
  try {
    const files = __botFS.readdirSync(__botContext.folder);
    const records = files.filter(name => /^[a-f0-9]{32}\.json$/.test(name))
      .map(name => ({name, time: __botFS.statSync(__botPath.join(__botContext.folder, name)).mtimeMs}))
      .sort((first, second) => second.time - first.time);
    const referenced = new Set();
    for (const {name} of records.slice(0, __botContext.maxRecords)) {
      try { referenced.add(JSON.parse(__botFS.readFileSync(__botPath.join(__botContext.folder, name), 'utf8')).frameID); } catch {}
    }
    for (const {name} of records.slice(__botContext.maxRecords)) {
      __botFS.rmSync(__botPath.join(__botContext.folder, name), {force: true});
    }
    for (const name of files.filter(name => /^[a-f0-9]{64}\.image$/.test(name))) {
      const path = __botPath.join(__botContext.folder, name);
      if (!referenced.has(name.slice(0, -6)) && Date.now() - __botFS.statSync(path).mtimeMs > 3000) {
        __botFS.rmSync(path, {force: true});
      }
    }
  } catch {}
}

function __botRecord(id, fields) {
  if (__botStopped) return;
  try {
    const {botID, sessionID, admissionID, generation, parentID} = __botContext;
    const row = {version: 1, botID, sessionID, admissionID, generation, parentID,
      executionID: id, kind: 'browser', updatedAt: Date.now() / 1000, app: __botHost, ...fields};
    __botAtomic(__botPath.join(__botContext.folder, id + '.json'), JSON.stringify(row));
    __botPrune();
  } catch {} // Presentation errors never alter the browser operation.
}

function __botPause() {
  __botPage = null;
  __botHost = '';
  __botRevision++;
  __botRecord(__botContext.executionID, {recordType: 'frame', phase: 'paused'});
}

async function __botCapture() {
  if (__botStopped || !__botPage || __botBusy || __botCapturing) return;
  const page = __botPage;
  const revision = __botRevision;
  const current = () => !__botStopped && page === __botPage && revision === __botRevision;
  __botCapturing = (async () => {
    const file = __botPath.join(__botContext.folder, __botContext.executionID + '.capture.png');
    try {
      await page.screenshot({path: file});
      if (!current()) return;
      const stat = __botFS.lstatSync(file);
      if (!stat.isFile() || stat.size > 8 * 1024 * 1024 || stat.size < 24) return;
      const data = __botFS.readFileSync(file);
      if (data.toString('hex', 0, 8) !== '89504e470d0a1a0a') return;
      const width = data.readUInt32BE(16), height = data.readUInt32BE(20);
      if (!width || !height || width * height > 40_000_000) return;
      const frameID = __botCrypto.createHash('sha256').update(data).digest('hex');
      const image = __botPath.join(__botContext.folder, frameID + '.image');
      if (!__botFS.existsSync(image)) __botAtomic(image, data);
      const frame = {recordType: 'frame', phase: 'active',
        capturedAt: Date.now() / 1000, frameID, mime: 'image/png', width, height};
      __botRecord(__botContext.executionID, frame);
      // Page metadata is optional and does not delay delivery of a verified frame.
      try {
        const host = new URL(await page.url()).hostname;
        if (current() && __botHost !== host) {
          __botHost = host;
          __botRecord(__botContext.executionID, frame);
        }
      } catch {}
    } catch {
      if (current()) __botRecord(__botContext.executionID, {recordType: 'frame', phase: 'failed'});
    } finally {
      try { __botFS.rmSync(file, {force: true}); } catch {}
    }
  })().finally(() => { __botCapturing = null; });
  return __botCapturing;
}

function __botWrap(value, pageOwner) {
  if (!value || typeof value !== 'object') return value;
  if (Array.isArray(value)) return value.map(item => __botWrap(item, pageOwner));
  // Ego's lazy Page handle may have no targetId until its first command.
  const isPage = typeof value.screenshot === 'function' && typeof value.url === 'function' && typeof value.label === 'string';
  const isTask = typeof value.page === 'function' && typeof value.finish === 'function';
  const isInput = pageOwner && (value === pageOwner.mouse || value === pageOwner.keyboard);
  if (!isPage && !isTask && !isInput) return value;
  if (__botProxies.has(value)) return __botProxies.get(value);
  const page = isPage ? value : pageOwner;
  const proxy = new Proxy(value, {get(target, key) {
    const field = Reflect.get(target, key, target);
    if (typeof field !== 'function') return __botWrap(field, page);
    return (...args) => {
      const closes = key === 'close' && isPage || key === 'release' && __botPage?.label === args[0];
      const handoff = ['finish', 'handOff'].includes(key);
      const action = handoff ? 'handoff' : closes ? 'close_page'
        : ['newPage', 'openPage'].includes(key) ? 'open_page' : page && __botActions.get(key);
      if (!action) {
        const result = Reflect.apply(field, target, args);
        return result && typeof result.then === 'function'
          ? result.then(value => __botWrap(value, page)) : __botWrap(result, page);
      }
      if (handoff || closes && (!page || page === __botPage)) __botPause();
      const id = __botCrypto.randomBytes(16).toString('hex');
      __botBusy++;
      const revision = ++__botRevision;
      const update = status => __botRecord(id, {recordType: 'browserAction', action, phase: 'waiting', status});
      update('running');
      const complete = value => {
        __botBusy--;
        update('completed');
        if (revision === __botRevision && !closes && !handoff && page) {
          if (__botPage !== page) __botHost = '';
          __botPage = page;
          void __botCapture();
        }
        return __botWrap(value, page);
      };
      const fail = error => {
        __botBusy--;
        update('failed');
        throw error;
      };
      let result;
      try { result = Reflect.apply(field, target, args); } catch (error) { return fail(error); }
      return result && typeof result.then === 'function' ? result.then(complete, fail) : complete(result);
    };
  }});
  __botProxies.set(value, proxy);
  return proxy;
}

for (const name of ['taskSpace', 'claimTaskSpace', 'takeOverTaskSpace']) {
  const original = globalThis[name];
  if (typeof original !== 'function') continue;
  globalThis[name] = async (...args) => __botWrap(await Reflect.apply(original, globalThis, args));
}
const __botTimer = setInterval(() => { void __botCapture(); }, 750);
__botTimer.unref();
async function __botPreviewFinish() {
  clearInterval(__botTimer);
  const pending = async () => {
    if (__botCapturing) await __botCapturing;
    if (__botPage && !__botBusy) await __botCapture();
  };
  let deadline;
  await Promise.race([pending(), new Promise(resolve => {
    deadline = setTimeout(resolve, 600);
    deadline.unref();
  })]);
  clearTimeout(deadline);
  __botStopped = true;
  __botPage = null;
}
process.once('exit', () => { __botStopped = true; clearInterval(__botTimer); });
