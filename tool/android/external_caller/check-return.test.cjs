'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {resumed,recentsEvidence,textProof,rejectDetour} = require('./check-return.cjs');
const fixture='dev.makaw.qa.caller', viewer='com.hexadigitall.makaw.qa.ex1';
const root=`  * Recent #0: Task{abc #423 A=12:${fixture} U=0}\n      intent={cmp=${fixture}/.CallerActivity}\n      realActivity={${fixture}/${fixture}.CallerActivity}\n`;
test('recognizes the foreground Activity on API 30/36 without mistaking task history for foreground',()=>{
  const caller=`ActivityRecord{abc u0 ${fixture}/.CallerActivity t423}`;
  assert.deepEqual(resumed(` mResumedActivity: ${caller}`),{pkg:fixture,activity:'.CallerActivity',task:'423'});
  assert.equal(resumed(` Hist #0: ${caller}`).pkg,undefined);
  assert.equal(resumed(` ResumedActivity: ${caller}\n topResumedActivity=ActivityRecord{def u10 ${viewer}/com.hexadigitall.makaw.ExternalFileActivity t22}`).task,'22');
});
test('Recents must include this exact fixture task; a warm launcher is fine, a viewer root is not',()=>{
  const entry=(activity)=>` * Recent #1: Task{def #51}\n    realActivity={${viewer}/com.hexadigitall.makaw.${activity}}\n`;
  assert.doesNotThrow(()=>recentsEvidence(root+entry('MainActivity'),'423'));
  assert.throws(()=>recentsEvidence(root+entry('ExternalFileActivity'),'423'),/Transient viewer/);
  assert.throws(()=>recentsEvidence('', '423'), /not identifiable/);
  assert.throws(()=>recentsEvidence(root,'51'),/not identifiable/);
});
test('two identically named attachments require distinct content; a title or controls are not content proof',()=>{
  const body='EX1 synthetic harbour timetable — txt2';
  assert.equal(textProof('txt2',body),true); assert.equal(textProof('txt',body),false);
  assert.equal(textProof('rtf','EX1 attachment'),false); assert.equal(textProof('wav','Play'),false);
});

test('selecting production, a second chooser, the workspace, or device Home cannot pass for a direct return',()=>{
  assert.throws(()=>rejectDetour({pkg:'com.hexadigitall.makaw',activity:'.MainActivity'},'viewer'),/Production/);
  assert.throws(()=>rejectDetour({pkg:viewer,activity:'.MainActivity'},'return'),/workspace/);
  assert.throws(()=>rejectDetour({pkg:'android',activity:'com.android.internal.app.ChooserActivity'},'return'),/second chooser/);
  assert.throws(()=>rejectDetour({pkg:'example.launcher',activity:'.Home'},'return'),/another activity/);
  assert.doesNotThrow(()=>rejectDetour({pkg:viewer,activity:'com.hexadigitall.makaw.ExternalFileActivity'},'return'));
});
