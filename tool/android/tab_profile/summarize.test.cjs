'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { summarize } = require('./summarize.cjs');
const e = (sample, mark, ts) => ({ name: 'Makaw.TB1.' + mark, ts, args: { sample, unrelated: 'never-echo' } });

test('per-run IDs, medians and nearest rank p95 use microsecond trace clocks', () => {
  const report = summarize([{ traceEvents: [e('1', 'create', 1000), e(1, 'firstEdit', 13000)] },
    [e(1, 'create', 5000), e(1, 'firstEdit', 25000), e(1, 'submit', 30000),
      e(1, 'viewRequested', 31000), e(1, 'viewAttached', 45000), e(1, 'pageCommitVisible', 70000)]]);
  assert.equal(report.attempts, 2);
  assert.deepEqual(report.actionToAcceptedEdit, { n: 2, medianMs: 16, p95Ms: 20 });
  assert.equal(report.viewRequestToAttachment.medianMs, 14);
  assert.equal(report.attachmentToPageCommit.p95Ms, 25);
  assert.equal(JSON.stringify(report).includes('never-echo'), false);
});
test('partial trials and allocations without a submit remain visible; warm IME is separate', () => {
  const r = summarize([[e(1, 'create', 0), e(1, 'viewRequested', 1), e(1, 'imeAlreadyVisible', 1),
    e(1, 'imeInset', 10), e(2, 'create', 2000), e(2, 'imeInset', 9000), e(3, 'firstEdit', 9999)]]);
  assert.equal(r.attempts, 2);
  assert.equal(r.withoutCreate, 1);
  assert.equal(r.missingFirstEdit, 2);
  assert.equal(r.viewWithoutOrBeforeSubmit, 1);
  assert.equal(r.imeAlreadyVisible, 1);
  assert.deepEqual(r.actionToNewImeInset, { n: 1, medianMs: 7, p95Ms: 7 });
  assert.deepEqual(r.actionToAcceptedEdit, { n: 0, medianMs: null, p95Ms: null });
});
test('reject malformed/duplicate exports; unrelated events do not manufacture trials', () => {
  assert.throws(() => summarize([{}]));
  assert.throws(() => summarize([[e(1, 'create', 0), e(1, 'create', 1)]]));
  assert.equal(summarize([[{ name: 'other', ts: 1 }, e(1, 'unknown', 1)]]).attempts, 0);
});
