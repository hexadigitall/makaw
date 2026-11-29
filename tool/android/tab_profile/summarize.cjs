// Offline only. Read Chrome/VM timeline exports; never echo arbitrary event
// names, arguments, per-sample identifiers, URLs, text, or trace file paths.
'use strict';
const fs = require('node:fs');
const prefix = 'Makaw.TB1.';
const marks = new Set(['create', 'editableFrame', 'firstEdit', 'imeAlreadyVisible',
  'imeInset', 'submit', 'viewRequested', 'viewAttached', 'pageCommitVisible']);

function distribution(us) {
  if (!us.length) return { n: 0, medianMs: null, p95Ms: null };
  us.sort((a, b) => a - b);
  const n = us.length, hi = Math.floor(n / 2);
  const ms = x => Number((x / 1000).toFixed(3));
  return { n, medianMs: ms(n % 2 ? us[hi] : (us[hi-1] + us[hi]) / 2),
    p95Ms: ms(us[Math.ceil(n * 0.95) - 1]) };
}

function summarize(exports) {
  const samples = [];
  for (const doc of exports) {
    const events = Array.isArray(doc) ? doc : doc?.traceEvents;
    if (!Array.isArray(events)) throw new Error('Expected Chrome trace events');
    const run = new Map(); // sequence starts over in a new process/recording
    for (const e of events) {
      if (typeof e?.name !== 'string' || !e.name.startsWith(prefix)) continue;
      const mark = e.name.slice(prefix.length), id = Number(e.args?.sample);
      if (!marks.has(mark) || !Number.isSafeInteger(id) || id < 1 || !Number.isFinite(e.ts)) continue;
      const key = [e.pid ?? 0, id].join(':');
      let row = run.get(key);
      if (!row) run.set(key, row = {});
      if (row[mark] != null) throw new Error('Duplicate sample marker; use one export per recording');
      row[mark] = e.ts;
    }
    samples.push(...run.values());
  }
  const started = samples.filter(s => s.create != null);
  function metric(from, to, rows = started) {
    return distribution(rows.filter(s => s[from] != null && s[to] >= s[from]).map(s => s[to] - s[from]));
  }
  return { attempts: started.length, withoutCreate: samples.length - started.length,
    missingFirstEdit: started.filter(s => s.firstEdit == null).length,
    imeAlreadyVisible: started.filter(s => s.imeAlreadyVisible != null).length,
    viewWithoutOrBeforeSubmit: started.filter(s => s.viewRequested != null &&
      (s.submit == null || s.viewRequested < s.submit)).length,
    actionToEditableFrame: metric('create', 'editableFrame'),
    actionToAcceptedEdit: metric('create', 'firstEdit'),
    actionToNewImeInset: metric('create', 'imeInset', started.filter(s => s.imeAlreadyVisible == null)),
    submitToViewRequest: metric('submit', 'viewRequested'),
    viewRequestToAttachment: metric('viewRequested', 'viewAttached'),
    attachmentToPageCommit: metric('viewAttached', 'pageCommitVisible'),
  };
}

module.exports = { summarize };
if (require.main === module) {
  try {
    if (process.argv.length < 3) throw new Error('Missing input');
    const report = summarize(process.argv.slice(2).map(p => JSON.parse(fs.readFileSync(p, 'utf8'))));
    console.log(JSON.stringify(report, null, 2));
    if (!report.attempts || report.viewWithoutOrBeforeSubmit) process.exitCode = 1;
  } catch (_) {
    console.error('Cannot summarize. Supply non-overlapping Chrome/VM trace JSON exports for one device/path.');
    process.exitCode = 2;
  }
}
