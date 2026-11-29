// Owner-assisted, read-only real-caller observer. Never opens a chat, taps the
// screen, reads UI text, captures the document, or saves dumps/IDs/filenames.
'use strict';
const {execFileSync}=require('node:child_process');
const {resumed,recentsEvidence}=require('./check-return.cjs');
const QA='com.hexadigitall.makaw.qa.ex1';
const origins=new Set(['com.whatsapp','com.whatsapp.w4b']);
const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms));
function state(dump) {
  const f=resumed(dump);
  const line=dump.split(/\r?\n/).find(l=>/^\s*(?:topResumedActivity|mResumedActivity|ResumedActivity)[:=]\s*ActivityRecord/.test(l) && f.pkg && l.includes(f.pkg+'/'+f.activity+' t'+f.task));
  return {...f,record:line?.match(/ActivityRecord\{(\w+)\s/)?.[1]};
}
async function observe(serial) {
  if(!serial) throw Error('Usage: node observe-whatsapp.cjs SERIAL');
  const sh=(...args)=>execFileSync(process.platform==='win32'?'adb.exe':'adb',['-s',serial,'shell',...args],{encoding:'utf8',windowsHide:true,timeout:15000,maxBuffer:8*1024*1024,stdio:['ignore','pipe','pipe']});
  const foreground=()=>state(sh('dumpsys','activity','activities'));
  const origin=foreground(); if(!origins.has(origin.pkg)||!origin.record) throw Error('WhatsApp must already be in the foreground');
  const user=sh('am','get-current-user').trim(); if(!/^\d+$/.test(user)) throw Error('Unknown active user');
  if(!sh('pm','list','packages','--user',user,QA).split(/\s+/).includes('package:'+QA)) throw Error('WhatsApp confirmed, but fixed QA viewer not installed. No phone action requested.');
  const handler=sh('cmd','package','resolve-activity','--brief','--user',user,'-a','android.intent.action.VIEW','-c','android.intent.category.DEFAULT','-d','content://dev.makaw.qa.caller.sample/pdf','-t','application/pdf','-p',QA);
  if(!handler.includes(QA+'/com.hexadigitall.makaw.ExternalFileActivity')) throw Error('Installed QA package does not handle PDF in its borrowed viewer');
  console.log('Ready: open one PDF from this WhatsApp screen, select Makaw EX1 QA if asked, then Back after the page renders.');
  let seenViewer=false,seenChooser=false,sameViewerTask=false;
  const limit=Date.now()+120000;
  while(Date.now()<limit) {
    const f=foreground();
    if(!f.pkg){await sleep(250);continue;}
    if(f.pkg===origin.pkg) {
      if(seenViewer) {
        if(f.task!==origin.task || f.record!==origin.record || f.activity!==origin.activity) throw Error('WhatsApp resumed, but not the same originating activity and task');
        recentsEvidence(sh('dumpsys','activity','recents'),origin.task,origin.pkg);
        return {origin:'WhatsApp',viewer:'ExternalFileActivity',chooserObserved:seenChooser,viewerInOriginTask:sameViewerTask,sameCallerActivityAndTask:true,noViewerRootInRecents:true,contentAndConversation:'owner visual check required'};
      }
      // WhatsApp can use an intermediate activity to hand off an attachment. Keep the original record; only the final return is compared.
    } else if(f.pkg===QA && f.activity.endsWith('.ExternalFileActivity')) {
      if(!seenViewer) { sameViewerTask=f.task===origin.task;console.log('Fixed viewer foreground confirmed. After verifying the page, use Back.'); }
      seenViewer=true;
    } else if(['android','com.android.intentresolver','com.google.android.intentresolver','com.miui.securitycenter'].includes(f.pkg) && /ChooserActivity|ResolverActivity/.test(f.activity)) {
      if(seenViewer) throw Error('A second chooser appeared after entering the viewer');
      seenChooser=true;
    } else if(f.pkg==='com.hexadigitall.makaw') throw Error('Production Makaw opened, not the candidate');
    else throw Error('A different task or activity took the foreground; no direct return confirmed');
    await sleep(300);
  }
  throw Error(seenViewer?'No return observed within two minutes':'No candidate viewer observed within two minutes');
}
if(require.main===module) observe(process.argv[2]).then(r=>console.log(JSON.stringify(r))).catch(e=>{console.error('NOT VERIFIED: '+(e.message.startsWith('Command failed')?'ADB unavailable':e.message));process.exitCode=1;});
module.exports={state};
