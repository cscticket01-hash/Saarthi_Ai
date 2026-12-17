'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto'),vm=require('node:vm'),fs=require('node:fs');
const {createManagedSchools,protect,unprotect,clean,scriptUrl}=require('../managed-schools');
test('website exam reads require developer auth, retain tenant isolation and suppress duplicate tombstones',async()=>{
 const f=fixture(async(_,opt)=>{
  const envelope=JSON.parse(opt.body),request=JSON.parse(envelope.payload);
  const row={schoolId:envelope.schoolId,examId:'unit',personId:'pupil',timestamp:1};
  const records=request.collection==='exams'?{unit:{...row,name:'Unit Test'}}:request.collection==='exam_center_results'?{own:row,removed:row}:{own:{...row,timestamp:2,marks:90},removed:{schoolId:envelope.schoolId,_syncDeleted:true}};
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:envelope.schoolId,records})};
 });
 await assert.rejects(f.call({action:'developer/managed/exams',schoolId:A}),e=>e.status===403);assert.equal(f.sent.length,0);
 const result=await f.call({action:'developer/managed/exams',schoolId:A},'developer');
 assert.equal(result.schoolId,A);assert.equal(result.exams.length,1);assert.equal(result.results.length,1);assert.equal(result.results[0].marks,90);
 assert(f.sent.every(item=>JSON.parse(item.opt.body).schoolId===A));
 const foreign=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,records:{foreign:{schoolId:B}}})}));
 await assert.rejects(foreign.call({action:'developer/managed/exams',schoolId:A},'developer'),e=>e.status===502);
});
const {fixture,A,B,key,secret,time}=require('./helpers/managed-school-broker');
test('developer controls school TemplateForge separately from global upload maintenance',async()=>{
 const f=fixture(), global='developer/managed/features/global/', feature='developer/managed/features/';
 const upload={action:'managed/file/upload',name:'school_template_receipt_'+'a'.repeat(64)+'.png',mime:'image/png',base64:'YQ=='};
 const initial=await f.call({action:'managed/features'});
 assert.equal(initial.customTemplates,false);assert.equal(initial.uploadEnabled,true);
 assert.equal(initial.expiresAt,time+86400000);
 await assert.rejects(f.call({action:feature+'set',schoolId:A,enabled:true,expectedRevision:0}),e=>e.status===403);
 await assert.rejects(f.call(upload),e=>e.code==='TEMPLATE_FEATURE_LOCKED');
 assert.equal(f.sent.length,0);
 await assert.rejects(f.call({action:'managed/features',schoolId:B}),e=>e.status===403);
 const entitlement={...f.docs.get('school_entitlements/'+A)};
 const enabled=await f.call({action:feature+'set',schoolId:A,enabled:true,expectedRevision:0},'developer');
 assert.equal(enabled.revision,1);assert.equal(enabled.enabled,true);
 assert.equal(f.docs.get('school_entitlements/'+A).expiresAt,entitlement.expiresAt);
 assert.equal((await f.call({action:'managed/features'},'B')).customTemplates,false);
 assert.equal((await f.call({action:'managed/features'},'A-new-pc')).customTemplates,true);
 await f.call(upload);
 const paused=await f.call({action:global+'set',uploadEnabled:false,expectedRevision:0},'developer');
 assert.equal(paused.revision,1);
 const policy=await f.call({action:'managed/features'});
 assert.equal(policy.customTemplates,true);assert.equal(policy.uploadEnabled,false);
 await assert.rejects(f.call(upload),e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 await assert.rejects(f.call({...upload,action:'managed/file/upload/resumable',operation:'part'}),e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 await assert.rejects(f.call({action:'managed/features/template-upload'}),e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 // Ordinary media, existing template reads and record synchronization must
 // remain usable during maintenance.
 await f.call({...upload,name:'ordinary-photo.png'});
 await f.call({action:'managed/file/read',fileId:'existing-template'});
 await f.call({action:'managed/records',collection:'school_settings',operation:'read'});
 await assert.rejects(f.call({action:global+'set',uploadEnabled:true,expectedRevision:0},'developer'),e=>e.status===409);
 await f.call({action:global+'set',uploadEnabled:true,expectedRevision:1},'developer');
 await f.call({action:'managed/features/template-upload'});
 await f.call({action:feature+'set',schoolId:A,enabled:false,expectedRevision:1},'developer');
 assert.equal((await f.call({action:'managed/features'})).customTemplates,false);
 await assert.rejects(f.call(upload),e=>e.code==='TEMPLATE_FEATURE_LOCKED');
 assert.equal([...f.docs.keys()].filter(k=>k.startsWith('platform_audit/')).length,4);
});
test('generic template manifest writes cannot publish new assets during maintenance or paid lock',async()=>{
 const manifest={version:1,approved:true,schoolId:A,kind:'receipt',templateId:'old',sourceHash:'old',fileId:'old-file'};
 const assets={receipt:{old:manifest}};
 const existing={schoolId:A,templateAssets:assets,templateAssetLatest:{receipt:'old'},receipt:'plain',_syncRevision:'r1'};
 const f=fixture(async(_,opt)=>{
  const envelope=JSON.parse(opt.body),body=JSON.parse(envelope.payload);
  const payload=body.operation==='read'?{pointRead:true,records:{document_templates:existing}}:
    {recordRevision:'r2'};
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:envelope.schoolId,syncProtocol:2,...payload})};
 });
 const write={action:'managed/records',collection:'school_settings',id:'document_templates',operation:'write',syncProtocol:2,
  operationId:'template-manifest-policy-test-01',expectedRecordRevision:'r1'};
 const added={receipt:{...assets.receipt,new:{...manifest,templateId:'new',fileId:'generic-upload'}}};
 const send=data=>f.call({...write,data});
 const patch=set=>({_syncFieldPatch:{version:1,set,remove:[],before:{}}});
 await assert.rejects(send({templateAssets:added}),e=>e.code==='TEMPLATE_FEATURE_LOCKED');
 await assert.rejects(send(patch({receipt:'imported:old'})),e=>e.code==='TEMPLATE_FEATURE_LOCKED');
 await f.call({action:'developer/managed/features/set',schoolId:A,enabled:true,expectedRevision:0},'developer');
 await f.call({action:'developer/managed/features/global/set',uploadEnabled:false,expectedRevision:0},'developer');
 await assert.rejects(send(patch({templateAssets:added})),e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 await assert.rejects(send({templateAssetLatest:{receipt:'new'}}),e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 await assert.rejects(send(patch({receipt:'imported:unknown'})),e=>e.code==='TEMPLATE_SELECTION_UNVERIFIED');
 await assert.rejects(f.call({action:'managed/records/batch',operations:[{...write,data:patch({templateAssets:added})}]}),
  e=>e.code==='TEMPLATE_UPLOAD_MAINTENANCE');
 await send({templateAssets:assets,templateAssetLatest:{receipt:'old'},receipt:'imported:old'});
 await send(patch({templateArchived_receipt_old:true}));
 await send(patch({receipt:'plain'}));
 const writes=f.sent.map(x=>JSON.parse(JSON.parse(x.opt.body).payload)).filter(x=>x.operation==='write');
 assert.equal(writes.length,3);
 await f.call({action:'developer/managed/features/global/set',uploadEnabled:true,expectedRevision:1},'developer');
 await send(patch({templateAssets:added}));
});
test('new school session routes to combined setup and contact restores on another PC',async()=>{
 const f=fixture();f.docs.get('platform_schools/'+A).registrationState='new';
 assert.equal((await f.call({action:'managed/session'})).registrationState,'new');
 const result=await f.call({action:'managed/profile',operation:'initialize',schoolName:'School A',principalName:'Principal A',schoolContactNo:'+91 9876543210'});
 assert.equal(result.profile.schoolContactNo,'+91 9876543210');
 assert.equal((await f.call({action:'managed/profile',operation:'read'},'A-new-pc')).profile.schoolContactNo,'+91 9876543210');
 assert.equal((await f.call({action:'managed/session'})).registrationState,'complete');
 await assert.rejects(f.call({action:'managed/profile',operation:'initialize',schoolName:'School A',principalName:'Principal A',schoolContactNo:'bad'}),e=>e.status===400);
});
test('only developer creates accounts; passwords never enter Firestore/dashboard',async()=>{const f=fixture(),b={action:'developer/managed/create',email:'new@school.example',schoolName:'New School'};await assert.rejects(f.call(b),e=>e.status===403);const r=await f.call(b,'developer');assert(r.passwordSetupLink);assert.equal(r.password,undefined);assert(!JSON.stringify([...f.docs.values()]).includes('password'));assert.equal(f.docs.get('school_memberships/new').schoolId,r.schoolId);assert.equal(f.docs.get('school_entitlements/'+r.schoolId).expiresAt,time+5*86400000);});
test('forged tenant/developer claims never override membership',async()=>{const f=fixture();await assert.rejects(f.call({action:'managed/session',schoolId:B}),e=>e.status===403);await assert.rejects(f.call({action:'developer/managed/monitor'},'forged'),e=>e.status===403);assert.equal((await f.call({action:'managed/session'},'forged')).schoolId,A);});
test('block, expiry, disable and membership revocation deny storage before forwarding',async()=>{for(const mode of ['block','expire','disable','membership']){const f=fixture(),e=f.docs.get('school_entitlements/'+A);if(mode==='block')e.blocked=true;if(mode==='expire')e.expiresAt=time;if(mode==='disable')e.active=false;if(mode==='membership')f.docs.get('school_memberships/A').active=false;await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'read'}));assert.equal(f.sent.length,0);}});
test('Drive forwarding binds server schoolId and signs payload',async()=>{const f=fixture();await f.call({action:'managed/records',collection:'students_directory',operation:'write',id:'student',data:{schoolId:B,name:'Own pupil'}});const b=JSON.parse(f.sent[0].opt.body);assert.equal(b.schoolId,A);assert.equal(JSON.parse(b.payload).data.schoolId,A);assert(!f.sent[0].url.includes(B));});
test('nested secrets/media, unsafe IDs and endpoints are rejected',async()=>{assert.throws(()=>clean({nested:{password:'secret'}}));assert.throws(()=>clean({photo:{pdfBase64:'AAAA'}}));for(const u of ['http://script.google.com/macros/s/abc/exec','https://evil.example/exec','https://script.google.com/macros/s/1234567890/exec?secret=a'])assert.throws(()=>scriptUrl(u));const f=fixture();await assert.rejects(f.call({action:'managed/records',collection:'platform_licenses',operation:'read'}));await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'write',id:'../foreign',data:{}}));});
test('school licence activation cannot use foreign key or revive revoked trial',async()=>{const f=fixture();const r=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true},'developer');await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'read'}));await assert.rejects(f.call({action:'managed/licence/activate',key:'VS-OTHER'}));await f.call({action:'managed/licence/activate',key:r.key});await f.call({action:'managed/records',collection:'students_directory',operation:'read'});await f.call({action:'developer/managed/revoke',schoolId:A},'developer');await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'read'}));});
test('AES-GCM secret encryption fails with wrong or missing server key',()=>{const e=protect(secret,key);assert.equal(unprotect(e,key),secret);assert.throws(()=>unprotect(e,'e'.repeat(64)));assert.throws(()=>protect(secret,''));assert(!JSON.stringify(e).includes(secret));});
test('storage replacement requires explicit permission',async()=>{const f=fixture();await assert.rejects(f.call({action:'developer/managed/storage',schoolId:A,scriptUrl:'https://script.google.com/macros/s/'+B+'/exec',secret,replace:false},'developer'));assert(f.docs.get('school_storage_private/'+A).url.includes(A));});
test('GS signed request rejects foreign school, tampering, stale request and replay',()=>{const props=new Map([['VS_MANAGED_SCHOOL_ID',A],['VS_MANAGED_SECRET',secret]]);const p={getProperty:k=>props.get(k),setProperty:(k,v)=>props.set(k,v),getProperties:()=>Object.fromEntries(props),deleteProperty:k=>props.delete(k)};const c=vm.createContext({Date,JSON,Number,String,Object,Error,PropertiesService:{getScriptProperties:()=>p},Utilities:{Charset:{UTF_8:'UTF-8'},computeHmacSha256Signature:(s,k)=>[...crypto.createHmac('sha256',k).update(s).digest()]},LockService:{getScriptLock:()=>({waitLock(){},releaseLock(){}})}});vm.runInContext(fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8'),c);const b={schoolId:A,timestamp:Date.now(),nonce:'a'.repeat(48),payload:JSON.stringify({action:'managed_health'})};b.signature=crypto.createHmac('sha256',secret).update(A+'\n'+b.timestamp+'\n'+b.nonce+'\n'+b.payload).digest('hex');const req=x=>({postData:{contents:JSON.stringify(x)}});assert.throws(()=>c.VS_managedVerify(req({...b,schoolId:B})));assert.throws(()=>c.VS_managedVerify(req({...b,payload:'{}'})));assert.throws(()=>c.VS_managedVerify(req({...b,timestamp:1})));assert.equal(c.VS_managedVerify(req(b)).action,'managed_health');assert.throws(()=>c.VS_managedVerify(req(b)));});
test('GS private file ancestry refuses another school root even with a valid file ID',()=>{const own={getId:()=>A,getDescription:()=> 'VIDYA_MANAGED_SCHOOL:'+A},foreign={getId:()=>B,getParents:()=>({hasNext:()=>false})};const files={own:{getParents:()=>({hasNext:()=>true,next:()=>own})},foreign:{getParents:()=>{let n=0;return {hasNext:()=>n++===0,next:()=>foreign}}}};const c=vm.createContext({PropertiesService:{getScriptProperties:()=>({getProperty:k=>k==='VS_MANAGED_SCHOOL_ID'?A:'root'})},DriveApp:{getFolderById:()=>own,getFileById:id=>files[id]},Error});vm.runInContext(fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8'),c);assert.equal(c.VS_managedFile('own'),files.own);assert.throws(()=>c.VS_managedFile('foreign'),/Foreign school/);});

test('concurrent block or licence rotation cannot be overwritten by activation',async()=>{for(const change of ['block','rotate']){const f=fixture();const issued=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true},'developer');const transaction=f.db.runTransaction;f.db.runTransaction=async fn=>{const e=f.docs.get('school_entitlements/'+A);if(change==='block')e.blocked=true;else e.licenseHash='replacement';return transaction(fn);};await assert.rejects(f.call({action:'managed/licence/activate',key:issued.key}),e=>e.status===403);const e=f.docs.get('school_entitlements/'+A);assert.equal(e.activated,false);if(change==='block')assert.equal(e.blocked,true);else assert.equal(e.licenseHash,'replacement');}});

test('developer sets initial password only in Firebase Auth; response and Firestore never expose it',async()=>{
 const f=fixture(),password='Initial-School-Password-2026';
 const r=await f.call({action:'developer/managed/create',email:'new@school.example',schoolName:'New School',password},'developer');
 assert.equal(f.users.get('new').password,password);assert.equal(r.password,undefined);assert.equal(r.passwordSetupLink,undefined);
 assert(!JSON.stringify([...f.docs.values()]).includes(password));
 await assert.rejects(f.call({action:'developer/managed/create',email:'bad@school.example',schoolName:'Bad',password:'short'},'developer'),e=>e.status===400);
});
test('delete archives and disables only the selected account and retains school Drive and data',async()=>{
 const f=fixture();f.docs.set('schools/'+A,{schoolName:'School A'});const storage=f.docs.get('school_storage_private/'+A);
 await f.call({action:'developer/managed/delete',schoolId:A},'developer');
 assert.equal(f.users.get('A').disabled,true);assert.equal(f.docs.get('school_memberships/A').active,false);assert.equal(f.docs.get('platform_schools/'+A).deletedAt,time);
 assert.equal(f.docs.get('school_storage_private/'+A),storage);assert(f.docs.has('schools/'+A));assert.equal(f.docs.get('school_memberships/B').active,true);
 await assert.rejects(f.call({action:'managed/session'}),e=>e.status===401||e.status===403);
});
test('mobile cannot access Drive when school is blocked, trial expires, or licence is revoked',async()=>{
 for(const mode of ['blocked','expiry','revoked']){const f=fixture();f.docs.get('platform_schools/'+A).lastSeenAt=0;
 const e=f.docs.get('school_entitlements/'+A);if(mode==='blocked')e.blocked=true;if(mode==='expiry')e.expiresAt=time;if(mode==='revoked'){e.status='licensed';e.activated=true;e.licenseHash='revoked';}
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_dashboard',sessionToken:'test'}}));assert.equal(f.sent.length,0);}
});
test('student forwarding signs the selected school and never renews Windows presence',async()=>{
 const f=fixture();f.docs.get('platform_schools/'+A).lastSeenAt=time-1000;
 await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_heartbeat',schoolId:B,sessionToken:'test'}});
 const envelope=JSON.parse(f.sent[0].opt.body),payload=JSON.parse(envelope.payload);assert.equal(envelope.schoolId,A);assert.equal(payload.lease.schoolId,A);assert.equal(f.docs.get('platform_schools/'+A).lastSeenAt,time-1000);
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{action:'managed_records'}}),e=>e.status===400);
});
test('disconnect sets only the authenticated school offline and cannot target another school',async()=>{
 const f=fixture();f.docs.get('platform_schools/'+A).lastSeenAt=time;f.docs.get('platform_schools/'+B).lastSeenAt=time;
 await assert.rejects(f.call({action:'managed/disconnect',schoolId:B}),e=>e.status===403);await f.call({action:'managed/disconnect'});
 assert.equal(f.docs.get('platform_schools/'+A).lastSeenAt,0);assert.equal(f.docs.get('platform_schools/'+B).lastSeenAt,time);
});

test('same Firebase account on a new PC retains activated licence, expiry and Drive binding; other school is denied',async()=>{
 const f=fixture(),issued=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true},'developer');
 await f.call({action:'managed/licence/activate',key:issued.key});const original=await f.call({action:'managed/session'});
 await f.call({action:'managed/disconnect'});const fresh=await f.call({action:'managed/session'},'A-new-pc');
 for(const field of ['schoolId','uid','activated','expiresAt','status','allowed','scriptUrl'])assert.equal(fresh[field],original[field]);
 assert.equal(fresh.activated,true);assert.equal(fresh.status,'licensed');
 await f.call({action:'managed/records',collection:'students_directory',operation:'read'},'A-new-pc');assert(f.sent[0].url.includes(A));
 await assert.rejects(f.call({action:'managed/licence/activate',key:issued.key},'B'),e=>e.status===403);
 await assert.rejects(f.call({action:'managed/session',schoolId:B},'A-new-pc'),e=>e.status===403);
});
test('new PC never restarts the school account trial',async()=>{
 const f=fixture(),before={...f.docs.get('school_entitlements/'+A)};
 const fresh=await f.call({action:'managed/session'},'A-new-pc');assert.equal(fresh.expiresAt,before.expiresAt);
 assert.deepEqual(f.docs.get('school_entitlements/'+A),before);
 f.docs.get('school_entitlements/'+A).expiresAt=time;assert.equal((await f.call({action:'managed/session'},'A-new-pc')).allowed,false);
});

function existingGoogle(f){
 const account={uid:'google-user',email:'existing@school.example',disabled:false,providerData:[{providerId:'google.com'}],customClaims:{}};
 f.auth.createUser=async()=>{const e=new Error('duplicate');e.code='auth/email-already-exists';throw e;};f.auth.getUserByEmail=async()=>account;return account;
}
const linkBody={action:'developer/managed/create',email:'existing@school.example',schoolName:'Existing School',password:'Secure-School-Password-2026',linkExistingGoogle:true};
test('developer links an unassigned Google login using the same UID; credentials never enter school records',async()=>{
 const f=fixture(),account=existingGoogle(f);f.docs.set('users/'+account.uid,{name:'Retained profile'});
 const r=await f.call(linkBody,'developer');assert.equal(f.docs.get('school_memberships/'+account.uid).schoolId,r.schoolId);
 assert.equal(f.docs.get('platform_schools/'+r.schoolId).authUid,account.uid);assert.equal(f.docs.get('users/'+account.uid).name,'Retained profile');
 assert.equal(f.users.get(account.uid).password,linkBody.password);assert(!JSON.stringify([...f.docs.values()]).includes(linkBody.password));
});
test('existing Google account conversion requires explicit developer selection',async()=>{
 const f=fixture();existingGoogle(f);await assert.rejects(f.call({...linkBody,linkExistingGoogle:false},'developer'),e=>e.code==='auth/email-already-exists');assert(!f.docs.has('school_memberships/google-user'));
 await assert.rejects(f.call(linkBody,'A'),e=>e.status===403);
});
test('linking never steals another school, disabled account, developer, student or legacy school owner',async()=>{
 for(const mode of ['membership','disabled','developer','student','owner','password-only']){
 const f=fixture(),a=existingGoogle(f);if(mode==='membership')f.docs.set('school_memberships/'+a.uid,{schoolId:B});
 if(mode==='disabled')a.disabled=true;if(mode==='developer')a.customClaims={developer:true};
 if(mode==='student')f.docs.set('users/'+a.uid,{role:'student'});if(mode==='owner')f.docs.set('schools/legacy',{ownerUid:a.uid});
 if(mode==='password-only')a.providerData=[{providerId:'password'}];
 await assert.rejects(f.call(linkBody,'developer'),e=>e.status===409);assert(!f.users.has(a.uid));
 }
});
test('a metadata write failure never deletes the existing Google account',async()=>{
 const f=fixture();existingGoogle(f);let deleted=false;f.auth.deleteUser=async()=>{deleted=true;};f.db.batch=()=>({create(){},commit:async()=>{throw Error('write failed');}});
 await assert.rejects(f.call(linkBody,'developer'));assert.equal(deleted,false);
});

test('URL-only storage pairing authorizes a single-use server ticket and keeps secrets off Windows',async()=>{
 let ticket;
 const f=fixture(async(url,opt,authorize)=>{
  const b=JSON.parse(opt.body);
  if(b.action==='managed_connect'){
   ticket=b.ticket;assert.equal(opt.headers.Authorization,undefined);assert(!opt.body.includes('Bearer'));
   assert.equal((await authorize({action:'managed/storage/authorize',schoolId:A,ticket})).schoolId,A);
   await assert.rejects(authorize({action:'managed/storage/authorize',schoolId:A,ticket}),e=>e.status===403);
   return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true,connectionSecret:secret})};
  }
  assert.equal(b.signature,crypto.createHmac('sha256',secret).update(A+'\n'+b.timestamp+'\n'+b.nonce+'\n'+b.payload).digest('hex'));
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true})};
 });
 f.docs.delete('school_storage_private/'+A);
 const result=await f.call({action:'managed/storage/connect',scriptUrl:'https://script.google.com/macros/s/SchoolADeployment/exec'});
 assert.equal(result.storageReady,true);assert(!JSON.stringify(result).includes(secret));assert(!JSON.stringify(result).includes(ticket));
 assert.equal(unprotect(f.docs.get('school_storage_private/'+A).secret,key),secret);
 assert(f.docs.get('school_storage_private/'+B).url.includes(B));
 await assert.rejects(f.call({action:'managed/storage/authorize',schoolId:A,ticket}),e=>e.status===403);
});
test('first pairing accepts unchanged empty readiness metadata but retains concurrent or existing bindings',async()=>{
 for(const mode of ['empty','concurrent','unready-identity']){
  const f=fixture(async(url,opt,authorize)=>{
   const b=JSON.parse(opt.body);
   if(b.action==='managed_connect')await authorize({action:'managed/storage/authorize',schoolId:A,ticket:b.ticket});
   else if(mode==='concurrent')f.docs.set('school_storage_private/'+A,{url:'https://script.google.com/macros/s/ConcurrentDeployment/exec',secret:'preserved',ready:true});
   return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true,connectionSecret:secret})};
  });
  f.docs.set('school_storage_private/'+A,{ready:false,diagnosticEvidence:'preserve',...(mode==='unready-identity'?{url:'https://script.google.com/macros/s/OriginalDeployment/exec',secret:'original'}:{})});
  const foreign=structuredClone(f.docs.get('school_storage_private/'+B));
  const request={action:'managed/storage/connect',scriptUrl:'https://script.google.com/macros/s/SchoolADeployment/exec'};
  if(mode==='empty'){
   assert.equal((await f.call(request)).storageReady,true);
   assert.equal(f.docs.get('school_storage_private/'+A).diagnosticEvidence,'preserve');
   assert.equal(unprotect(f.docs.get('school_storage_private/'+A).secret,key),secret);
  }else{
   await assert.rejects(f.call(request),e=>e.status===409);
   assert.equal(f.docs.get('school_storage_private/'+A).secret,mode==='concurrent'?'preserved':'original');
  }
  assert.deepEqual(f.docs.get('school_storage_private/'+B),foreign);
 }
});
test('URL-only pairing rejects foreign script identity, unused tickets, blocked access and replacement',async()=>{
 for(const mode of ['foreign','unused','blocked','replacement','foreign-request']){
  const f=fixture(async(url,opt,authorize)=>{
   const b=JSON.parse(opt.body);
   if(mode!=='unused')await authorize({action:'managed/storage/authorize',schoolId:A,ticket:b.ticket});
   if(mode==='blocked')f.docs.get('school_entitlements/'+A).blocked=true;
   return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:mode==='foreign'?B:A,storageReady:true,connectionSecret:secret})};
  });
  if(!['replacement','foreign-request'].includes(mode))f.docs.delete('school_storage_private/'+A);
  await assert.rejects(f.call({action:'managed/storage/connect',schoolId:mode==='foreign-request'?B:A,scriptUrl:'https://script.google.com/macros/s/AnotherDeployment/exec'}));
  if(mode==='replacement')assert(f.docs.get('school_storage_private/'+A).url.includes(A));
  else if(mode!=='foreign-request')assert(!f.docs.has('school_storage_private/'+A));
  assert(f.docs.get('school_storage_private/'+B).url.includes(B));
 }
});
test('GS connection exposes no secret before fixed-school and central ticket verification',()=>{
 let called=0;const props=new Map([['VS_MANAGED_SCHOOL_ID',A],['VS_MANAGED_ROOT_ID','root'],['VS_MANAGED_SECRET',secret]]);
 const c=vm.createContext({JSON,String,Error,PropertiesService:{getScriptProperties:()=>({getProperty:k=>props.get(k)})},DriveApp:{getFolderById:()=>({getDescription:()=> 'VIDYA_MANAGED_SCHOOL:'+A})},UrlFetchApp:{fetch:(url,opt)=>{called++;assert.equal(url,'https://saarthi-oauth-staging.onrender.com/school-cloud');assert.equal(JSON.parse(opt.payload).schoolId,A);return {getResponseCode:()=>403,getContentText:()=>JSON.stringify({success:false})};}}});
 vm.runInContext(fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8'),c);
 assert.throws(()=>c.VS_managedConnect({schoolId:B,ticket:'a'.repeat(64)}));assert.equal(called,0);
 assert.throws(()=>c.VS_managedConnect({schoolId:A,ticket:'a'.repeat(64)}),/ticket rejected/);assert.equal(called,1);
});
test('no-argument GS preparation preserves existing root and secret and refuses rebinding',()=>{
 const props=new Map([['VS_MANAGED_SCHOOL_ID',A],['VS_MANAGED_ROOT_ID','existing-root'],['VS_MANAGED_SECRET',secret]]);
 let created=0;
 const c=vm.createContext({JSON,String,Error,PropertiesService:{getScriptProperties:()=>({getProperty:k=>props.get(k),setProperty:(k,v)=>props.set(k,v)})},DriveApp:{createFolder:()=>{created++;throw Error('Unexpected new root');},getFolderById:id=>{assert.equal(id,'existing-root');return {getDescription:()=> 'VIDYA_MANAGED_SCHOOL:'+A};}}});
 const source=fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8');
 vm.runInContext(source,c);
 const out=c.VS_prepareSchoolStorage();assert.equal(out.schoolId,A);assert.equal(out.storageReady,true);assert.equal(out.connectionSecret,undefined);assert.equal(created,0);assert.equal(props.get('VS_MANAGED_SECRET'),secret);
 const foreign=vm.createContext({JSON,String,Error,PropertiesService:c.PropertiesService,DriveApp:c.DriveApp});vm.runInContext(source.replace("const VS_SETUP_SCHOOL_ID = '';",`const VS_SETUP_SCHOOL_ID = '${B}';`),foreign);
 assert.throws(()=>foreign.VS_prepareSchoolStorage(),/rebinding/);assert.equal(created,0);
});
test('fresh GS preparation requires explicit school ID and new-storage consent',()=>{
 const c=vm.createContext({JSON,String,Error,PropertiesService:{getScriptProperties:()=>({getProperty:()=>null})}});
 vm.runInContext(fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8'),c);
 assert.throws(()=>c.VS_prepareSchoolStorage(),/Set VS_SETUP_SCHOOL_ID/);
});
test('new GS storage creates one marked root only after explicit operator consent',()=>{
 const source=fs.readFileSync('../school-backend/managed/SaarthiManagedAdapter.gs','utf8').replace("const VS_SETUP_SCHOOL_ID = '';",`const VS_SETUP_SCHOOL_ID = '${A}';`);
 const props=new Map();let created=0,description='';const root={getId:()=> 'new-root',setDescription:d=>description=d,getDescription:()=>description};
 const environment=()=>({JSON,String,Error,Utilities:{getUuid:()=> '01234567-89ab-cdef-0123-456789abcdef'},PropertiesService:{getScriptProperties:()=>({getProperty:k=>props.get(k),setProperty:(k,v)=>props.set(k,v)})},DriveApp:{createFolder:()=>{created++;return root;},getFolderById:()=>root}});
 const noConsent=vm.createContext(environment());vm.runInContext(source,noConsent);assert.throws(()=>noConsent.VS_prepareSchoolStorage(),/NEW storage connection/);assert.equal(created,0);
 const consent=vm.createContext(environment());vm.runInContext(source.replace('const VS_SETUP_CREATE_NEW_STORAGE = false;','const VS_SETUP_CREATE_NEW_STORAGE = true;'),consent);const result=consent.VS_prepareSchoolStorage();assert.equal(result.schoolId,A);assert.equal(result.connectionSecret,undefined);assert.equal(description,'VIDYA_MANAGED_SCHOOL:'+A);assert.equal(created,1);
 consent.VS_prepareSchoolStorage();assert.equal(created,1);assert.equal(props.get('VS_MANAGED_ROOT_ID'),'new-root');
});

test('new school is explicitly unregistered; reinstall restores lightweight enrollment without Drive',async()=>{
 const f=fixture();f.docs.delete('school_storage_private/'+A);f.docs.get('platform_schools/'+A).registrationState='new';
 const entitlement={...f.docs.get('school_entitlements/'+A)};
 assert.equal((await f.call({action:'managed/profile',operation:'read'})).registrationState,'new');
 const saved=await f.call({action:'managed/profile',operation:'initialize',schoolName:'School A',principalName:'Principal A',password:'must-not-be-stored',logoUrl:'data:image/png;base64,abc'});
 assert.equal(saved.storageReady,false);assert.equal(saved.registrationState,'complete');
 const fresh=await f.call({action:'managed/profile',operation:'read'},'A-new-pc');assert.deepEqual(fresh.profile,saved.profile);
 assert.deepEqual(f.docs.get('school_entitlements/'+A),entitlement);assert.equal(f.sent.length,0);
 const data=f.docs.get('school_registration_profiles/'+A);assert.deepEqual(Object.keys(data).sort(),['completedAt','principalName','schoolId','schoolName']);
});
test('registration initialization is create-only and cannot reset an existing school',async()=>{
 const f=fixture();await f.call({action:'managed/profile',operation:'initialize',schoolName:'Original',principalName:'Original principal'});
 const before={...f.docs.get('school_registration_profiles/'+A)};
 const r=await f.call({action:'managed/profile',operation:'initialize',schoolName:'Replacement',principalName:'Replacement principal'},'A-new-pc');
 assert.equal(r.profile.schoolName,'Original');assert.deepEqual(f.docs.get('school_registration_profiles/'+A),before);
});
test('legacy unknown enrollment is never silently classified as a new school',async()=>{
 const f=fixture();for(const storage of [true,false]){
 if(!storage)f.docs.delete('school_storage_private/'+A);
 const result=await f.call({action:'managed/profile',operation:'read'},'A-new-pc');assert.equal(result.registrationState,'unknown');assert.equal(result.profile,null);
 }
});
test('registration read/write rejects foreign mapping, blocked school, expired trial, unactivated or revoked licence and invalid login',async()=>{
 for(const mode of ['foreign','blocked','expired','unactivated','revoked','wrong-login'])for(const operation of ['read','initialize']){
 const f=fixture();let token='A';const body={action:'managed/profile',operation,schoolName:'School A',principalName:'Principal A'};
 const e=f.docs.get('school_entitlements/'+A);
 if(mode==='foreign')body.schoolId=B;if(mode==='blocked')e.blocked=true;if(mode==='expired')e.expiresAt=time;
 if(['unactivated','revoked'].includes(mode)){e.status='licensed';e.activated=mode==='revoked';e.licenseHash='missing';}
 if(mode==='wrong-login')token='bad-password-token';
 await assert.rejects(f.call(body,token));assert(!f.docs.has('school_registration_profiles/'+A));assert(!f.docs.has('school_registration_profiles/'+B));assert.equal(f.sent.length,0);
 }
});
test('active paid licence restores registration without reactivation and tenant B sees only B',async()=>{
 const f=fixture();const issued=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true},'developer');await f.call({action:'managed/licence/activate',key:issued.key});
 await f.call({action:'managed/profile',operation:'initialize',schoolName:'School A',principalName:'Principal A'});
 const before={...f.docs.get('school_entitlements/'+A)};
 assert.equal((await f.call({action:'managed/profile',operation:'read'},'A-new-pc')).profile.schoolId,A);
 assert.equal((await f.call({action:'managed/profile',operation:'read'},'B')).profile,null);
 assert.deepEqual(f.docs.get('school_entitlements/'+A),before);
});
test('a concurrent block cannot be overwritten by registration initialization',async()=>{
 const f=fixture(),transaction=f.db.runTransaction;f.db.runTransaction=async fn=>{f.docs.get('school_entitlements/'+A).blocked=true;return transaction(fn);};
 await assert.rejects(f.call({action:'managed/profile',operation:'initialize',schoolName:'School A',principalName:'Principal A'}),e=>e.status===403);
 assert(!f.docs.has('school_registration_profiles/'+A));
});
test('legacy developer account recovery uses matching authoritative ownership and preserves all data',async()=>{
 for(const storage of [true,false]){
 const f=fixture();if(!storage)f.docs.delete('school_storage_private/'+A);
 Object.assign(f.docs.get('platform_schools/'+A),{schoolId:A,name:'Original School'});
 f.docs.set('schools/'+A,{schoolId:A,ownerUid:'A',schoolName:'Original School'});
 const before=JSON.stringify([...f.docs]);
 const result=await f.call({action:'managed/profile',operation:'read'},'A-new-pc');
 assert.equal(result.registrationState,'recovery');assert.deepEqual(result.profile,{schoolId:A,schoolName:'Original School',principalName:''});
 assert.equal(JSON.stringify([...f.docs]),before);assert.equal(f.sent.length,0);
 const foreign=await f.call({action:'managed/profile',operation:'read'},'B');assert.equal(foreign.profile,null);
 }
});
test('recovery refuses inconsistent account ownership and retains explicit new-school setup',async()=>{
 for(const mode of ['owner','schoolId','name','new','blocked','expired','wrong']){
 const f=fixture();const account=f.docs.get('platform_schools/'+A);
 Object.assign(account,{schoolId:A,name:'Original School'});f.docs.set('schools/'+A,{schoolId:A,ownerUid:'A',schoolName:'Original School'});
 if(mode==='owner')f.docs.get('schools/'+A).ownerUid='B';
 if(mode==='schoolId')account.schoolId=B;if(mode==='name')f.docs.get('schools/'+A).schoolName='Other';
 if(mode==='new')account.registrationState='new';
 if(mode==='blocked')f.docs.get('school_entitlements/'+A).blocked=true;
 if(mode==='expired')f.docs.get('school_entitlements/'+A).expiresAt=time;
 if(['blocked','expired','wrong'].includes(mode))await assert.rejects(f.call({action:'managed/profile',operation:'read'},mode==='wrong'?'bad':'A'));
 else{const result=await f.call({action:'managed/profile',operation:'read'});assert.equal(result.registrationState,mode==='new'?'new':'unknown');assert.equal(result.profile,null);}
 assert(!f.docs.has('school_registration_profiles/'+A));
 }
});

test('managed QR returns safe actionable errors and hides arbitrary or foreign-script failures',async()=>{
 const safe='This QR is invalid or has not synced to this school. Ask the school to sync or regenerate the ID card.';
 for(const [schoolId,message,status] of [[A,safe,403],[A,'Secret internal folder ID and password',502],[B,safe,502]]){
  const f=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId,message})}));
  f.docs.get('platform_schools/'+A).lastSeenAt=time;
  await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_login',role:'teacher',personId:'own',linkToken:'x'.repeat(48)}}),e=>e.status===status && (status===403?e.message===safe:!e.message.includes('Secret')));
 }
});
test('school storage change requires exact old connection and preserves both schools previous data',async()=>{
 const f=fixture(async(url,opt,authorize)=>{
  const b=JSON.parse(opt.body);
  if(b.action==='managed_connect')await authorize({action:'managed/storage/authorize',schoolId:A,ticket:b.ticket});
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true,connectionSecret:secret,googleEmail:'school-a@gmail.com'})};
 });
 const old=f.docs.get('school_storage_private/'+A),foreign=f.docs.get('school_storage_private/'+B);
 const request={action:'managed/storage/connect',scriptUrl:'https://script.google.com/macros/s/NewOwnDeployment/exec',replace:true};
 await assert.rejects(f.call({...request,expectedScriptUrl:'https://script.google.com/macros/s/WrongDeployment/exec'}),e=>e.status===409);
 const result=await f.call({...request,expectedScriptUrl:old.url});
 assert.equal(result.googleEmail,'school-a@gmail.com');
 assert.equal(f.docs.get('school_storage_private/'+A).previousConnections[0].url,old.url);
 assert.equal(f.docs.get('school_storage_private/'+A).previousConnections[0].secret,old.secret);
 assert.deepEqual(f.docs.get('school_storage_private/'+B),foreign);
});

test('bounded presence renewals avoid account/Firestore reads and cannot access school data',async()=>{
 const f=fixture();const session=await f.call({action:'managed/session'});assert.equal(typeof session.presenceToken,'string');
 let reads=0,authReads=0;const doc=f.db.doc;f.db.doc=p=>{const r=doc(p);const get=r.get;r.get=async()=>{reads++;return get();};return r;};
 const verify=f.auth.verifyIdToken;f.auth.verifyIdToken=async t=>{authReads++;return verify(t);};
 const result=await f.call({action:'managed/presence',schoolId:A,presenceToken:session.presenceToken},'invalid-bearer');
 assert.equal(result.schoolId,A);assert.equal(reads,0);assert.equal(authReads,0);assert.equal(f.docs.get('platform_schools/'+A).lastSeenAt,time);
 await assert.rejects(f.call({action:'managed/presence',schoolId:B,presenceToken:session.presenceToken}),e=>e.status===403);
 await assert.rejects(f.call({action:'managed/presence',presenceToken:session.presenceToken+'x'}),e=>e.status===401);
 await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'read',presenceToken:session.presenceToken},'invalid-bearer'),e=>e.status===401);
});
test('broker forwards version CAS, operation identity and known collection revision only for authenticated school',async()=>{
 const f=fixture();await f.call({action:'managed/records',collection:'school_notices',operation:'write',id:'n',syncProtocol:2,
  operationId:'operation-0000000000000001',expectedRecordRevision:'server-1',data:{title:'Own'}});
 const payload=JSON.parse(JSON.parse(f.sent[0].opt.body).payload);assert.equal(payload.operationId,'operation-0000000000000001');assert.equal(payload.expectedRecordRevision,'server-1');assert.equal(payload.data.schoolId,A);
 await f.call({action:'managed/records',collection:'school_notices',operation:'read',syncProtocol:2,knownRevision:'collection-1'});
 assert.equal(JSON.parse(JSON.parse(f.sent[1].opt.body).payload).knownRevision,'collection-1');
});


test('coalesced mobile school/storage policy uses three Firebase reads for 100 refreshes; block invalidates it',async()=>{
 const f=fixture();f.docs.get('platform_schools/'+A).lastSeenAt=time;
 let reads=0;const doc=f.db.doc;f.db.doc=p=>{const r=doc(p),get=r.get;r.get=async()=>{reads++;return get();};return r;};
 for(let i=0;i<100;i++)await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_dashboard',sessionToken:'same'}});
 assert.equal(reads,3);assert.equal(f.sent.length,100);
 await f.call({action:'developer/managed/block',schoolId:A,blocked:true},'developer');
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_dashboard',sessionToken:'same'}}),e=>e.status===403);
});
for(const attendanceCollection of ['attendance_outbox','attendance_test_outbox']) {
test('verified attendance permit and final ACK use '+attendanceCollection+'; tampering/GPS/foreign school denied',async()=>{
 const rows=new Map(),store={create:async(id,row)=>{if(rows.has(id))return false;rows.set(id,{...row});return true;},pending:async n=>[...rows.values()].filter(r=>r.state==='pending').slice(0,n),claim:async(id,claim)=>{rows.get(id).claim=claim;return true;},finish:async(id,claim,v)=>{assert.equal(rows.get(id).claim,claim);Object.assign(rows.get(id),v);}};
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(time));
 const f=fixture(async(url,opt)=>{
  const envelope=JSON.parse(opt.body),payload=JSON.parse(envelope.payload);
  const result=payload.action==='managed_attendance_batch'?{acknowledgements:payload.operations.map(i=>({operationId:i.operationId,success:true}))}:
   {projectId:A,attendancePolicy:{role:'teacher',personId:'stable-pupil',documentId:'pupil',qrHash:crypto.createHash('sha256').update('teacher/pupil/'+'x'.repeat(48)).digest('hex'),day,open:true,latitude:24,longitude:92,radiusMeters:200}};
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,...result})};
 },{attendanceStore:store,attendanceCollection});
 f.docs.get('platform_schools/'+A).lastSeenAt=0; // PC off: backend worker must still deliver.
 const session='s'.repeat(64),verified=await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_dashboard',sessionToken:session}});
 const request={action:'mobile_mark_attendance',sessionToken:session,attendancePermit:verified.attendancePermit,role:'teacher',personId:'pupil',linkToken:'x'.repeat(48),latitude:24,longitude:92,accuracy:3,mode:'entry',clientCapturedAt:time-5000};
 const first=await f.call({action:'managed/mobile',schoolId:A,request});assert.equal(first.accepted,true);assert.equal(f.sent.length,1);assert.equal(rows.size,1);
 assert(!JSON.stringify([...rows.values()]).includes(session));assert(!JSON.stringify([...rows.values()]).includes('x'.repeat(48)));
 const duplicate=await f.call({action:'managed/mobile',schoolId:A,request});assert.equal(duplicate.duplicate,true);assert.equal(rows.size,1);
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,latitude:25}}),e=>e.status===400&&e.code==='ATTENDANCE_OUTSIDE_SCHOOL');
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,accuracy:201}}),e=>e.status===400&&e.code==='ATTENDANCE_LOCATION_ACCURACY');
 assert.equal(rows.size,1);
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,attendancePermit:request.attendancePermit+'x'}}),e=>e.status===401);
 f.docs.get('platform_schools/'+B).lastSeenAt=time;
 await assert.rejects(f.call({action:'managed/mobile',schoolId:B,request}),e=>e.status===409);
 await f.handle.drainAttendance();assert.equal([...rows.values()][0].state,'completed');assert.equal(f.sent.length,2);
 const row=[...rows.values()][0];f.docs.set(attendanceCollection+'/'+row.operationId,row);
 if(attendanceCollection==='attendance_test_outbox')f.docs.set('attendance_outbox/'+row.operationId,{schoolId:B,state:'pending'});
 const delivered=JSON.parse(JSON.parse(f.sent[1].opt.body).payload).operations[0].request;
 assert.equal(delivered.clientCapturedAt,time-5000);assert.equal(delivered.submittedAt,time);
 const status=await f.call({action:'managed/mobile',schoolId:A,request:{...request,action:'mobile_attendance_status',operationIds:[row.operationId]}});
 assert.equal(status.syncProtocol,2);assert.equal(status.operations[0].state,'completed');
 const adminStatus=await f.call({action:'managed/attendance/status',operationIds:[row.operationId]});assert.equal(adminStatus.operations[0].state,'completed');
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,clientCapturedAt:time+300000}}),e=>e.status===409&&e.code==='ATTENDANCE_CAPTURE_REVIEW');
 const original=row.payload;row.payload=protect(JSON.stringify({...request,personId:'another-pupil'}),key);
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,action:'mobile_attendance_status',operationIds:[row.operationId]}}),e=>e.status===403);
 row.payload=original;row.schoolId=B;
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{...request,action:'mobile_attendance_status',operationIds:[row.operationId]}}),e=>e.status===403);

});
}


test('verified attendance ACK completes while optional school-scoped FCM delivery stalls',async()=>{
 const op='a'.repeat(64),rows=new Map();
 rows.set(op,{operationId:op,schoolId:A,state:'pending',attempts:0,nextAttemptAt:0,createdAt:time,
  payload:protect(JSON.stringify({role:'student',personId:'pupil',mode:'entry',latitude:24,longitude:92}),key)});
 const store={
  pending:async()=>[...rows.values()].filter(x=>x.state==='pending'),
  claim:async(id,claim)=>{rows.get(id).claim=claim;return true;},
  finish:async(id,claim,values)=>{assert.equal(rows.get(id).claim,claim);Object.assign(rows.get(id),values);}
 };
 let releasePush;const blockedPush=new Promise(resolve=>releasePush=resolve);
 let pushed=false;
 const f=fixture(async(_,opt)=>{
  const envelope=JSON.parse(opt.body),payload=JSON.parse(envelope.payload);
  assert.equal(payload.action,'managed_attendance_batch');
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,
   acknowledgements:payload.operations.map(x=>({operationId:x.operationId,success:true}))})};
 },{attendanceStore:store,messaging:{sendEachForMulticast:async()=>{
  pushed=true;await blockedPush;return {responses:[]};
 }}});
 f.docs.set('managed_notification_devices/safe-fixture',{schoolId:A,personId:'pupil',role:'student',
  deviceHash:'safe-fixture',token:protect('f'.repeat(40),key),expiresAt:time+60000});
 let draining;
 try{
  draining=f.handle.drainAttendance();
  const finished=await Promise.race([draining.then(()=>true),new Promise(resolve=>setTimeout(()=>resolve(false),500))]);
  assert.equal(finished,true,'FCM network must not gate final durable queue ACK');
  assert.equal(rows.get(op).state,'completed');
  assert.equal(f.handle.attendanceMetrics.completed,1);
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(pushed,true,'a verified provider write still notifies the same school');
 }finally{releasePush();if(draining)await draining;}
});

test('broker forwards only allowlisted Script diagnostic codes and never raw failure details',async()=>{
 for(const [code,expected] of [['SCRIPT_WORKBOOK_IDENTITY_MISMATCH','SCRIPT_WORKBOOK_IDENTITY_MISMATCH'],['SCRIPT_DOCUMENT_REVISION_CONFLICT','SCRIPT_DOCUMENT_REVISION_CONFLICT'],['SCRIPT_PERMISSION_DENIED','SCRIPT_PERMISSION_DENIED'],['SCRIPT_TYPE_ERROR','SCRIPT_TYPE_ERROR'],['secret-root-token','SCRIPT_OPERATION_FAILED']]) {
  const f=fixture(async(_,opt)=>({ok:true,status:200,text:async()=>JSON.stringify({schoolId:JSON.parse(opt.body).schoolId,success:false,message:'private exception secret-root-token',code})}));
  await assert.rejects(f.call({action:'managed/records',collection:'students_directory',operation:'read'}),error=>error.status===(code==='SCRIPT_DOCUMENT_REVISION_CONFLICT'?409:502)&&error.code===expected&&!error.message.includes('secret-root-token'));
 }
});


test('cloud mobile access remains available with PC offline while signed tenant/session authorization stays enforced',async()=>{
 for(const seen of [undefined,0,time-86400000]) {
  const f=fixture();f.docs.get('platform_schools/'+A).lastSeenAt=seen;
  for(const action of ['mobile_login','mobile_dashboard','mobile_notice','mobile_document','mobile_asset','mobile_refresh']) {
   await f.call({action:'managed/mobile',schoolId:A,request:{action,sessionToken:'existing',documentId:'own'}});
   const envelope=JSON.parse(f.sent.at(-1).opt.body),payload=JSON.parse(envelope.payload);
   assert.equal(envelope.schoolId,A);assert.equal(payload.lease.schoolId,A);
   assert.equal(f.docs.get('platform_schools/'+A).lastSeenAt,seen);
  }
 }
 const denied=fixture(async(_,opt)=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId:JSON.parse(opt.body).schoolId,message:'School login required'})}));
 await assert.rejects(denied.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_document'}}),e=>e.status===403);
 const foreign=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:B})}));
 await assert.rejects(foreign.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_document',sessionToken:'existing'}}),e=>e.status===502&&e.code==='SCRIPT_IDENTITY_MISMATCH');
});

test('managed push device requires verified school session and same device proof across school changes',async()=>{
 const f=fixture(undefined,{messaging:{sendEachForMulticast:async()=>{}}});
 const request={action:'mobile_refresh',sessionToken:'verified-by-script',deviceId:'d'.repeat(64),fcmToken:'f'.repeat(40)};
 await f.call({action:'managed/mobile',schoolId:A,request});
 const id=crypto.createHash('sha256').update(request.fcmToken).digest('hex'),stored=f.docs.get('managed_notification_devices/'+id);
 assert.equal(stored.schoolId,A);assert(!JSON.stringify(stored).includes(request.fcmToken));
 await assert.rejects(f.call({action:'managed/mobile',schoolId:B,request:{...request,deviceId:'other'.repeat(12)}}),e=>e.status===403);
 assert.equal(f.docs.get('managed_notification_devices/'+id).schoolId,A);
 await f.call({action:'managed/mobile',schoolId:B,request});
 assert.equal(f.docs.get('managed_notification_devices/'+id).schoolId,B);
 await f.call({action:'developer/managed/block',schoolId:A,blocked:true},'developer');
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request}),e=>e.status===403);
 assert.equal(f.docs.get('managed_notification_devices/'+id).schoolId,B);
});
test('verified protocol ACK precedes tenant-only content-free push hint; reads send none and failed storage sends no hint',async()=>{
 const pushes=[];const f=fixture(async(url,opt)=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:JSON.parse(opt.body).schoolId,personId:'verified-pupil',role:'student',expiresAt:time+30*86400000,syncProtocol:2,recordRevision:'verified-record-ACK'})}),{messaging:{sendEachForMulticast:async message=>pushes.push(message)}});
 const device=(schoolId,token)=>f.call({action:'managed/mobile',schoolId,request:{action:'mobile_refresh',sessionToken:'school-verified',deviceId:token.repeat(64),fcmToken:token.repeat(40)}});
 await device(A,'a');await device(B,'b');
 await f.call({action:'managed/records',collection:'school_notices',operation:'write',id:'notice',data:{title:'Private notice'},syncProtocol:2,operationId:'operation-123456789',expectedRecordRevision:''});
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(pushes.length,1);assert.deepEqual(pushes[0].tokens,['a'.repeat(40)]);
 assert.equal(pushes[0].data.schoolId,A);assert(!JSON.stringify(pushes[0]).includes('Private notice'));
 await f.call({action:'managed/records',collection:'school_notices',operation:'read',syncProtocol:2});
 await new Promise(resolve=>setImmediate(resolve));assert.equal(pushes.length,1);
 const bad=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId:A})}),{messaging:{sendEachForMulticast:async()=>assert.fail('No ACK, no push')}});
 await assert.rejects(bad.call({action:'managed/records',collection:'school_notices',operation:'write',id:'notice',data:{},syncProtocol:2,operationId:'operation-123456789',expectedRecordRevision:''}));
});

test('optional push outage never cancels a verified storage ACK',async()=>{
 const diagnostics=[];const f=fixture(async(url,opt)=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:JSON.parse(opt.body).schoolId,personId:'verified-pupil',role:'student',expiresAt:time+30*86400000,syncProtocol:2,recordRevision:'persisted-revision'})}),{pushDiagnostics:entry=>diagnostics.push(entry),messaging:{sendEachForMulticast:async()=>{throw Error('FCM unavailable');}}});
 await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_refresh',sessionToken:'school-verified',deviceId:'d'.repeat(64),fcmToken:'f'.repeat(40)}});
 const ack=await f.call({action:'managed/records',collection:'documents',operation:'write',id:'doc',data:{documentRevision:'rev'},expectedRevision:''});
 assert.equal(ack.recordRevision,'persisted-revision');
 await new Promise(resolve=>setImmediate(resolve));
 assert.deepEqual(diagnostics,[{event:'managed_push_hint_failure',code:'FCM_UNAVAILABLE'}]);
});

test('document refresh hint targets only the Script-verified person, not another student in the same school',async()=>{
 const pushes=[];
 const f=fixture(async(url,opt)=>{const envelope=JSON.parse(opt.body),body=JSON.parse(envelope.payload);return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:envelope.schoolId,personId:body.request?.sessionToken==='person-2'?'verified-2':'verified-1',role:'student',expiresAt:time+30*86400000,syncProtocol:2,recordRevision:'ACK'})};},{messaging:{sendEachForMulticast:async message=>pushes.push(message)}});
 for(const n of [1,2])await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_refresh',sessionToken:'person-'+n,personId:'untrusted-victim',deviceId:String(n).repeat(64),fcmToken:String(n).repeat(40)}});
 await f.call({action:'managed/records',collection:'documents',operation:'write',id:'doc',data:{personId:'verified-1',ownerRole:'student',documentRevision:'revision'},expectedRevision:''});
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(pushes.length,1);assert.deepEqual(pushes[0].tokens,['1'.repeat(40)]);
 assert(!JSON.stringify(pushes[0].data).includes('verified-1'));
});

 test('verified fee/exam/attendance changes wake school clients without payloads; reads and failed ACK send no hint',async()=>{
  const pushes=[];const f=fixture(async(url,opt)=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:JSON.parse(opt.body).schoolId,personId:'verified-pupil',role:'student',expiresAt:time+86400000,syncProtocol:2,recordRevision:'ACK'})}),{messaging:{sendEachForMulticast:async m=>pushes.push(m)}});
  await f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_refresh',sessionToken:'verified',deviceId:'d'.repeat(64),fcmToken:'f'.repeat(40)}});
  for(const collection of ['fee_settings','fee_ledger','fee_payments','exams','exam_center_results','attendance_records','teacher_salary']){
   await f.call({action:'managed/records',collection,operation:'write',id:'record',data:{name:'Private school data'},syncProtocol:2,operationId:'operation-123456789',expectedRecordRevision:''});
  }
  await new Promise(resolve=>setImmediate(resolve));assert.equal(pushes.length,1); // One school-scoped burst, not one FCM send per record.
  assert(pushes.every(p=>p.data.schoolId===A&&!JSON.stringify(p.data).includes('Private')));
 });

test('signed record revision conflict keeps a precise safe error category without ACK',async()=>{
 const f=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId:A,message:'Record revision conflict'})}));
 await assert.rejects(f.call({action:'managed/records',collection:'school_expenses',operation:'write',id:'expense',syncProtocol:2,operationId:'conflict-operation-123',expectedRecordRevision:'old',data:{amount:100}}),e=>e.status===409&&e.code==='RECORD_REVISION_CONFLICT'&&e.syncDiagnostic.schoolId===A&&e.syncDiagnostic.operationId==='conflict-operation-123'&&e.syncDiagnostic.syncProtocol===2);
});

test('missing school storage is distinct from revision conflict and cannot ACK a pending mutation',async()=>{
 const f=fixture();f.docs.delete('school_storage_private/'+A);
 await assert.rejects(f.call({action:'managed/records',collection:'school_expenses',operation:'write',id:'expense',syncProtocol:2,operationId:'storage-operation-123',expectedRecordRevision:'',data:{amount:100}}),e=>e.status===409&&e.code==='SCHOOL_STORAGE_NOT_CONNECTED'&&e.syncDiagnostic.schoolId===A&&e.syncDiagnostic.operationId==='storage-operation-123');
 assert.equal(f.sent.length,0);
 await assert.rejects(f.call({action:'managed/records',schoolId:B,collection:'school_expenses',operation:'read'}),e=>e.status===403&&e.syncDiagnostic===undefined);
});

test('operation ID reuse conflict never becomes an ACK or arbitrary Script exception',async()=>{
 const f=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId:A,message:'Sync operation ID conflict'})}));
 await assert.rejects(f.call({action:'managed/records',collection:'school_expenses',operation:'write',id:'expense',syncProtocol:2,operationId:'retained-operation-123',expectedRecordRevision:'old',data:{amount:100}}),e=>e.status===409&&e.code==='OPERATION_ID_CONFLICT'&&e.syncDiagnostic.operationId==='retained-operation-123');
});

test('recycle broker requires current school-admin identity and bounded revision-safe request',async()=>{
 const f=fixture(),body={action:'managed/recycle',operation:'restore',fileId:'snapshot-own',operationId:'restore_operation_0001',expectedRecordRevision:'deleted-version'};
 await assert.rejects(f.call({...body,schoolId:B}),e=>e.status===403);
 await assert.rejects(f.call({...body,operationId:'short'}),e=>e.status===400);
 await assert.rejects(f.call({...body,operation:'force'}),e=>e.status===400);
 assert.equal(f.sent.length,0);
 await f.call(body);
 const envelope=JSON.parse(f.sent[0].opt.body),request=JSON.parse(envelope.payload);
 assert.equal(envelope.schoolId,A);assert.equal(request.action,'managed_recycle');assert.equal(request.expectedRecordRevision,'deleted-version');assert.equal(request.operationId,body.operationId);
});
test('revoked school-admin cannot list or mutate recycle snapshots',async()=>{
 const f=fixture();f.docs.get('school_memberships/A').active=false;
 await assert.rejects(f.call({action:'managed/recycle',operation:'restore',fileId:'own',operationId:'restore_operation_0001',expectedRecordRevision:'deleted'}),e=>e.status===403);
 assert.equal(f.sent.length,0);
});

test('expired licence must rotate to a new school-bound key without touching school storage',async()=>{
 const f=fixture();
 const first=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true,amount:500},'developer');
 await f.call({action:'managed/licence/activate',key:first.key});
 const oldId=f.docs.get('school_entitlements/'+A).licenseHash;
 const oldStorage=structuredClone(f.docs.get('school_storage_private/'+A));
 const membership=structuredClone(f.docs.get('school_memberships/A'));
 f.docs.get('school_entitlements/'+A).expiresAt=time-1;
 f.docs.get('platform_license_status/'+oldId).expiresAt=time-1;
 f.docs.get('platform_licenses/'+oldId).expiresAt=time-1;
 assert.equal((await f.call({action:'managed/session'})).allowed,false);
 await assert.rejects(f.call({action:'developer/managed/licence/renew',schoolId:A,days:90,paid:true,
   renewalId:'a'.repeat(32)},'developer'),e=>e.status===409);
 const renewed=await f.call({action:'developer/managed/licence',schoolId:A,days:90,paid:true,amount:1250},'developer');
 const newId=f.docs.get('school_entitlements/'+A).licenseHash;
 assert.notEqual(newId,oldId);assert.notEqual(renewed.key,first.key);
 assert.equal(f.docs.get('platform_license_status/'+oldId).revoked,true);
 assert.equal(f.docs.get('platform_licenses/'+oldId).revoked,true);
 assert.equal(f.docs.get('school_entitlements/'+A).activated,false,'new key requires activation');
 assert.deepEqual(f.docs.get('school_storage_private/'+A),oldStorage);
 assert.deepEqual(f.docs.get('school_memberships/A'),membership);
 assert.equal((await f.call({action:'managed/licence/activate',key:renewed.key})).activated,true);
 assert.equal(f.docs.get('platform_licence_receipts/'+oldId).amount,500);
 assert.equal(f.docs.get('platform_licence_receipts/'+newId).amount,1250);
});
test('pre-expiry renewal extends exact expiry and records one immutable receipt on retry',async()=>{
 const f=fixture(),first=await f.call({action:'developer/managed/licence',schoolId:A,days:30,paid:true,amount:1000},'developer');
 await f.call({action:'managed/licence/activate',key:first.key});
 const id=f.docs.get('school_entitlements/'+A).licenseHash;
 const original=f.docs.get('platform_licenses/'+id).expiresAt;
 const storage=structuredClone(f.docs.get('school_storage_private/'+A));
 const request={action:'developer/managed/licence/renew',schoolId:A,days:90,paid:true,amount:1250,renewalId:'b'.repeat(32)};
 const result=await f.call(request,'developer');
 assert.equal(result.sameKey,true);assert.equal(result.licenseId,id);
 assert.equal(result.expiresAt,original+90*86400000);
 assert.equal(f.docs.get('platform_licence_receipts/'+request.renewalId).amount,1250);
 const repeated=await f.call(request,'developer');
 assert.equal(repeated.unchanged,true);
 const receiptPath='platform_licence_receipts/'+request.renewalId;
 const receipt=structuredClone(f.docs.get(receiptPath));
 assert.equal(receipt.amount,1250);
 assert.equal(receipt.previousExpiresAt,original);
 const later=await f.call({...request,renewalId:'c'.repeat(32)},'developer');
 const oldRetry=await f.call(request,'developer');
 assert.equal(oldRetry.unchanged,true);
 assert.equal(oldRetry.expiresAt,result.expiresAt);
 assert.equal(f.docs.get('platform_licenses/'+id).expiresAt,later.expiresAt);
 await assert.rejects(f.call({...request,amount:1500},'developer'),e=>e.status===409);
 assert.deepEqual(f.docs.get(receiptPath),receipt);
 assert.deepEqual(f.docs.get('school_storage_private/'+A),storage);
 assert.equal(f.sent.length,0);
});
test('renewal rejects foreign/revoked/rotated/blocked licence and cannot activate an unactivated school',async()=>{
 const f=fixture(),issued=await f.call({action:'developer/managed/licence',schoolId:A,days:1,paid:true},'developer');
 const hash=f.docs.get('school_entitlements/'+A).licenseHash;
 const request={action:'developer/managed/licence/renew',schoolId:A,days:10,paid:true,renewalId:'b'.repeat(32)};
 const before=structuredClone(f.docs.get('school_storage_private/'+A));
 const unactivated=await f.call(request,'developer');
 assert.equal(unactivated.activated,false,'renewal is not an authorization bypass');
 assert.equal((await f.call({action:'managed/session'})).activated,false);
 await assert.rejects(f.call({...request,schoolId:B,renewalId:'c'.repeat(32)},'developer'),e=>e.status===409);
 f.docs.get('school_entitlements/'+A).blocked=true;
 await assert.rejects(f.call({...request,renewalId:'d'.repeat(32)},'developer'),e=>e.status===403);
 f.docs.get('school_entitlements/'+A).blocked=false;
 f.docs.get('platform_license_status/'+hash).revoked=true;
 await assert.rejects(f.call({...request,renewalId:'e'.repeat(32)},'developer'),e=>e.status===409);
 await assert.rejects(f.call(request,'developer'),e=>e.status===409,'an old renewal retry must not revive a revoked licence');
 assert.deepEqual(f.docs.get('school_storage_private/'+A),before);
 await assert.rejects(f.call({...request,renewalId:'invalid'},'developer'),e=>e.status===400);
});

test('signed school schedule rejects outside captures, retains valid delayed capture and fences foreign school',async()=>{
 const day=new Date(time+19800000).toISOString().slice(0,10),at=new Date(time+19800000),minute=at.getUTCHours()*60+at.getUTCMinutes();
 const session='schedule-session',qr='x'.repeat(48),rows=new Map();
 let schedule={enabled:true,startMinute:0,endMinute:minute};
 const f=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,projectId:A,attendancePolicy:{role:'teacher',personId:'stable',documentId:'pupil',qrHash:crypto.createHash('sha256').update('teacher/pupil/'+qr).digest('hex'),day,open:true,latitude:24,longitude:92,radiusMeters:200,scheduleVersion:1,scheduleRole:'teacher',schedule,recorded:false}})}),{
  attendanceStore:{create:async(id,row)=>{if(rows.has(id))return false;rows.set(id,row);return true;},pending:async()=>[]}
 });
 const refresh=()=>f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_refresh',sessionToken:session}});
 let result=await refresh();assert.equal(result.attendanceStatus.day,day);assert.equal(result.attendanceStatus.version,1);assert.deepEqual(result.attendanceStatus.schedule,schedule);
 const request={action:'mobile_mark_attendance',sessionToken:session,attendancePermit:result.attendancePermit,role:'teacher',personId:'pupil',linkToken:qr,latitude:24,longitude:92,accuracy:3,mode:'entry',clientCapturedAt:time};
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request}),e=>e.code==='ATTENDANCE_SCHEDULE_CLOSED');assert.equal(rows.size,0);
 // Same current server minute is closed, but original capture before that minute remains eligible.
 const earlier=time-60000;
 assert.equal((await f.call({action:'managed/mobile',schoolId:A,request:{...request,clientCapturedAt:earlier}})).accepted,true);
 assert.equal(rows.size,1);
 f.docs.get('platform_schools/'+B).lastSeenAt=time;
 await assert.rejects(f.call({action:'managed/mobile',schoolId:B,request:{...request,clientCapturedAt:earlier}}));assert.equal(rows.size,1);
 schedule={enabled:true,startMinute:0,endMinute:1440};result=await refresh();
 assert.equal((await f.call({action:'managed/mobile',schoolId:A,request:{...request,attendancePermit:result.attendancePermit}})).duplicate,true);
});

test('current Script schedule rejection becomes a retained policy refusal instead of a generic 502',async()=>{
 const f=fixture(async()=>({ok:true,status:200,text:async()=>JSON.stringify({success:false,schoolId:A,message:'Student attendance is outside the school schedule'})}));
 await assert.rejects(f.call({action:'managed/mobile',schoolId:A,request:{action:'mobile_mark_attendance',sessionToken:'valid'}}),e=>e.status===400&&e.code==='ATTENDANCE_SCHEDULE_CLOSED');
});

for (const clientCount of [1, 2, 5]) {
 test(`${clientCount} authenticated session clients refresh canonical GS binding without school data writes`, async () => {
  const f = fixture(async (url, opt, authorize) => {
   const body = JSON.parse(opt.body);
   if (body.action === 'managed_connect') await authorize({action:'managed/storage/authorize',schoolId:A,ticket:body.ticket});
   return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true,connectionSecret:secret,googleEmail:'school-a@gmail.com'})};
  });
  const original=structuredClone(f.docs.get('school_storage_private/'+A));
  const foreign=structuredClone(f.docs.get('school_storage_private/'+B));
  const entitlement=structuredClone(f.docs.get('school_entitlements/'+A));
  const refresh=()=>Promise.all(Array.from({length:clientCount},()=>f.call({action:'managed/session'},'A-new-pc')));
  assert((await refresh()).every(s=>s.scriptUrl===original.url));
  const newUrl='https://script.google.com/macros/s/RefreshedSchoolDeployment/exec';
  await f.call({action:'managed/storage/connect',scriptUrl:newUrl,replace:true,expectedScriptUrl:original.url});
  for(const session of await refresh()) {
   assert.equal(session.scriptUrl,newUrl);assert.equal(session.schoolId,A);assert.equal(session.uid,'A');assert.equal(session.storageReady,true);
   assert.equal(session.secret,undefined);assert(!JSON.stringify(session).includes(secret));
  }
  assert.deepEqual(f.docs.get('school_storage_private/'+B),foreign);
  assert.deepEqual(f.docs.get('school_entitlements/'+A),entitlement);
  assert.equal(f.docs.get('school_storage_private/'+A).previousConnections[0].url,original.url);
  await assert.rejects(f.call({action:'managed/session',schoolId:B},'A-new-pc'),e=>e.status===403);
  assert.equal((await f.call({action:'managed/session'},'B')).scriptUrl,foreign.url);
  assert(!f.sent.some(item=>JSON.parse(JSON.parse(item.opt.body).payload||'{}').operation==='write'));
 });
}

test('opted-in Android appearance reads are coalesced and invalidated by theme publishing',async()=>{
 const f=fixture();
 let reads=0;const doc=f.db.doc;f.db.doc=p=>{const r=doc(p),get=r.get;r.get=async()=>{if(p==='platform_configuration/windows_theme')reads++;return get();};return r;};
 const request={action:'managed/mobile',schoolId:A,request:{action:'mobile_dashboard',sessionToken:'same',appearanceProtocol:1}};
 const first=await f.call(request);
 assert.equal(first.publishedAppearance.revision,'default');
 for(let i=0;i<99;i++)await f.call(request);
 assert.equal(reads,1);
 const saved=await f.call({action:'developer/managed/theme/save',theme:{schemaVersion:1,presetId:'aurora-liquid-glass',red:67,green:106,blue:232,expectedRevision:'default'}},'developer');
 assert.equal(saved.theme.presetId,'aurora-liquid-glass');
 assert.equal((await f.call(request)).publishedAppearance.revision,saved.theme.revision);
});

test('mobile current ID template uses the verified role and clears a deleted selection', async()=>{
 let role='teacher',deleted=false;
 const f=fixture(async(_,opt)=>{
  const envelope=JSON.parse(opt.body),body=JSON.parse(envelope.payload);
  const result=body.action==='managed_mobile'
   ? {role,personId:'verified-owner'}
   : {syncProtocol:2,pointRead:true,records:{document_templates:{
      schoolId:A,studentId:'manifest:student-green-blue-modern-v1',
      teacherId:'manifest:school-id-v1',otherStaffId:'manifest:staff-card-v1',_syncDeleted:deleted
     }}};
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,...result})};
 });
 const get=()=>f.call({action:'managed/mobile',schoolId:A,request:{
  action:'mobile_current_id_template',role:'student',kind:'studentId',sessionToken:'signed-session'
 }});
 assert.equal((await get()).selection,'manifest:school-id-v1');
 role='office_staff';
 assert.equal((await get()).selection,'manifest:staff-card-v1');
 role='student';
 assert.equal((await get()).selection,'manifest:student-green-blue-modern-v1');
 deleted=true;
 const removed=await get();
 assert.equal(removed.selection,null);
 assert.equal(removed.projectId,A);
});


test('Windows ID-template verification uses the same compatible point read as mobile', async()=>{
 const templates={schoolId:A,studentId:'manifest:student-green-blue-modern-v1'};
 const f=fixture(async(_,opt)=>{
  const body=JSON.parse(JSON.parse(opt.body).payload);
  assert.equal(body.id,'document_templates');
  return {ok:true,status:200,text:async()=>JSON.stringify({
   success:true,schoolId:A,syncProtocol:2,collectionRevision:'legacy',
   records:{document_templates:templates,calendar:{schoolId:A}},
  })};
 });
 const reply=await f.call({action:'managed/records',schoolId:A,operation:'read',
  collection:'school_settings',id:'document_templates',syncProtocol:2,liveProtocol:1});
 assert.equal(reply.pointRead,true);
 assert.deepEqual(reply.records,{document_templates:templates});
});

test('managed storage disconnect preserves previousConnections and allows clean reconnect', async()=>{
 const f=fixture(async(url,opt,authorize)=>{
  const b=JSON.parse(opt.body);
  if(b.action==='managed_connect')await authorize({action:'managed/storage/authorize',schoolId:A,ticket:b.ticket});
  return {ok:true,status:200,text:async()=>JSON.stringify({success:true,schoolId:A,storageReady:true,connectionSecret:secret,googleEmail:'reconnected@gmail.com'})};
 });
 const old=f.docs.get('school_storage_private/'+A),foreign=structuredClone(f.docs.get('school_storage_private/'+B));
 const disconnected=await f.call({action:'managed/storage/disconnect',schoolId:A});
 assert.equal(disconnected.storageReady,false);
 assert.equal(f.docs.get('platform_schools/'+A).storageReady,false);
 const afterDisconnect=f.docs.get('school_storage_private/'+A);
 assert.equal(afterDisconnect.ready,false);
 assert.equal(afterDisconnect.url,'');
 assert.equal(afterDisconnect.secret,null);
 assert.equal(afterDisconnect.previousConnections.length,1);
 assert.equal(afterDisconnect.previousConnections[0].url,old.url);
 assert.equal(afterDisconnect.previousConnections[0].secret,old.secret);
 const reconnected=await f.call({action:'managed/storage/connect',scriptUrl:'https://script.google.com/macros/s/ReconnectedDeployment/exec'});
 assert.equal(reconnected.storageReady,true);
 assert.equal(reconnected.googleEmail,'reconnected@gmail.com');
 const afterReconnect=f.docs.get('school_storage_private/'+A);
 assert.equal(afterReconnect.ready,true);
 assert.equal(afterReconnect.url,'https://script.google.com/macros/s/ReconnectedDeployment/exec');
 assert.equal(afterReconnect.previousConnections.length,1);
 assert.equal(afterReconnect.previousConnections[0].url,old.url);
 assert.deepEqual(f.docs.get('school_storage_private/'+B),foreign);
});
