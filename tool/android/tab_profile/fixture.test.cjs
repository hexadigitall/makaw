const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');
test('counts only the two owned documents and retains no request data', async t => {
  const server = fixture();
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const get = path => fetch('http://127.0.0.1:' + server.address().port + path);
  assert.match(await (await get('/original')).text(), /Mark this document/);
  assert.equal((await get('/target')).status, 200);
  assert.equal((await get('/favicon.ico')).status, 404);
  assert.equal((await get('/target?unrelated=ignored')).status, 404);
  assert.deepEqual(await (await get('/counts')).json(), { original: 1, target: 1 });
});
