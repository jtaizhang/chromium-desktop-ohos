import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

function fixture() {
  const read = path => readFileSync(new URL('../web_engine/src/main/ets/' + path, import.meta.url), 'utf8');
  const adapter = read('adapter/RunningLockAdapter.ets')
    .replace(/^import .*$/gm, '')
    .replace(/^\s*@(injectable\(\)|LogMethod)\s*$/gm, '')
    .replace('@inject(ContextAdapter) ', '');
  const bind = read('jsbindings/RunningLockAdapterBind.ets').replace(/^import .*$/gm, '');
  const functions = new Map();
  const failures = [];
  let target;
  const code = stripTypeScriptTypes((adapter + '\n' + bind).replaceAll('export ', ''), { mode: 'transform' });
  runInNewContext(code +
    '\nconst instance = new RunningLockAdapter(ctx);\n' +
    'const Inject = { getOrCreate: () => instance };\nRunningLockAdapterBind.bind();', {
      BaseAdapter: class {},
      ctx: { getActiveProxy: () => ({ getWindow: () => target }) },
      JsBindingUtils: { bindFunction: (name, handler) => functions.set(name, handler) },
      LogUtil: { error: (_, message) => failures.push(message) }
    });
  return {
    failures,
    activate(value) { target = value; },
    acquire: functions.get('RunningLock.Acquire'),
    release: functions.get('RunningLock.Release')
  };
}

const settle = () => new Promise(resolve => setImmediate(resolve));
const fake = (id, update) => ({ getWindowProperties: () => ({ id }), setWindowKeepScreenOn: update });

test('releasing page requests leaves the playing video protected until its own release', async () => {
  const api = fixture();
  const changes = [];
  api.activate(fake(7, async on => changes.push(on)));
  const video = api.acquire();
  await settle();
  for (let i = 0; i < 11; i++) api.release(api.acquire());
  await settle();
  assert.deepEqual(changes, [true]);
  api.release(video);
  api.release(video);
  await settle();
  assert.deepEqual(changes, [true, false]);
});

test('each release targets its original window even after focus changes', async () => {
  const api = fixture();
  const one = [], two = [];
  api.activate(fake(3, async on => one.push(on)));
  const a = api.acquire();
  api.activate(fake(5, async on => two.push(on)));
  const b = api.acquire();
  await settle();
  api.release(a);
  await settle();
  assert.deepEqual(one, [true, false]);
  assert.deepEqual(two, [true]);
  api.release(b);
  await settle();
  assert.deepEqual(two, [true, false]);
});

test('a pending update cannot clear a replacement request', async () => {
  const api = fixture();
  let complete;
  const pending = new Promise(resolve => { complete = resolve; });
  const changes = [];
  api.activate(fake(8, on => { changes.push(on); return pending; }));
  const first = api.acquire();
  await settle();
  api.release(first);
  const second = api.acquire();
  complete();
  await settle();
  assert.equal(changes.at(-1), true);
  assert.ok(!changes.includes(false));
  api.release(second);
  await settle();
  assert.equal(changes.at(-1), false);
});

test('missing and closed windows leave no stale request on the next window', async () => {
  const api = fixture();
  assert.equal(api.acquire(), -1);
  api.activate({ getWindowProperties() { throw { code: 101 }; } });
  assert.equal(api.acquire(), -1);
  api.activate(fake(2, async () => { throw { code: 102 }; }));
  const old = api.acquire();
  await settle();
  api.release(old);
  await settle();
  assert.equal(api.failures.length, 3);
  const changes = [];
  api.activate(fake(2, async on => changes.push(on)));
  api.acquire();
  await settle();
  assert.deepEqual(changes, [true]);
});
