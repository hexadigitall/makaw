// Android EX1: independent caller -> real chooser -> QA viewer -> same draft/task.
// All device observations stay in memory. See README for evidence boundaries.
'use strict';
const {execFileSync} = require('node:child_process');
const CALLER = 'dev.makaw.qa.caller';
const PRODUCTION = 'com.hexadigitall.makaw';
const QA = PRODUCTION + '.qa.ex1';
const SAMPLES = ['txt','txt2','rtf','text-rtf','wav','png','svg','pdf','bad-pdf'];
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const isCaller = f => f.pkg === CALLER && f.activity.endsWith('.CallerActivity');
const isViewer = f => f.pkg === QA && f.activity.endsWith('.ExternalFileActivity');
const isChooser = f => ['android','com.android.intentresolver','com.google.android.intentresolver','com.miui.securitycenter'].includes(f.pkg) && /(?:ChooserActivity|ResolverActivity)$/.test(f.activity);

function resumed(dump) {
  // Prefer the top-resumed Activity on multi-resume devices; never use a history entry.
  for (const name of ['topResumedActivity','mResumedActivity','ResumedActivity']) {
    const line = dump.split(/\r?\n/).find(l => l.trimStart().startsWith(name + ':') || l.trimStart().startsWith(name + '='));
    const m = line?.match(/ActivityRecord\{[^\n]*? u\d+ ([\w.$]+)\/([\w.$]+) t(\d+)\b/);
    if (m) return {pkg:m[1], activity:m[2], task:m[3]};
  }
  return {};
}
// No UI inspection or input on an unexpected app. Once leaving the viewer,
// waiting past a launcher or second chooser could disguise the reported defect.
function rejectDetour(f, phase) {
  if (!f.pkg) return;
  if (f.pkg===PRODUCTION) throw Error('Production Makaw opened instead of Makaw EX1 QA; stop here');
  if (f.pkg===QA && f.activity.endsWith('.MainActivity')) throw Error('Makaw workspace opened instead of the borrowed viewer');
  if (phase==='return' && !isViewer(f) && !isCaller(f)) {
    throw Error(isChooser(f)?'A second chooser appeared after viewer Back':'Back left the caller task for another activity');
  }
}
function recentsEvidence(dump, task, caller=CALLER) {
  const entries = dump.split(/^\s*\* Recent #\d+:\s*/m).slice(1);
  const rootLines = s => s.split(/\r?\n/).filter(l => /^\s*(?:realActivity|baseIntent|intent)=/.test(l));
  const origin = entries.some(s => s.split(/\r?\n/,1)[0].match(/\s#(\d+)\b/)?.[1] === task && rootLines(s).some(l => l.includes(caller+'/') && (caller!==CALLER || l.includes('.CallerActivity'))));
  if (!origin) throw Error('Origin root not identifiable in Recents');
  if (entries.some(s => rootLines(s).some(l => l.includes(QA+'/') && l.includes('.ExternalFileActivity')))) throw Error('Transient viewer still roots a recent task');
}
function textOf(n) { return [n.text,n['content-desc'],n.tooltip].filter(Boolean).join('\n'); }
function label(nodes, name) { return nodes.find(n => textOf(n).split('\n').some(v=>v.trim()===name) && n.bounds!=='[0,0][0,0]'); }
function textProof(sample, text) {
  if (sample === 'txt' || sample === 'txt2') return new RegExp(`EX1 synthetic harbour timetable — ${sample}\\b`).test(text);
  return ['rtf','text-rtf'].includes(sample) && text.includes('EX1 synthetic harbour timetable');
}
function callerState(ns) {
  return {marker:ns.find(n => n.package === CALLER && n.text.startsWith('Fixture conversation '))?.text,
          draft:ns.find(n => n.package === CALLER && n.class === 'android.widget.EditText')?.text};
}
async function main([serial, sample='txt', mode='button', input='auto']) {
  const handsOn=input==='--hands-on';
  if (!serial || !['auto','--hands-on'].includes(input) || !SAMPLES.includes(sample) || !['button','toolbar','chooser-only'].includes(mode)) throw Error('Usage: node check-return.cjs SERIAL SAMPLE [button|toolbar|chooser-only] [--hands-on]');
  const adb = (...args) => execFileSync(process.platform === 'win32' ? 'adb.exe' : 'adb',['-s',serial,...args],{encoding:'utf8',stdio:['ignore','pipe','pipe'],windowsHide:true,timeout:25000,maxBuffer:8*1024*1024});
  const sh = (...args) => adb('shell',...args);
  const front = () => resumed(sh('dumpsys','activity','activities'));
  const guard = test => { if (!test(front())) throw Error('Foreground changed; no input sent'); };
  async function waitFor(test, phase) {
    for (let i=0; i<(handsOn?180:24); i++) { const f=front(); if(test(f)) return f; if(phase) rejectDetour(f,phase); await sleep(350); }
    throw Error('Expected activity did not resume');
  }
  function nodes(test) {
    guard(test); const xml=adb('exec-out','uiautomator','dump','/dev/tty'); guard(test);
    return [...xml.matchAll(/<node\s+([^>]*?)>/g)].map(n => Object.fromEntries([...n[1].matchAll(/([\w-]+)="([^"]*)"/g)].map(m => [m[1],m[2].replaceAll('&#10;','\n')])));
  }
  function tap(node,test) {
    const b=node?.bounds?.match(/^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$/)?.slice(1).map(Number);
    if (!b || b[2]<=b[0] || b[3]<=b[1]) throw Error('Expected control not visible; no input sent');
    guard(test); sh('input','tap',String((b[0]+b[2])>>1),String((b[1]+b[3])>>1));
  }
  const back = test => { guard(test); sh('input','keyevent','KEYCODE_BACK'); };
  let phase='preflight';
  try {
    const user=sh('am','get-current-user').trim(); if(!/^\d+$/.test(user)) throw Error('Unknown active user');
    for (const pkg of (mode === 'chooser-only' ? [CALLER] : [CALLER,QA])) {
      if (!sh('pm','list','packages','--user',user,pkg).split(/\s+/).includes('package:'+pkg)) throw Error('Missing test APK: '+pkg);
    }
    if (!/^\s*showing=false\s*$/m.test(sh('dumpsys','window','policy'))) throw Error('Unlock device normally before testing');
    // Use a fresh synthetic caller task: an old fixture task can still have production Makaw on top. Never clear that task.
    phase='caller'; sh('am','start','--user',user,'-W','-f','0x18000000','-n',CALLER+'/.CallerActivity','--es','sample',sample,'--ez','chooserOnly',String(mode==='chooser-only'));
    const origin=await waitFor(isCaller), before=nodes(isCaller), old=callerState(before);
    if (!old.marker || !old.draft?.startsWith('EX1 draft ')) throw Error('Missing synthetic conversation/draft');
    phase='tap fixture'; if(handsOn) console.log(`On the phone: tap View fixture ${sample}.`); else tap(before.find(n => n.package===CALLER && n.text.toLowerCase() === `view fixture ${sample}`),isCaller);
    phase='chooser'; await waitFor(isChooser);
    let evidence=null, nestedMenu=false;
    if (mode === 'chooser-only') {
      if(handsOn) console.log('On the phone: press Back to cancel the chooser.'); else back(isChooser); // preflight ONLY; never reported as a viewer pass
    } else {
      if(handsOn) console.log('On the phone: select Makaw EX1 QA (not Makaw), then wait in the reader.');
      else {
        let target;
        for(let i=0;i<4 && !target;i++) {
          const choices=nodes(isChooser); target=label(choices,'Makaw EX1 QA');
          if(target) break;
          const panel=choices.find(n=>n.scrollable==='true' && /(?:contentPanel|resolver_list|drawer_layout)$/.test(n['resource-id']));
          const b=panel?.bounds?.match(/^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$/)?.slice(1).map(Number);
          if(i===1 && b) {
            const x=String((b[0]+b[2])>>1), h=b[3]-b[1]; guard(isChooser);
            sh('input','swipe',x,String(Math.round(b[1]+h*.82)),x,String(Math.round(b[1]+h*.32)),'380');
          }
          await sleep(350);
        }
        // Never tap the production app, a coordinate guess, or an "Always" action.
        if (!target) throw Error('QA label not visible in chooser; use the manual procedure');
        tap(target,isChooser);
      }
      phase='viewer'; const v=await waitFor(isViewer,'viewer');
      if (origin.task !== v.task) throw Error('Viewer opened in a different task');
      let ns=[];
      for(let i=0; i<7 && !evidence; i++) {
        ns=nodes(isViewer).filter(n=>n.package===QA); const t=ns.map(textOf).join('\n');
        const bad=/Access expired|could not be (?:read|opened|played|displayed)|Unsupported file type|File not found|Error reading|Failed to load|PdfException|PdfDocumentException|invalid pdf|Invalid PDF|PDF Viewer Error/i.test(t);
        if (sample==='bad-pdf') { if(bad) evidence='expected reader error'; }
        else if (bad) throw Error('Attachment reader reported an error');
        else if (textProof(sample,t)) evidence='verified fixture text';
        else if (sample==='wav' && /\b(?:Play|Pause)\b/.test(t)) evidence='playback control only';
        else if (sample==='pdf' && /Page 1 (?:of|\/) 1\b/.test(t)) evidence='PDF document reported one page';
        else if (['png','svg'].includes(sample) && t.includes('EX1 attachment')) evidence='viewer title only';
        if (!evidence) await sleep(450);
      }
      if (!evidence) throw Error('Expected reader evidence not visible');
      if (!handsOn && sample==='txt') {
        phase='nested menu'; tap(label(ns,'Reader Options'),isViewer);
        if (!label(nodes(isViewer),'Larger Font')) throw Error('No open reader menu observed');
        back(isViewer); ns=nodes(isViewer).filter(n=>n.package===QA);
        if (label(ns,'Larger Font') || !textProof(sample,ns.map(textOf).join('\n'))) throw Error('Menu Back did not return to same reader');
        nestedMenu=true;
      }
      phase='back'; if(handsOn) console.log(`On the phone: use ${mode==='button'?'system Back':'the reader’s Back button'} now.`); else if(mode==='button') back(isViewer); else tap(label(ns,'Back'),isViewer);
    }
    phase='return'; const dest=await waitFor(isCaller,mode==='chooser-only'?null:'return'); const after=callerState(nodes(isCaller));
    if (dest.task!==origin.task || after.marker!==old.marker || after.draft!==old.draft) throw Error('Origin task, conversation or draft changed');
    if (mode === 'chooser-only') return {sample,preflight:'chooser cancelled back to same draft/task',viewerTested:false};
    phase='recents'; recentsEvidence(sh('dumpsys','activity','recents'),origin.task);
    return {sample,back:handsOn?'operator (requested '+mode+')':mode,sameTask:true,sameScreenAndDraft:true,noViewerRootInRecents:true,nestedMenu,readerEvidence:evidence};
  } catch (err) {
    const denied=/INJECT_EVENTS|Injecting input events requires|Permission Denial.*inject/i.test(`${err.stderr||''} ${err.stdout||''}`);
    const reason=denied?'Handset disallows ADB input; use manual steps, do not change security settings':err.message.startsWith('Command failed')?'ADB operation failed':err.message;
    throw Error(`${sample} ${mode} at ${phase}: ${reason}`);
  }
}
module.exports={resumed,recentsEvidence,textProof,rejectDetour};
if(require.main===module) main(process.argv.slice(2)).then(r=>console.log(JSON.stringify(r))).catch(e=>{console.error('BLOCKED/FAIL '+e.message);process.exitCode=1;});
