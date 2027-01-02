const {createRepairKnowledge}=require('./repair-knowledge');
const {createCloudflareDelivery}=require('./cloudflare-delivery');
const {createDeleteEverywhere}=require('./delete-everywhere');
const {createProviderPressure,retryAfterMillis,firebaseQuota,quotaError}=require('./provider-pressure');
const {createWindowsTheme,DEFAULT_THEME}=require('./windows-theme');
const {createDeveloperPasswordOtp}=require('./developer-password-otp');
const {createSchoolAdminSecurity}=require('./school-admin-security');
const {createSchoolAppLockRecovery}=require('./school-app-lock-recovery');
const {createSchoolSyncDelivery}=require('./school-sync-delivery');
'use strict';
const {createManagedSupport}=require('./managed-support');
const {createManagedCardReader}=require('./managed-card-reader');
const {createSchoolChangeFeed}=require('./school-change-feed');
const {createManagedDeviceAccess}=require('./managed-device-access');
const {createManagedCardIssueAuthority}=require('./managed-card-issue-authority');
const {firestoreManagedDeviceStore}=require('./managed-device-registry');
const {planStudentImport,canonicalHash}=require('./student-import-plan');
const {createAttendanceQueue,firestoreAttendanceStore}=require('./attendance-queue');
const {randomUUID,randomBytes,createHash,createHmac,timingSafeEqual,createCipheriv,createDecipheriv}=require('node:crypto');
const {createSchoolDeltaSingleflight}=require('./school-delta-singleflight');
const {createOAuthDriveStorage}=require('./oauth-drive-storage');
const {isDeepStrictEqual}=require('node:util');
const SCHOOL=/^vs-[a-f0-9]{32}$/;
const COLLECTIONS=new Set(['students_directory','teachers_directory','attendance_logs','teacher_attendance','attendance_records','teacher_schedules','school_notices','school_calendar','exam_results','teacher_salary','school_config','school_settings','fee_settings','fee_ledger','fee_payments','school_expenses','student_scan_index','scanner_devices','documents','backups','exams','exam_center_results']);
const hash=s=>createHash('sha256').update(s).digest('hex');
const fail=(status,message,code)=>{const e=new Error(message);e.status=status;e.publicMessage=true;if(code)e.code=code;throw e;};
function protect(value,key){if(!/^[a-f0-9]{64}$/i.test(key||''))fail(503,'Managed storage encryption is not configured');const iv=randomBytes(12),c=createCipheriv('aes-256-gcm',Buffer.from(key,'hex'),iv);return {iv:iv.toString('hex'),tag:null,body:Buffer.concat([c.update(value,'utf8'),c.final()]).toString('base64'),...{tag:c.getAuthTag().toString('hex')}};}
function unprotect(v,key){if(!/^[a-f0-9]{64}$/i.test(key||''))fail(503,'Managed storage encryption is not configured');const c=createDecipheriv('aes-256-gcm',Buffer.from(key,'hex'),Buffer.from(v.iv,'hex'));c.setAuthTag(Buffer.from(v.tag,'hex'));return Buffer.concat([c.update(Buffer.from(v.body,'base64')),c.final()]).toString('utf8');}
function scriptUrl(value){try{const u=new URL(value);if(u.protocol==='https:'&&u.hostname==='script.google.com'&&!u.username&&!u.password&&!u.port&&!u.search&&!u.hash&&/^\/macros\/s\/[A-Za-z0-9_-]{10,300}\/exec$/.test(u.pathname))return u.href;}catch{}fail(400,'Use the exact school Apps Script /exec URL');}
function clean(value,depth=0){if(depth>12)fail(400,'Record is too deeply nested');if(Array.isArray(value))return value.map(v=>clean(v,depth+1));if(value&&typeof value==='object'){const out={};for(const [k,v]of Object.entries(value)){if(['__proto__','prototype','constructor'].includes(k)||(/password|token|secret|private_key|base64|localpath/i.test(k)&&k!=='mobileLinkToken'))fail(400,'Secrets and media cannot be stored in school records');out[k]=clean(v,depth+1);}return out;}if(typeof value==='string'&&value.startsWith('data:'))fail(400,'Media belongs in Drive files');return value;}
function createManagedSchools({mobileLoginOtpConfig=null,globalIdCardBucket=null,globalIdCardPolicyReviewed=undefined,liveSyncSchools=[],atomicBundleTestSchools=[],edgeRecordParallelism=1,cloudflareAtomicSmallFiles=false,repairKnowledgeOptions={},firebaseCredentialFingerprint=null,cloudflareAllDataEnabled=false,providerPressureJournal=null,googleQuotaScopes={},googleOAuth=null,changeFeedIdleGraceMillis=0,deviceAccessEnforced=false,deviceManagementEnabled=false,deviceEnrollmentEnabled=false,deviceOfflinePrivateKey,deviceOfflineWindowMs,deviceStore,studentImportEnabled=false,cardIssueEnabled=false,cardReaderEnforced=false,cardReaderPrivateKey,auth,db,legacyDb=null,projectId,encryptionKey,fetchImpl=fetch,now=Date.now,cloudflareSync=null,attendanceStore,attendanceCollection='attendance_outbox',messaging,scheduleHint=callback=>setTimeout(callback,250),pushDiagnostics=entry=>console.info(JSON.stringify(entry)),monitor=async()=>({available:false,reason:'Monitoring access has not been configured'}),cloudflareMonitor=async()=>({available:false,reason:'Cloudflare analytics not configured'})}){
 const oauthDriveStorage=createOAuthDriveStorage({googleOAuth,fetchImpl,now});
 const otpModule=mobileLoginOtpConfig?require('./mobile-login-otp'):null;
 const mobileLoginOtp=otpModule?.createMobileLoginOtp({db,now,secret:mobileLoginOtpConfig.secret,
  sendEmail:otpModule.createBrevoLoginSender({...mobileLoginOtpConfig,fetchImpl})});

 const globalIdCards=require('./global-id-card-library').createGlobalIdCardLibrary({db,bucket:globalIdCardBucket,now,...(globalIdCardPolicyReviewed==null?{}:{policyReviewed:globalIdCardPolicyReviewed})});
 const schoolDeltaSingleflight=createSchoolDeltaSingleflight();
 const windowsTheme=createWindowsTheme({db,now});
 const mobileAppearanceCache=new Map();
 const developerPasswordOtp=createDeveloperPasswordOtp({auth,db,now,fetchImpl});
 const schoolAdminSecurity=createSchoolAdminSecurity({auth,db,now});
 const schoolAppLockRecovery=createSchoolAppLockRecovery({db,now});
 const repairKnowledge=createRepairKnowledge({...repairKnowledgeOptions,db,now});
 const deviceAccess=createManagedDeviceAccess({
  authorizeRevoke:async(identity,body)=>{
   if(!/^[a-f0-9]{64}$/.test(body.targetDeviceIdentity||''))
    fail(400,'Invalid target PC','DEVICE_TARGET_INVALID');
   const result=await schoolAdminSecurity.consumeApproval(
    identity,body.adminApprovalToken,'protected-settings','device/'+body.targetDeviceIdentity);
   if(result.authorized!==true)
    fail(403,'Set an Admin Password before removing a PC','ADMIN_APPROVAL_REQUIRED');
  },
  store:deviceStore||firestoreManagedDeviceStore(db),enforced:deviceAccessEnforced,managementEnabled:deviceManagementEnabled,enrollmentEnabled:deviceEnrollmentEnabled,offlinePrivateKey:deviceOfflinePrivateKey,now,...(deviceOfflineWindowMs==null?{}:{offlineWindowMs:deviceOfflineWindowMs})});
 const cardAuthority=createManagedCardIssueAuthority({db,now});
 const cardReader=createManagedCardReader({db,enforced:cardReaderEnforced,privateKey:cardReaderPrivateKey,now});
 if(cardIssueEnabled&&!cardReaderEnforced)throw Error('Card issuance requires all-reader enforcement');
 const changeFeed=createSchoolChangeFeed({db,idleGraceMillis:changeFeedIdleGraceMillis,collections:[...COLLECTIONS].filter(c=>c!=='backups')});
 const syncDelivery=createSchoolSyncDelivery({db,feed:changeFeed,now});
 async function changeHint(school,collection,id){
  let timer;try{await Promise.race([
   changeFeed.publishMany(school,Array.isArray(collection)?collection:[collection],id),
   new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('Hint publication budget exceeded')),1000);})
  ]);}catch(_){/* Hints never delay or reverse a verified storage ACK indefinitely; polling repairs gaps. */}
  finally{clearTimeout(timer);}
 }
 const readCard=(schoolId,request)=>cardReader.authorizeOnline({schoolId,deviceId:request.deviceId,sessionToken:request.sessionToken,cardAuthorizationToken:request.cardAuthorizationToken,role:request.role,personId:request.personId,documentId:request.documentId,linkToken:request.linkToken,cardIssueId:request.cardIssueId});
 if(!['attendance_outbox','attendance_test_outbox'].includes(attendanceCollection))throw Error('Invalid attendance collection');
 const mobileStates=new Map(),storageStates=new Map(),developerViews=new Map(),developerOverviews=new Map(),readViews=new Map(),uploadCapabilities=new Map();
 let readBytes=0,viewHits=0,viewMisses=0;
 function evictRead(key){const entry=readViews.get(key);if(entry){readBytes-=entry.bytes;readViews.delete(key);}}
 const otpCapabilities=new Map();
 async function schoolOtpReady(m){
  if(!mobileLoginOtp)return false;
  const capability=await cachedRead(otpCapabilities,m.schoolId,()=>signedRequest(m,{
   action:'managed_mobile',request:{action:'mobile_project_info'},
   lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt},
  }));
  if(capability.success!==true||capability.schoolId!==m.schoolId||
     capability.projectId!==m.schoolId||capability.mobileProtocol!==3)
   fail(502,'Mobile server readiness could not be verified','MOBILE_HEALTH_UNVERIFIED');
  return capability.mobileLoginOtpVersion===1;
 }
 function invalidate(id){otpCapabilities.delete(id);mobileStates.delete(id);storageStates.delete(id);developerViews.delete(id);developerOverviews.delete(id);for(const [key,entry]of readViews)if(entry.schoolId===id)evictRead(key);}
 async function readView(schoolId,body,read,mobile=false){
  const key=schoolId+':'+hash(JSON.stringify(body)),old=readViews.get(key);
  if(old&&old.until>now()){viewHits++;return structuredClone(await old.promise);}
  viewMisses++;
  evictRead(key);while(readViews.size>=1000||readBytes>32*1024*1024)evictRead(readViews.keys().next().value);
  const entry={schoolId,bytes:0,until:now()+5000};readViews.set(key,entry);
  entry.promise=read().then(value=>{
   const size=Buffer.byteLength(JSON.stringify(value));
   // Only a signed, verified, unexpired mobile session may populate a view.
   const expiry=mobile?Number(value.sessionExpiresAt):now()+5000;
   if(!Number.isFinite(expiry)||expiry<=now()||size>512*1024||readBytes+size>32*1024*1024){if(readViews.get(key)===entry)evictRead(key);return value;}
   if(readViews.get(key)===entry){entry.bytes=size;readBytes+=size;entry.until=Math.min(entry.until,expiry);}
   return value;
  }).catch(error=>{if(readViews.get(key)===entry)evictRead(key);throw error;});
  return structuredClone(await entry.promise);
 }
 async function cachedRead(cache,id,read,ttl=30000){
  const old=cache.get(id);if(old&&old.until>now())return old.promise;
  if(cache.size>=5000)cache.delete(cache.keys().next().value);
  const promise=read();const value={promise,until:now()+ttl};cache.set(id,value);
  try{return await promise;}catch(e){if(cache.get(id)===value)cache.delete(id);throw e;}
 }
 async function mobileState(id){return cachedRead(mobileStates,id,async()=>{
  const [school,entitlement]=await Promise.all([db.doc('platform_schools/'+id).get(),db.doc('school_entitlements/'+id).get()]);
  const e={...entitlement.data()};let licence;
  if(e.status!=='trial')licence=await db.doc('platform_license_status/'+e.licenseHash).get();
  return {school:school.exists?{...school.data()}:null,entitlement:entitlement.exists?e:null,licence:licence?.exists?{...licence.data()}:null};
 });}
 function attendancePermit(schoolId,sessionToken,policy,expiresAt){
  if(!policy||typeof policy!=='object'||!['student','teacher','office_staff','other_staff'].includes(policy.role)||typeof policy.personId!=='string'||typeof policy.documentId!=='string'||typeof policy.qrHash!=='string')return undefined;
  const value=Buffer.from(JSON.stringify({...policy,purpose:'attendance',schoolId,sessionHash:hash(sessionToken),
    expiresAt:Math.min(expiresAt,now()+900000,Date.parse(policy.day+'T00:00:00+05:30')+86400000)})).toString('base64url');
  return value+'.'+createHmac('sha256',encryptionKey).update(value).digest('hex');
 }
 function verifyAttendanceIdentity(schoolId,request){
  const token=request.attendancePermit;
  if(typeof token!=='string'||token.length>3000)fail(401,'Refresh school attendance verification.');
  const parts=token.split('.');if(parts.length!==2||!/^[a-f0-9]{64}$/.test(parts[1]))fail(401,'Refresh school attendance verification.');
  if(!timingSafeEqual(createHmac('sha256',encryptionKey).update(parts[0]).digest(),Buffer.from(parts[1],'hex')))fail(401,'Attendance verification rejected.');
  let p;try{p=JSON.parse(Buffer.from(parts[0],'base64url').toString('utf8'));}catch{fail(401,'Attendance verification rejected.');}
  if(p.purpose!=='attendance'||p.schoolId!==schoolId||p.expiresAt<=now()||p.sessionHash!==hash(String(request.sessionToken||''))||
   !['student','teacher','office_staff','other_staff'].includes(p.role)||p.role!==request.role||!(p.personId===request.personId&&p.documentId===(request.documentId??request.personId)||request.documentId===undefined&&p.documentId===request.personId)||p.qrHash!==hash(p.role+'/'+p.documentId+'/'+request.linkToken))fail(409,'Attendance verification expired or belongs to another person. Refresh school data and retry.');
  return p;
 }
 function verifyAttendance(schoolId,request){
  const p=verifyAttendanceIdentity(schoolId,request);
  if(p.role==='student')fail(400,'Student self-attendance is disabled','ATTENDANCE_REQUEST_REJECTED');
  if(p.open!==true)fail(400,'School is closed today. Attendance is disabled for everyone','ATTENDANCE_SCHOOL_CLOSED');
  if(p.verifiedAbsent===true)fail(409,'Attendance was verified absent by the school. Contact the administrator for correction.','ATTENDANCE_VERIFIED_ABSENT');
  const scheduleApplies=p.role==='student'||p.scheduleRole===p.role;
  if(scheduleApplies&&request.mode==='exit'&&p.schedule?.checkoutEnabled===false)fail(400,(p.role==='student'?'Student':p.role==='teacher'?'Teacher':p.role==='office_staff'?'Office Staff':'Other Staff')+' check-out is disabled by this school','ATTENDANCE_CHECKOUT_DISABLED');
  if(scheduleApplies&&request.mode!=='exit'&&p.schedule!=null){
   const w=p.schedule,at=request.clientCapturedAt??now(),minute=new Date(at+19800000).getUTCHours()*60+new Date(at+19800000).getUTCMinutes();
   if(w.enabled!==false&&(w.enabled!==true||!Number.isInteger(w.startMinute)||!Number.isInteger(w.endMinute)||w.startMinute<0||w.endMinute>1440||w.startMinute>=w.endMinute||minute<w.startMinute||minute>=w.endMinute))fail(400,(p.role==='student'?'Student':p.role==='teacher'?'Teacher':p.role==='office_staff'?'Office Staff':'Other Staff')+' attendance is outside the school schedule','ATTENDANCE_SCHEDULE_CLOSED');
  }
  const lat=Number(request.latitude),lng=Number(request.longitude),accuracy=Number(request.accuracy),radius=Number(p.radiusMeters);
  if(!Number.isFinite(lat)||!Number.isFinite(lng)||Math.abs(lat)>90||Math.abs(lng)>180||!Number.isFinite(accuracy)||accuracy<0||accuracy>radius||!Number.isFinite(radius)||radius<25||radius>200||!Number.isFinite(Number(p.latitude))||!Number.isFinite(Number(p.longitude)))fail(400,'Accurate school location required','ATTENDANCE_LOCATION_ACCURACY');
  const rad=x=>x*Math.PI/180,h=Math.sin(rad(p.latitude-lat)/2)**2+Math.cos(rad(lat))*Math.cos(rad(p.latitude))*Math.sin(rad(p.longitude-lng)/2)**2;
  if(6371000*2*Math.atan2(Math.sqrt(h),Math.sqrt(1-h))>radius)fail(400,'Attendance can be marked only within the school location','ATTENDANCE_OUTSIDE_SCHOOL');
  return p;
 }
 let attendanceWake=()=>{};
 const legacyAttendanceStore=attendanceStore||firestoreAttendanceStore(db,{collectionName:attendanceCollection});
 const deliverAttendance=async(schoolId,items)=>{
  const state=await mobileState(schoolId),e=state.entitlement;
  if(!state.school||!e||!e.active||e.blocked||state.school.deletedAt) return items.map(i=>({operationId:i.operationId,success:false,authoritative:true}));
  if(e.status!=='trial'){
   if(!state.licence||state.licence.revoked||state.licence.schoolId!==schoolId)return items.map(i=>({operationId:i.operationId,success:false,authoritative:true}));
   e.expiresAt=Number(state.licence.expiresAt?.toMillis?.()??state.licence.expiresAt);
  }
  const m={schoolId,entitlement:e};
  if(!lease(m).allowed||e.status!=='trial'&&!e.activated)return items.map(i=>({operationId:i.operationId,success:false,authoritative:true}));
  const permitted=[],rejected=[];
  for(const item of items){const request=item.payloadTransport==='cloudflare-v1'?cloudflareSync.decryptAttendance(item.payload):JSON.parse(unprotect(item.payload,encryptionKey));
   if(item.mode==='class'){
    const a=request.classAdmission;
    if(item.schoolId!==schoolId||request.action!=='mobile_class_commit'||request.role!=='teacher'||
       !a||a.version!==1||a.schoolId!==schoolId||a.operationId!==item.operationId||
       a.day!==item.day||a.classId!==item.classId||a.actorPersonId!==item.actorPersonId||
       a.actorDocumentId!==item.actorDocumentId||request.personId!==a.actorPersonId||
       request.documentId!==a.actorDocumentId||a.submissionHash!==item.submissionHash||
       !Array.isArray(a.roster)||a.roster.length!==item.rosterCount||!Array.isArray(a.marks)||
       a.marks.length!==item.rosterCount||hash(JSON.stringify(a.marks))!==item.submissionHash||
       !Number.isSafeInteger(a.approvedAt)||!Number.isSafeInteger(item.createdAt)||
       Math.abs(a.approvedAt-item.createdAt)>120000){
     rejected.push({operationId:item.operationId,success:false,authoritative:true});continue;
    }
   }
   if(cardReaderEnforced&&item.mode!=='class'){try{await readCard(schoolId,request);cardReader.verifyCapture({schoolId,request:{...request,attendancePermit:request.originalAttendancePermit},acceptedAt:item.createdAt});}catch(error){
    if([400,401,403,409].includes(error.status)){rejected.push({operationId:item.operationId,success:false,authoritative:true});continue;}throw error;
   }}
   permitted.push({operationId:item.operationId,request:{...request,operationId:item.operationId,submittedAt:item.createdAt}});
  }
  if(!permitted.length)return rejected;
  const result=await signed(m,{action:'managed_attendance_batch',lease:{schoolId,expiresAt:lease(m).expiresAt},operations:permitted});
  if(!Array.isArray(result.acknowledgements))throw Error('Attendance acknowledgement missing');
  // Full class completion requires the same approved count and immutable marks.
  for(const ack of result.acknowledgements){
   const item=items.find(i=>i.operationId===ack.operationId);
   if(item?.mode==='class'&&ack.success===true&&(ack.verifiedCount!==item.rosterCount||ack.submissionHash!==item.submissionHash))
    throw Error('Class attendance completion receipt mismatch');
  }
  if(result.acknowledgements.some(ack=>ack.success===true||ack.progress===true)){
   invalidate(schoolId);
   // Signed Script receipts have already passed provider verification.
   // FCM and delta hints are optional discovery, not durable queue ACK:
   // a slow push must never retain claimed attendance in processing.
   // Preserve hint-before-push order; hourly delta checks repair gaps.
   void (async()=>{
    await changeHint(schoolId,['attendance_records','attendance_logs','teacher_attendance']);
    await notifyChanged(schoolId,'attendance-ack',false);
   })().catch(()=>{});
  }
  return [...result.acknowledgements,...rejected];
 };
 const queue=createAttendanceQueue({store:legacyAttendanceStore,now,deliver:deliverAttendance,retryAtForSchool:school=>googlePressure.retryAt(googleQuotaScopes[school]||school,'SCRIPT_QUOTA_EXCEEDED')});
 const edgeEnabled=school=>cloudflareSync?.enabled(school)===true;
 const liveSync=require('./live-sync').createLiveSync({edge:cloudflareSync,schools:liveSyncSchools,now});
 async function publishedBundleBytes(schoolId,bundleId,kind,id){
   const pointer=await liveSync.command(schoolId,{
     command:'bundleMedia',bundleId,kind,id});
   if(pointer?.bundleProtocol!==1||pointer.schoolId!==schoolId||
      pointer.bundleId!==bundleId||pointer.id!==id||
      pointer.kind!==kind||!/^[a-f0-9]{64}$/.test(pointer.sha256||'')||
      !Number.isSafeInteger(pointer.sizeBytes)||pointer.sizeBytes<1||
      pointer.sizeBytes>(kind==='photo'?40*1024:kind==='receipt'?30*1024:kind==='marksheet'?150*1024:85*1024))
      fail(502,'Unverified published atomic media identity');
   const fileLane='file-'+id;
   const proof=await cloudflareSync.rpc(schoolId,fileLane,{
      command:'bundleProof',id,requireDrive:false});
   if(proof?.version!==1||proof.schoolId!==schoolId||
      proof.staged!==true||proof.id!==id||
      proof.sha256!==pointer.sha256||
      proof.sizeBytes!==pointer.sizeBytes||
      proof.mime!==pointer.mime)
      fail(502,'Published media proof changed');
   const part=await cloudflareSync.rpc(schoolId,fileLane,{
     command:'readPart',id,offset:0});
   if(part?.offset!==0||part.sizeBytes!==pointer.sizeBytes||
      part.sha256!==pointer.sha256||typeof part.base64!=='string'||
      part.base64.length>210000||
      !/^[A-Za-z0-9+/]*={0,2}$/.test(part.base64))
      fail(502,'Atomic media bytes unavailable');
   const bytes=Buffer.from(part.base64,'base64');
   if(bytes.length!==pointer.sizeBytes||
      bytes.toString('base64')!==part.base64||
      hash(bytes)!==pointer.sha256)
      fail(502,'Atomic media bytes failed SHA-256 readback');
   return {success:true,schoolId,bundleProtocol:1,
     bundleId,id,kind,mime:pointer.mime,sizeBytes:bytes.length,
     sha256:pointer.sha256,base64:part.base64,
     ownerRole:pointer.ownerRole,personId:pointer.personId,
     archiveReady:pointer.archiveReady===true,
     ...(pointer.fileId?{fileId:pointer.fileId}:{})};
 }
 const liveMigration=require('./live-sync-migration').createLiveMigration({db,now});
 const liveGateway=require('./live-sync-gateway').createLiveGateway({liveSync,migration:liveMigration});
 const allEdge=school=>cloudflareAllDataEnabled===true&&edgeEnabled(school);
 const deleteEverywhere=createDeleteEverywhere({db});
 const edgeDelivery=cloudflareSync?createCloudflareDelivery({edge:cloudflareSync,now,recordParallelism:edgeRecordParallelism,atomicSmallFilesEnabled:cloudflareAtomicSmallFiles===true&&cloudflareAllDataEnabled===true,payloadGcEnabled:school=>liveSync.enabled(school)}):null;
 const personLifecycle=require('./live-person-lifecycle').createLivePersonLifecycle({db,rpc:(schoolId,body)=>signedRequest({schoolId},body)});
 const domainDelivery=cloudflareSync?require('./live-domain-delivery').createLiveDomainDelivery({edge:cloudflareSync,edgeDelivery:{record:(school,body)=>edgeDelivery.record(school,body,record=>signedRequest({schoolId:school},record)),status:(school,lane,id)=>edgeDelivery.status(school,lane,id,record=>signedRequest({schoolId:school},record))},emitHint:(school,hint)=>changeHint(school,hint.collection,hint.id),assertStudentDependency:(school,studentId,generation)=>personLifecycle.assertDependency(school,studentId,generation)}):null;
 const edgeQueue=(school,lane)=>createAttendanceQueue({store:cloudflareSync.attendanceStore(school,lane),now,deliver:deliverAttendance,retryAtForSchool:id=>googlePressure.retryAt(googleQuotaScopes[id]||id,'SCRIPT_QUOTA_EXCEEDED'),completionReceipt:({school:schoolId,item,ack,values})=>{
  if(!liveSync.enabled(schoolId)&&item.mode!=='class')return values;
  const request=item.payloadTransport==='cloudflare-v1'?cloudflareSync.decryptAttendance(item.payload):JSON.parse(unprotect(item.payload,encryptionKey));
  return require('./attendance-payload-receipt').attendancePayloadFinishValues({schoolId,operationId:item.operationId,row:item,request,verifiedAck:{...ack,schoolId},values});
 },onCompleted:({school:schoolId,item,values})=>{
  if(item.mode!=='class'||values.attendanceOwnerReceipt?.driveVerified!==true||!messaging)return;
  void (async()=>{
   const request=item.payloadTransport==='cloudflare-v1'?cloudflareSync.decryptAttendance(item.payload):JSON.parse(unprotect(item.payload,encryptionKey));
   for(let attempt=0;attempt<3;attempt++){
    try{await notifyClassAttendance(schoolId,item.operationId,request);return;}
    catch(error){
     if(attempt===2)throw error;
     await new Promise(resolve=>setTimeout(resolve,1000*2**attempt));
    }
   }
  })().catch(error=>{try{pushDiagnostics({event:'managed_attendance_notification_failure',code:error?.code||'FCM_UNAVAILABLE'});}catch{}});
 }});
 const attendanceRow=async(school,id)=>{if(edgeEnabled(school)){const value=await cloudflareSync.attendanceStore(school).get(id);if(value)return {exists:true,source:'cloudflare',data:()=>value};}const row=await db.doc(attendanceCollection+'/'+id).get();return {exists:row.exists,source:'firebase',data:()=>row.data()};};
 const noticeBaseline=school=>signedRequest({schoolId:school},{action:'managed_records',collection:'school_notices',operation:'read',syncProtocol:2});
 const pushDevices=new Map();
 async function registerDevice(schoolId,request,verified) {
  if(!messaging || request.action!=='mobile_refresh' || request.fcmToken===undefined)return;
  if(typeof request.fcmToken!=='string'||request.fcmToken.length<20||request.fcmToken.length>4096||
     typeof request.deviceId!=='string'||request.deviceId.length<32||request.deviceId.length>160)fail(400,'Invalid notification device');
  if(typeof verified.personId!=='string'||!verified.personId.length||verified.personId.length>200||!['student','teacher','office_staff','other_staff'].includes(verified.role))fail(502,'Verified notification identity missing');
  const ref=db.doc('managed_notification_devices/'+hash(request.fcmToken)),deviceHash=hash(request.deviceId);
  await db.runTransaction(async tx=>{const old=await tx.get(ref);
   if(old.exists&&old.data().deviceHash!==deviceHash)fail(403,'Notification device binding rejected');
   tx.set(ref,{schoolId,personId:verified.personId,role:verified.role,deviceHash,token:protect(request.fcmToken,encryptionKey),expiresAt:now()+30*86400000});
   if(old.exists)pushDevices.delete(old.data().schoolId);
  });
  pushDevices.delete(schoolId);
 }
 const pendingHints=new Map();
 function notifyChanged(schoolId,operationId,notice,owner) {
  if(!messaging)return Promise.resolve();
  const key=JSON.stringify([schoolId,notice?'notice':'sync',owner?.role||'',owner?.personId||'']);
  const previous=pendingHints.get(key);
  if(previous){previous.operationId=operationId;return previous.promise;}
  const item={operationId};
  item.promise=new Promise((resolve,reject)=>scheduleHint(()=>{
   pendingHints.delete(key);
   sendChangedHint(schoolId,item.operationId,notice,owner).then(resolve,reject);
  }));
  pendingHints.set(key,item);
  return item.promise;
 }
 async function sendChangedHint(schoolId,operationId,notice,owner) {
  if(!messaging)return;
  const rows=await cachedRead(pushDevices,schoolId,()=>db.collection('managed_notification_devices').where('schoolId','==',schoolId).get());
  const tokens=[...new Set(rows.docs.filter(d=>d.data().schoolId===schoolId&&d.data().expiresAt>now()&&(!owner||(d.data().personId===owner.personId&&d.data().role===owner.role))).map(d=>unprotect(d.data().token,encryptionKey)))];
  for(let offset=0;offset<tokens.length;offset+=500)
   {
    const sent=await messaging.sendEachForMulticast({tokens:tokens.slice(offset,offset+500),data:{schoolId,type:notice?'school_notice':'school_sync',operationId,...(notice?{noticeId:operationId}:{})},android:{priority:'high'}});
    if(sent?.failureCount>0)try{pushDiagnostics({event:'managed_push_hint_failure',code:'FCM_PARTIAL_FAILURE',count:sent.failureCount});}catch{}
   }
 }

 async function notifyMobileNoticeRecipients(schoolId,noticeId,personIds){
  if(!messaging||!Array.isArray(personIds)||!personIds.length)return;
  const recipients=new Set(personIds.filter(id=>typeof id==='string'&&id.length>0));
  if(!recipients.size)return;
  const rows=await cachedRead(pushDevices,schoolId,()=>db.collection('managed_notification_devices').where('schoolId','==',schoolId).get());
  const tokens=[];
  for(const doc of rows.docs){
   const device=doc.data();
   if(device.schoolId!==schoolId||device.role!=='student'||device.expiresAt<=now()||!recipients.has(device.personId))continue;
   const token=unprotect(device.token,encryptionKey);
   if(typeof token==='string'&&token.length>=20)tokens.push(token);
  }
  const unique=[...new Set(tokens)];
  if(!unique.length)return;
  const jobRef=db.doc('managed_mobile_notice_jobs/'+hash(schoolId+'/'+noticeId));
  const claim=await db.runTransaction(async tx=>{
   const snap=await tx.get(jobRef),old=snap.exists?snap.data():{};
   if(old.completed===true||Number(old.leaseUntil||0)>now())return null;
   tx.set(jobRef,{schoolId,noticeId,leaseUntil:now()+60000,totalDevices:unique.length,updatedAt:now()},{merge:true});
   return new Set(Array.isArray(old.sentTokenHashes)?old.sentTokenHashes:[]);
  });
  if(claim===null)return;
  const pending=unique.filter(token=>!claim.has(hash(token)));
  if(!pending.length){await jobRef.set({completed:true,leaseUntil:0,updatedAt:now()},{merge:true});return;}
  const sent=new Set(claim);
  try{
   for(let offset=0;offset<pending.length;offset+=500){
    const batch=pending.slice(offset,offset+500);
    const result=await messaging.sendEach(batch.map(token=>({token,data:{schoolId,type:'school_notice',noticeId},android:{priority:'high',ttl:'86400s'}})));
    result.responses.forEach((response,index)=>{if(response.success)sent.add(hash(batch[index]));});
    await jobRef.set({sentTokenHashes:[...sent],completed:sent.size>=unique.length,leaseUntil:0,totalDevices:unique.length,updatedAt:now()},{merge:true});
    if(result.failureCount>0)try{pushDiagnostics({event:'managed_mobile_notice_partial_failure',code:'FCM_PARTIAL_FAILURE',count:result.failureCount});}catch{}
   }
  }catch(error){
   await jobRef.set({leaseUntil:0,updatedAt:now(),lastFailureCode:error?.code||'FCM_UNAVAILABLE'},{merge:true});
   throw error;
  }
 }
 async function notifyClassAttendance(schoolId,operationId,request){
  if(!messaging)return;
  const admission=request?.classAdmission;
  if(!admission||admission.schoolId!==schoolId||!Array.isArray(admission.marks)||!Array.isArray(admission.roster))return;
  const statusByPerson=new Map();
  for(const mark of admission.marks){
   if(!Array.isArray(mark)||mark.length!==3||typeof mark[1]!=='string'||!['present','absent','leave'].includes(mark[2]))return;
   statusByPerson.set(mark[1],mark[2]);
  }
  const nameByPerson=new Map(admission.roster.filter(row=>typeof row.personId==='string').map(row=>[row.personId,String(row.name||'Student')]));
  const rows=await cachedRead(pushDevices,schoolId,()=>db.collection('managed_notification_devices').where('schoolId','==',schoolId).get());
  const messages=[];
  for(const doc of rows.docs){
   const device=doc.data();
   if(device.schoolId!==schoolId||device.role!=='student'||device.expiresAt<=now()||!statusByPerson.has(device.personId))continue;
   const token=unprotect(device.token,encryptionKey);
   if(typeof token!=='string'||token.length<20)continue;
   messages.push({
    token,
    data:{
     schoolId,type:'attendance_status',operationId,personId:device.personId,
     attendanceStatus:statusByPerson.get(device.personId),
     attendanceDate:String(admission.day||''),
     studentName:nameByPerson.get(device.personId)||'Student',
     classId:String(admission.classId||'')
    },
    android:{priority:'high',ttl:'86400s'}
   });
  }
  if(!messages.length)return;
  const jobRef=db.doc('managed_attendance_notification_jobs/'+hash(schoolId+'/'+operationId));
  const sentHashes=await db.runTransaction(async tx=>{
   const snap=await tx.get(jobRef),old=snap.exists?snap.data():{};
   if(old.completed===true||Number(old.leaseUntil||0)>now())return null;
   tx.set(jobRef,{schoolId,operationId,leaseUntil:now()+60000,totalDevices:messages.length,updatedAt:now()},{merge:true});
   return new Set(Array.isArray(old.sentTokenHashes)?old.sentTokenHashes:[]);
  });
  if(sentHashes===null)return;
  const pending=messages.filter(message=>!sentHashes.has(hash(message.token)));
  if(!pending.length){
   await jobRef.set({completed:true,leaseUntil:0,updatedAt:now()},{merge:true});
   return;
  }
  try{
   const next=new Set(sentHashes);
   for(let offset=0;offset<pending.length;offset+=500){
    const batch=pending.slice(offset,offset+500);
    const result=await messaging.sendEach(batch);
    result.responses.forEach((response,index)=>{
     if(response.success||['messaging/registration-token-not-registered','messaging/invalid-registration-token'].includes(response.error?.code))
      next.add(hash(batch[index].token));
    });
    await jobRef.set({sentTokenHashes:[...next],completed:false,leaseUntil:now()+60000,totalDevices:messages.length,updatedAt:now()},{merge:true});
    if(result.failureCount>0)try{pushDiagnostics({event:'managed_attendance_notification_partial_failure',code:'FCM_PARTIAL_FAILURE',count:result.failureCount});}catch{}
   }
   if(!messages.every(message=>next.has(hash(message.token))))throw Error('Attendance push delivery remains incomplete');
   await jobRef.set({completed:true,leaseUntil:0,updatedAt:now()},{merge:true});
  }catch(error){
   await jobRef.set({leaseUntil:0,updatedAt:now(),lastFailureCode:error?.code||'FCM_UNAVAILABLE'},{merge:true});
   throw error;
  }
 }

 // Bounded immutable-version media lane. Metadata/record requests never wait
 // behind these full provider reads. Cached bytes are private to school+version.
 const binaryParts=new Map(),binaryFlights=new Map();let binaryCacheBytes=0;
 async function binaryBytes(m,b){
  const result=await signed(m,{action:'managed_binary_download',fileId:b.fileId,expectedSha256:b.expectedSha256,expectedVersion:b.expectedVersion});
  if(result.binaryDownloadVersion!==1||result.fileId!==b.fileId||result.sha256!==b.expectedSha256||result.version!==b.expectedVersion||typeof result.base64!=='string'||result.base64.length>28*1024*1024||!Number.isSafeInteger(result.sizeBytes)||result.sizeBytes<1||result.sizeBytes>20*1024*1024)fail(502,'Unverified binary download','BINARY_DOWNLOAD_UNVERIFIED');
  const bytes=Buffer.from(result.base64,'base64');
  if(bytes.length!==result.sizeBytes||createHash('sha256').update(bytes).digest('hex')!==b.expectedSha256)fail(502,'Binary content verification failed','BINARY_DOWNLOAD_UNVERIFIED');
  return {bytes,fileId:b.fileId,sha256:b.expectedSha256,version:b.expectedVersion,sizeBytes:bytes.length};
 }
 async function rangedBinary(m,b){
  const key=hash(JSON.stringify([m.schoolId,b.fileId,b.expectedSha256,b.expectedVersion]));
  for(const [id,item] of binaryParts)if(item.expiresAt<=now()){binaryCacheBytes-=item.bytes.length;binaryParts.delete(id);}
  if(binaryParts.has(key))return binaryParts.get(key);
  if(binaryFlights.has(key))return binaryFlights.get(key);
  if(binaryFlights.size>=2)fail(503,'Media lane busy; retained transfer may retry','MEDIA_BACKPRESSURE');
  const promise=(async()=>{
   const item=await binaryBytes(m,b);
   while(binaryCacheBytes+item.bytes.length>24*1024*1024&&binaryParts.size){const id=binaryParts.keys().next().value;binaryCacheBytes-=binaryParts.get(id).bytes.length;binaryParts.delete(id);}
   const cached={...item,expiresAt:now()+120000};binaryParts.set(key,cached);binaryCacheBytes+=item.bytes.length;return cached;
  })();binaryFlights.set(key,promise);
  try{return await promise;}finally{if(binaryFlights.get(key)===promise)binaryFlights.delete(key);}
 }
 const pairingTickets=new Map();
 function presence(m,access){
  if(!access.allowed||access.status!=='trial'&&!access.activated)return undefined;
  if(!/^[a-f0-9]{64}$/i.test(encryptionKey||''))return undefined;
  const value=Buffer.from(JSON.stringify({purpose:'windows-presence',schoolId:m.schoolId,uid:m.uid,expiresAt:Math.min(access.expiresAt,now()+900000)})).toString('base64url');
  return value+'.'+createHmac('sha256',encryptionKey).update(value).digest('hex');
 }
 function verifiedPresence(value){
  if(typeof value!=='string'||value.length>1000||!encryptionKey)fail(401,'School presence verification required');
  const parts=value.split('.');
  if(parts.length!==2||!/^[a-f0-9]{64}$/.test(parts[1]))fail(401,'School presence verification required');
  const expected=createHmac('sha256',encryptionKey).update(parts[0]).digest();
  if(!timingSafeEqual(expected,Buffer.from(parts[1],'hex')))fail(401,'School presence verification required');
  let data;try{data=JSON.parse(Buffer.from(parts[0],'base64url').toString());}catch{fail(401,'School presence verification required');}
  if(data.purpose!=='windows-presence'||!SCHOOL.test(data.schoolId)||typeof data.uid!=='string'||data.expiresAt<=now()||data.expiresAt>now()+900000)fail(401,'School presence verification required');
  return data;
 }
 async function user(req){const token=String(req.headers.authorization||'').match(/^Bearer (.+)$/)?.[1];if(!token)fail(401,'School login required');try{return await auth.verifyIdToken(token,true);}catch{fail(401,'Login expired or disabled');}}
 async function developer(req){const u=await user(req),m=await db.doc('school_memberships/'+u.uid).get();if(m.exists||!(u.developer===true||(u.admin===true&&!u.schoolId)))fail(403,'Developer access required');return u;}
 async function identity(req,expected){const u=await user(req),m=await db.doc('school_memberships/'+u.uid).get();if(!m.exists&&db.wasLegacyQuotaBlocked?.('school_memberships/'+u.uid))fail(429,'Existing school migration is waiting for Firebase quota reset; retry shortly or create a new school.','LEGACY_FIRESTORE_QUOTA_WAIT');if(!m.exists||m.data().managed!==true||m.data().active!==true||m.data().role!=='school_admin')fail(403,'Managed school login is inactive');const id=m.data().schoolId;if(!SCHOOL.test(id)||expected&&expected!==id)fail(403,'Another school is not accessible');const e=await db.doc('school_entitlements/'+id).get();if(!e.exists||e.data().active!==true||e.data().blocked===true)fail(403,'School is blocked or disabled');if(Number(e.data().sessionValidAfter||0)>Number(u.auth_time||0))fail(401,'Sign in again');const entitlement={...e.data()};
 if(entitlement.status!=='trial'&&entitlement.licenseHash){const licence=await db.doc('platform_license_status/'+entitlement.licenseHash).get();if(!licence.exists||licence.data().schoolId!==id||licence.data().revoked!==false){entitlement.expiresAt=0;}else{const end=licence.data().expiresAt;entitlement.expiresAt=typeof end?.toMillis==='function'?end.toMillis():Number(end||0);}}
 return {uid:u.uid,schoolId:id,entitlement,authenticatedAt:Number(u.auth_time)*1000};}
 // Add-on policy is central and independent of the template catalog. Read
 // global policy live, not via a cached school overview or an editable record.
 const templateGlobalRef=db.doc('platform_feature_controls/templateforge');
 const templateRevision=v=>Number.isSafeInteger(v)&&v>=0?v:0;
 function templateGlobal(s){const v=s.data()||{};return {uploadEnabled:v.uploadEnabled!==false,revision:templateRevision(v.revision)};}
 function templateSchool(e){return {enabled:e?.customTemplateForgeEnabled===true,revision:templateRevision(e?.customTemplateForgeRevision)};}
 async function templatePolicy(m){
  const global=templateGlobal(await templateGlobalRef.get()),school=templateSchool(m.entitlement);
  const t=now();
  return {success:true,schoolId:m.schoolId,uid:m.uid,customTemplates:school.enabled,
   uploadEnabled:global.uploadEnabled,schoolRevision:school.revision,globalRevision:global.revision,
   serverTime:t,expiresAt:Math.min(t+86400000,lease(m).expiresAt)};
 }
 async function requireTemplateUpload(m){
  const policy=await templatePolicy(m);
  if(!policy.customTemplates)fail(403,'Custom TemplateForge is not activated for this school','TEMPLATE_FEATURE_LOCKED');
  if(!policy.uploadEnabled)fail(503,'TemplateForge uploads are under maintenance. Existing templates remain available.','TEMPLATE_UPLOAD_MAINTENANCE');
  return policy;
 }
 // Canonical template artwork already uses this reserved upload namespace.
 function isTemplateUpload(b){return typeof b.name==='string'&&/^school_template_/i.test(b.name);}
 // Do not let a generic media filename and ordinary record write bypass
 // the upload switch. Existing immutable assets may be replayed unchanged;
 // selection of an existing layout remains independent of global maintenance.
 // Use the authoritative record owner (Drive or Cloudflare live) and leave
 // the existing record/field CAS checks in charge of concurrent writes.
 async function guardTemplateManifest(m,op){
  if(op.collection!=='school_settings'||op.id!=='document_templates'||
     !['write','recover'].includes(op.operation))return;
  const patch=op.data?._syncFieldPatch;
  const values=patch?patch.set:op.data;
  if(!values||typeof values!=='object'||Array.isArray(values))return;
  for(const kind of ['studentId','teacherId','otherStaffId']){
   const selected=values[kind];
   if(typeof selected==='string'&&selected.startsWith('manifest:gid-'))
    await globalIdCards.protectSchoolSelection(kind,selected.slice('manifest:'.length));
  }
  const assets=['templateAssets','templateAssetLatest'];
  const kinds=['receipt','reportCard','payslip'];
  const changes=assets.filter(k=>Object.hasOwn(values,k));
  const selections=kinds.filter(k=>typeof values[k]==='string'&&values[k].startsWith('imported:'));
  if(!changes.length&&!selections.length)return;
  const policy=await templatePolicy(m);
  if(policy.customTemplates&&policy.uploadEnabled)return;
  const reply=await signed(m,{action:'managed_records',operation:'read',
    collection:'school_settings',id:'document_templates',syncProtocol:2,
    ...(op.liveProtocol===1?{liveProtocol:1}:{})});
  if(reply?.success!==true||reply.schoolId!==m.schoolId||
     reply.syncProtocol!==2||reply.pointRead!==true||
     !reply.records||typeof reply.records!=='object'||Array.isArray(reply.records))
   fail(503,'Template catalog verification is pending; existing changes retained','TEMPLATE_CATALOG_UNVERIFIED');
  const current=reply.records.document_templates||{};
  if(current.schoolId&&current.schoolId!==m.schoolId)
   fail(502,'Template catalog belongs to a different school','TEMPLATE_CATALOG_UNVERIFIED');
  const base=current._syncDeleted===true?{}:current;
  if(changes.some(k=>!isDeepStrictEqual(values[k],base[k])))
   fail(policy.customTemplates?503:403,
    policy.customTemplates?'TemplateForge uploads are under maintenance. Existing templates remain available.':'Custom TemplateForge is not activated for this school',
    policy.customTemplates?'TEMPLATE_UPLOAD_MAINTENANCE':'TEMPLATE_FEATURE_LOCKED');
  for(const kind of selections){
   if(!policy.customTemplates&&values[kind]!==base[kind])
    fail(403,'Custom TemplateForge is not activated for this school','TEMPLATE_FEATURE_LOCKED');
   if(policy.customTemplates&&values[kind]!==base[kind]){
    const selected=values[kind].slice('imported:'.length),catalog=base.templateAssets?.[kind];
    const candidates=catalog?.version===1||catalog?.version===2?[catalog]:
      catalog&&typeof catalog==='object'?Object.values(catalog):[];
    if(!candidates.some(asset=>asset&&asset.approved===true&&asset.schoolId===m.schoolId&&
       asset.kind===kind&&(asset.templateId||asset.sourceHash)===selected)||
       base['templateDeleted_'+kind+'_'+selected]===true||
       base['templateArchived_'+kind+'_'+selected]===true)
     fail(409,'Select an existing verified template during maintenance','TEMPLATE_SELECTION_UNVERIFIED');
   }
  }
 }
 function lease(m){const e=m.entitlement,t=now(),paid=e.status!=='trial',start=Number(e.startsAt||0),end=Number(e.expiresAt||0);return {success:true,managed:true,schoolId:m.schoolId,uid:m.uid,projectId,serverTime:t,activated:e.activated===true,expiresAt:end,allowed:start<=t&&end>t,status:start>t?'pending':end>t?(paid?'licensed':'trial'):'expired'};}
 // Context is attached only after identity/entitlement verification, never from
 // an unauthenticated request's schoolId or arbitrary Script response.
 const syncEvidenceWrites=new Map();
 async function saveSyncEvidence(schoolId,evidence){
  const signature=JSON.stringify([evidence.outcome,evidence.stage,evidence.protocol??null,evidence.code??null]);
  const prior=syncEvidenceWrites.get(schoolId);if(prior&&prior.signature===signature&&now()-prior.at<60000)return;
  // Monitoring is best-effort; its failure never reverses a verified storage ACK.
  try{
   await db.doc('platform_schools/'+schoolId).update({syncServerEvidence:{version:1,observedAt:now(),...evidence}});
   if(syncEvidenceWrites.size>=1000)syncEvidenceWrites.delete(syncEvidenceWrites.keys().next().value);
   syncEvidenceWrites.set(schoolId,{at:now(),signature});
  }catch(_){}
 }
 async function cascadeDeleteHints(school,request,ack){
  // Google deleted original and linked records in multiple Sheet collections.
  // Waking only the parent causes other Windows PCs, Android and website
  // readers to retain stale document/fee/attendance views until a slow poll.
  // Publish only the proven affected collections, AFTER Drive and Firebase
  // finish. A failing hint cannot reverse a permanent provider ACK.
  if(request?.action!=='managed_records'||request.operation!=='delete'||
     ack?.deleteEverywhereVersion!==1||ack.driveDeletionComplete!==true||
     ack.firebaseDeletionComplete!==true||!Array.isArray(ack.deletionTargets))
    return;
  const children=new Set();
  for(const target of ack.deletionTargets){
   if(target?.collection!==request.collection&&COLLECTIONS.has(target?.collection))
    children.add(target.collection);
  }
  if(children.size)await changeHint(school,[...children],request.id);
 }
 async function deliveryBudget(work,millis=1000){let timer;try{return await Promise.race([work,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Object.assign(Error('Notification recovery storage unavailable; retry'),{status:503,code:'SYNC_DELIVERY_BUSY',publicMessage:true})),millis);})]);}finally{clearTimeout(timer);}}
 async function signed(m,body){
  if(body.action==='managed_records'&&body.operation==='delete'&&body.deleteEverywhereVersion===1){
   const capability=await cachedRead(uploadCapabilities,m.schoolId,()=>signedRequest(m,{action:'managed_health'}));
   if(capability.deleteEverywhereVersion!==1)fail(412,'Update the school Script before deleting all cloud copies','DELETE_EVERYWHERE_UPGRADE_REQUIRED');
  }

  if(liveSync.enabled(m.schoolId)&&body.action==='managed_records'&&body.collection==='school_settings'&&body.id==='staff_payroll_directory'){
   if(body.operation==='read')return signedRequest(m,body);
   const result=await personLifecycle.execute(m.schoolId,body);invalidate(m.schoolId);await changeHint(m.schoolId,'school_settings',body.id);return result;
  }
  if(liveSync.enabled(m.schoolId)&&body.action==='managed_records'&&require('./live-sync').COLLECTIONS.has(body.collection)){
   const state=await liveMigration.state(m.schoolId,body.collection);
   if(state==='active'){
    const result=await liveGateway.records(m.schoolId,body,record=>signedRequest(m,record));
    if(body.operation!=='read'){invalidate(m.schoolId);await changeHint(m.schoolId,body.collection,body.id);}
    return result;
   }
   if(state==='rolling_back')fail(503,'Verified rollback is pending; saved changes are retained','LIVE_ROLLBACK_PENDING');
  }
  // Pure shape rejection cannot leave an uncertain provider-write admission.
  if(liveSync.enabled(m.schoolId)&&personLifecycle.handled(body))personLifecycle.validate(m.schoolId,body);
  return liveSync.enabled(m.schoolId)?liveMigration.legacy(m.schoolId,body,()=>signedLegacy(m,body)):signedLegacy(m,body);
 }
 async function reconcileAdmission(m,limit=1){
  return require('./live-sync-reconciliation').createLiveReconciliation({db,now,readLiveReceipt:(school,operationId)=>liveSync.command(school,{command:'operationReceipt',operationId}),readDrive:(school,body)=>signedRequest({...m,schoolId:school},body),
   readEdgeReceipt:(school,binding)=>cloudflareSync.rpc(school,'records',{
    command:'status',id:hash(JSON.stringify([school,'managed_records',
     [binding.collection,binding.id,binding.operationId]])),
   }),
   readNoticeReceipt:async(school,operationId)=>({schoolId:school,lane:'notices',job:await cloudflareSync.rpc(school,'notices',{command:'get',id:hash(JSON.stringify([school,operationId]))})})}).reconcile(m.schoolId,{limit});
 }
 async function signedLegacy(m,body){
  const directNotice=body.collection==='school_notices'&&liveSync.enabled(m.schoolId)&&await liveMigration.rolledBack(m.schoolId,'school_notices');
  if(liveSync.enabled(m.schoolId)&&personLifecycle.handled(body)){
   const result=await personLifecycle.execute(m.schoolId,body);invalidate(m.schoolId);await changeHint(m.schoolId,body.collection,body.id);
   if(body.collection==='students_directory'&&body.operation==='delete')await changeHint(m.schoolId,[...COLLECTIONS].filter(collection=>collection!=='backups'&&collection!=='students_directory'));
   if(body.collection==='teachers_directory'&&(body.operation==='delete'||body.data?.active===false||body.data?._syncFieldPatch?.set?.active===false))await changeHint(m.schoolId,['documents','teacher_schedules']);
   return result;
  }
  if(allEdge(m.schoolId)&&m.edgeDeliveryVersion===1){
   if(body.action==='managed_records'&&body.collection!=='school_notices'&&['write','delete'].includes(body.operation)){
     if(liveSync.enabled(m.schoolId)){
      if(domainDelivery.handles(body))return domainDelivery.submit(m.schoolId,body);
      if(['documents','student_scan_index'].includes(body.collection))await domainDelivery.assertChildGeneration(m.schoolId,body);
     }
     return edgeDelivery.record(m.schoolId,body,record=>signedRequest(m,record));
    }
   if(body.action==='managed_records_batch'&&body.operations?.some(op=>['fee_payments','fee_ledger'].includes(op?.collection)&&op?.data?.feeBillingPolicyVersion===1))
     fail(409,'Versioned fee records cannot use a partial-ack batch','FEE_CLOUDFLARE_VALIDATION_REQUIRED');
    if(body.action==='managed_records_batch')return edgeDelivery.record(m.schoolId,body,record=>signedRequest(m,record));
   if(['managed_upload_resumable','managed_upload'].includes(body.action)){
    // The *entire* resumable session must use the same durable Cloudflare
    // lane. An old Script-only begin followed by an edge part splits offset
    // ownership and leaves orphaned media; fail closed for opted-in edge
    // sessions unless the current school Script has proven upload support.
    const capability=await cachedRead(uploadCapabilities,m.schoolId,()=>signedRequest(m,{action:'managed_health'}),300000);
    if(capability.storageReady===true&&capability.uploadResumableVersion===1&&capability.schoolId===m.schoolId)
     return body.action==='managed_upload_resumable'?edgeDelivery.file(m.schoolId,body):edgeDelivery.wholeFile(m.schoolId,body);
    if(body.action==='managed_upload_resumable')fail(503,'Cloudflare file staging requires a verified school Script provider','EDGE_UPLOAD_PROVIDER_UNVERIFIED');
    // A non-resumable legacy file may still be sent directly to the owner's
    // Script; never hand a staged part to a different durable upload owner.
   }
  }

  if(!directNotice&&edgeEnabled(m.schoolId)&&body.action==='managed_records'&&body.collection==='school_notices'&&body.operation!=='read'&&(body.syncProtocol!==2||!['write','delete'].includes(body.operation)))fail(409,'Cloudflare notice writes require versioned sync','SYNC_PROTOCOL_REQUIRED');
  if(!directNotice&&edgeEnabled(m.schoolId)&&body.action==='managed_records'&&body.collection==='school_notices'&&body.syncProtocol===2&&['read','write','delete'].includes(body.operation)){
   if(body.operation!=='read'){const ack=await cloudflareSync.writeNotice(m.schoolId,body,()=>noticeBaseline(m.schoolId));invalidate(m.schoolId);await changeHint(m.schoolId,'school_notices',body.id);return ack;}
   const state=await cloudflareSync.notices(m.schoolId,()=>noticeBaseline(m.schoolId));const records=body.id?{...(state.records[body.id]?{[body.id]:state.records[body.id]}:{})}:state.records;return {success:true,schoolId:m.schoolId,syncProtocol:2,collectionRevision:state.revision,records:body.knownRevision===state.revision?{}:records,...(body.id?{pointRead:true}:{}),...(body.knownRevision===state.revision?{unchanged:true}:{}),cloudflareAccepted:true};
  }
  const ticket=await deliveryBudget(syncDelivery.prepare(m.schoolId,body));
  try{const result=await signedRequest(m,body);
   if(body.action==='managed_health'){
    if(uploadCapabilities.size>=5000)uploadCapabilities.delete(uploadCapabilities.keys().next().value);
    uploadCapabilities.set(m.schoolId,{promise:Promise.resolve(result),until:now()+300000});
   }
   if(['managed_records','managed_delta','managed_mobile'].includes(body.action)){
    const ack=body.action==='managed_records'&&body.operation!=='read'&&result.syncProtocol===2&&typeof result.recordRevision==='string'&&result.recordRevision.length>0;
    await saveSyncEvidence(m.schoolId,{outcome:ack?'durable_ack':'verified_response',stage:body.action,protocol:result.syncProtocol===2?2:1});
   }
   if(body.action==='managed_records'&&body.operation!=='read'&&result.syncProtocol===2&&typeof result.recordRevision==='string'&&result.recordRevision){invalidate(m.schoolId);if(ticket){await deliveryBudget(syncDelivery.committed(ticket,result.recordRevision)).catch(()=>{});}else await changeHint(m.schoolId,body.collection,body.id);}
   if(body.action==='managed_records'&&body.operation==='delete'&&result.syncProtocol===2&&
      result.deleteEverywhereVersion===1&&result.driveDeletionComplete===true&&result.firebaseDeletionComplete===true)
     await cascadeDeleteHints(m.schoolId,body,result);
   else if(!ticket&&body.action==='managed_records'&&body.collection==='students_directory'&&body.operation==='delete'&&result.syncProtocol===2&&typeof result.recordRevision==='string'&&result.recordRevision)
     await changeHint(m.schoolId,[...COLLECTIONS].filter(c=>c!=='backups'&&c!=='students_directory'));
   if(body.action==='managed_recycle'&&body.operation==='restore')await changeHint(m.schoolId,[...COLLECTIONS].filter(c=>c!=='backups'));
   return result;
  }catch(error){
   if(ticket && error.code==='RECORD_REVISION_CONFLICT')await syncDelivery.rejected(ticket).catch(()=>{});
   if(['managed_records','managed_delta','managed_mobile'].includes(body.action))await saveSyncEvidence(m.schoolId,{outcome:'failed',stage:body.action,code:
     ['RECORD_REVISION_CONFLICT','OPERATION_ID_CONFLICT','SCRIPT_TIMEOUT','SCRIPT_PERMISSION_DENIED','SCRIPT_QUOTA_EXCEEDED','SCRIPT_HTTP_ERROR','SCRIPT_IDENTITY_MISMATCH','SCRIPT_TRANSPORT_ERROR','SCRIPT_RESPONSE_READ_FAILED','SCRIPT_OPERATION_FAILED','SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW','SCRIPT_DELETE_ARCHIVE_SCAN_REVIEW','SCRIPT_DELETE_ARCHIVE_GENERATION_REVIEW'].includes(error.code)?error.code:'SCRIPT_UNVERIFIED'});
   if((error.status===409&&['RECORD_REVISION_CONFLICT','OPERATION_ID_CONFLICT','SCHOOL_STORAGE_NOT_CONNECTED'].includes(error.code))||([503,504].includes(error.status)&&['SCRIPT_TRANSPORT_ERROR','SCRIPT_RESPONSE_READ_FAILED','SCRIPT_TIMEOUT'].includes(error.code))){
    error.syncDiagnostic={schoolId:m.schoolId,syncProtocol:body.syncProtocol===2?2:1,
     ...(typeof body.operationId==='string'&&/^[A-Za-z0-9_-]{16,100}$/.test(body.operationId)?{operationId:body.operationId}:{}),
     ...(error.scriptTransport?{scriptStage:error.scriptTransport.stage,transportKind:error.scriptTransport.kind}:{})};
   }
   throw error;
  }
 }
 // Classify only the network/stream boundary, never arbitrary application or
 // authentication errors. No request is retried here: the durable client keeps
 // its operation ID and revision protection after an uncertain response.
 function scriptTransportFailure(error,stage) {
  const timeout=['AbortError','TimeoutError'].includes(error?.name);
  const cause=error?.cause?.code;
  const kind=timeout?'timeout':['ECONNRESET','EPIPE','UND_ERR_SOCKET'].includes(cause)?'socket':
   ['ENOTFOUND','EAI_AGAIN'].includes(cause)?'dns':
   ['ECONNREFUSED','UND_ERR_CONNECT_TIMEOUT'].includes(cause)?'connection':'other';
  const e=new Error('School script transport did not complete. Pending data is retained; retry the same operation.');
  Object.assign(e,{status:timeout?504:503,code:timeout?'SCRIPT_TIMEOUT':stage==='response'?'SCRIPT_RESPONSE_READ_FAILED':'SCRIPT_TRANSPORT_ERROR',publicMessage:true,
   scriptTransport:{stage,kind}});throw e;
 }
 async function fetchScript(url,options,stage='request') {
  try{return await fetchImpl(url,options);}catch(error){scriptTransportFailure(error,stage);}
 }
 async function readScript(response) {
  try{return await response.text();}catch(error){scriptTransportFailure(error,'response');}
 }
 if(!googleQuotaScopes||Array.isArray(googleQuotaScopes)||typeof googleQuotaScopes!=='object'||Object.entries(googleQuotaScopes).some(([school,owner])=>!SCHOOL.test(school)||typeof owner!=='string'||!/^[a-f0-9]{64}$/.test(owner)))throw Error('Invalid trusted Google quota scopes');
 const googlePressure=createProviderPressure({now,journal:providerPressureJournal,isQuotaError:error=>error?.code==='SCRIPT_QUOTA_EXCEEDED'});
 // Called only after authenticating the failed same-school Script response.
 // Notice write CAS/operation conflicts occur before its canonical row write;
 // delete/cascade and other collection failures remain uncertain.
 function rejectSignedRecord(school,body,code,message){
  try{fail(409,message,code);}catch(error){
   throw require('./live-sync-rejection').markNoticeRejection(error,school,body);
  }
 }
 async function signedRequest(m,body){return googlePressure.run(googleQuotaScopes[m.schoolId]||m.schoolId,'SCRIPT_QUOTA_EXCEEDED',()=>signedRequestRaw(m,body));}
 async function readDocumentTemplateSelection(schoolId){
     const record={action:'managed_records',operation:'read',collection:'school_settings',
      id:'document_templates',syncProtocol:2,liveProtocol:1};
     const member={schoolId};
     if(liveSync.enabled(schoolId)){
      const state=await liveMigration.state(schoolId,'school_settings');
      if(state==='active')return liveGateway.records(schoolId,record,body=>signedRequest(member,body));
      if(state==='rolling_back'||state==='preparing')fail(503,'School selection authority is changing');
     }
     // Legacy Script point reads do not need the live transport flag.
     // Older Script deployments can return a complete collection instead;
     // accept only an explicitly complete verified record map, never a
     // partial response or a stale Drive backup of an active live owner.
     const {liveProtocol,...legacy}=record;
     const reply=await signedRequest(member,legacy);
     if(reply.pointRead===true)return reply;
     if(reply.success===true&&reply.schoolId===schoolId&&reply.syncProtocol===2&&
        typeof reply.collectionRevision==='string'&&!reply.unchanged&&!reply.partial&&
        !reply.partialRecords&&!reply.missingRecords?.length&&reply.records&&
        typeof reply.records==='object'&&!Array.isArray(reply.records)&&
        Object.hasOwn(reply.records,'document_templates')){
       return {...reply,pointRead:true,records:{document_templates:reply.records.document_templates}};
     }
     return reply;
 }
 async function signedRequestRaw(m,body){const started=performance.now();const s=await cachedRead(storageStates,m.schoolId,()=>db.doc('school_storage_private/'+m.schoolId).get());if(!s.exists||s.data().ready!==true)fail(409,'Developer must connect this school Apps Script first','SCHOOL_STORAGE_NOT_CONNECTED');const c=s.data();
  if(c.mode==='oauth_drive'&&c.refreshToken){
   const driveStarted=performance.now();
   const out=await oauthDriveStorage.execute({schoolId:m.schoolId,refreshToken:unprotect(c.refreshToken,encryptionKey),rootFolderId:c.rootFolderId||'',googleEmail:c.googleEmail||'',body,lease:m.entitlement?lease(m):null});
   const verified={...out,syncTiming:{brokerPreparationMillis:Math.round(driveStarted-started),scriptRoundTripMillis:Math.round(performance.now()-driveStarted)}};
   return body.action==='managed_records'&&body.operation==='delete'&&body.deleteEverywhereVersion===1?await deleteEverywhere.finish(m.schoolId,body,verified):verified;
  }
  const payload=JSON.stringify(body),timestamp=now(),nonce=randomBytes(24).toString('hex'),signature=createHmac('sha256',unprotect(c.secret,encryptionKey)).update(m.schoolId+'\n'+timestamp+'\n'+nonce+'\n'+payload).digest('hex');let url=scriptUrl(c.url);const scriptStarted=performance.now(),scriptSignal=AbortSignal.timeout(90000);let response=await fetchScript(url,{method:'POST',redirect:'manual',headers:{'Content-Type':'application/json'},body:JSON.stringify({schoolId:m.schoolId,timestamp,nonce,payload,signature}),signal:scriptSignal});const redirects=new Set([301,302,303,307,308]),seen=new Set();let hops=0;while(redirects.has(response.status)){if(hops++>=5)fail(502,'School script redirect limit exceeded','SCRIPT_REDIRECT_LIMIT');let target;try{const location=response.headers.get('location');if(!location)throw Error();target=new URL(location,url);}catch{fail(502,'School script redirect rejected','SCRIPT_REDIRECT_REJECTED');}if(target.protocol!=='https:'||target.hostname!=='script.googleusercontent.com'||target.username||target.password||target.port)fail(502,'School script redirect rejected','SCRIPT_REDIRECT_REJECTED');if(seen.has(target.href))fail(502,'School script redirect limit exceeded','SCRIPT_REDIRECT_LIMIT');seen.add(target.href);url=target.href;response=await fetchScript(url,{method:'GET',redirect:'manual',signal:scriptSignal},'redirect');}if(response.status===429)throw quotaError('SCRIPT_QUOTA_EXCEEDED',retryAfterMillis(response.headers?.get('retry-after'),now())||60000);if(!response.ok)fail(502,'School script request failed','SCRIPT_HTTP_ERROR');const raw=await readScript(response);if(raw.length>30*1024*1024)fail(502,'School script response is too large');let out;try{out=JSON.parse(raw);}catch{fail(502,'School script returned invalid JSON','SCRIPT_INVALID_RESPONSE');}if(!out||typeof out!=='object'||Array.isArray(out))fail(502,'School script returned an invalid signed response; pending changes are retained','SCRIPT_INVALID_RESPONSE');if(!Object.hasOwn(out,'schoolId'))fail(502,'School script did not return an authenticated school identity; pending changes are retained','SCRIPT_SIGNED_RESPONSE_UNVERIFIED');if(out.schoolId!==m.schoolId)fail(502,'School script identity or operation failed','SCRIPT_IDENTITY_MISMATCH');if(out.success!==true){if(!out.code&&typeof out.message==='string'){if(/quota|too many times|limit exceeded/i.test(out.message))out.code='SCRIPT_QUOTA_EXCEEDED';else if(/lock|timed out|timeout/i.test(out.message))out.code='SCRIPT_TIMEOUT';}if(out.code==='SCRIPT_QUOTA_EXCEEDED')fail(429,'Google school storage quota is temporarily exceeded; pending changes are retained','SCRIPT_QUOTA_EXCEEDED');if(out.code==='SCRIPT_TIMEOUT')fail(504,'School storage is busy; retry Sync. Existing data and pending changes are retained','SCRIPT_TIMEOUT');if(['SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW','SCRIPT_DELETE_ARCHIVE_SCAN_REVIEW','SCRIPT_DELETE_ARCHIVE_GENERATION_REVIEW'].includes(out.code))fail(409,'School delete archive requires verified owner review; original data and operation are retained',out.code);if(['SCRIPT_SHEET_RECOVERY_REQUIRED','SCRIPT_STUDENT_PARENT_PENDING','SCRIPT_DELETE_EVERYWHERE_PENDING'].includes(out.code))fail(503,'Verified local Sheet recovery required before editing',out.code);if(out.code==='SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED')fail(409,'External Sheet edit requires review',out.code);if(['SCRIPT_RECOVERY_MISMATCH','SCRIPT_STUDENT_GENERATION_DELETED','SCRIPT_SYNC_STATE_IDENTITY','SCRIPT_SYNC_STATE_UNAVAILABLE'].includes(out.code))fail(409,'School record recovery needs review',out.code);if(['SCRIPT_BLANK_SCHOOL_PROFILE','SCRIPT_EMPTY_PROFILE_OVERWRITE','SCRIPT_INVALID_SYNC_OPERATION'].includes(out.code))fail(422,'School record validation failed; original retained',out.code);if(['SCRIPT_STUDENT_SCAN_LIMIT','SCRIPT_STUDENT_SCAN_REVIEW'].includes(out.code))fail(409,'Student scan inventory exceeds its limit or requires review; original retained',out.code);if(out.code==='SCRIPT_DOCUMENT_REVISION_CONFLICT'||out.message==='Newer cloud document retained; resolve version conflict')fail(409,'Document version conflict; both copies retained','SCRIPT_DOCUMENT_REVISION_CONFLICT');if(out.message==='Student class/section/roll conflict')fail(409,'Student class/section/roll conflict','STUDENT_SLOT_CONFLICT');if(out.message==='Record revision conflict')rejectSignedRecord(m.schoolId,body,'RECORD_REVISION_CONFLICT','Record revision conflict');if(out.message==='Sync operation ID conflict')rejectSignedRecord(m.schoolId,body,'OPERATION_ID_CONFLICT','Sync operation ID conflict');if(body.action==='managed_mobile'&&out.message==='Student attendance is outside the school schedule')fail(400,out.message,'ATTENDANCE_SCHEDULE_CLOSED');const safe=['This QR is invalid or has not synced to this school. Ask the school to sync or regenerate the ID card.','Ask your school to regenerate this ID card.','Class, roll number or date of birth is incorrect','School session expired. Scan your ID again.','School session expired','School login required','School identity mismatch','Date of birth is incorrect','This QR does not belong to the active school','School record or ID card was changed; scan again'];if(body.action==='managed_mobile'&&safe.includes(out.message))fail(403,out.message);const codes={'School data organization in progress; retry Sync. Pending data retained':'SCRIPT_MIGRATION_PENDING','Migration conflict; both versions retained':'SCRIPT_MIGRATION_CONFLICT','Verified school tab is missing; operator recovery required':'SCRIPT_MISSING_MIGRATED_TAB','School record verification failed':'SCRIPT_RECORD_VERIFY_FAILED','Managed storage not prepared':'SCRIPT_STORAGE_NOT_PREPARED'};fail(502,'School script identity or operation failed',codes[out.message]||(['SCRIPT_ROOT_IDENTITY_MISMATCH','SCRIPT_WORKBOOK_IDENTITY_MISMATCH','SCRIPT_WORKBOOK_REVIEW_REQUIRED','SCRIPT_LEGACY_RECORD_REVIEW_REQUIRED','SCRIPT_FOREIGN_RECORD_REJECTED','SCRIPT_INVALID_SYNC_OPERATION','SCRIPT_DOCUMENT_REVISION_REQUIRED','SCRIPT_DOCUMENT_REVISION_CONFLICT','SCRIPT_MIGRATION_CONFLICT','SCRIPT_MISSING_MIGRATED_TAB','SCRIPT_RECORD_VERIFY_FAILED','SCRIPT_STORAGE_NOT_PREPARED','SCRIPT_MIGRATION_PENDING','SCRIPT_PERMISSION_DENIED','SCRIPT_QUOTA_EXCEEDED','SCRIPT_TIMEOUT','SCRIPT_TYPE_ERROR','SCRIPT_PARSE_ERROR'].includes(out.code)?out.code:'SCRIPT_OPERATION_FAILED'));}const verified={...out,syncTiming:{brokerPreparationMillis:Math.round(scriptStarted-started),scriptRoundTripMillis:Math.round(performance.now()-scriptStarted)}};return body.action==='managed_records'&&body.operation==='delete'&&body.deleteEverywhereVersion===1?await deleteEverywhere.finish(m.schoolId,body,verified):verified;}
 async function scriptRequest(url,body){
  let response=await fetchImpl(url,{method:'POST',redirect:'manual',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
  if([301,302,303].includes(response.status)){const target=new URL(response.headers.get('location'));if(target.protocol!=='https:'||target.hostname!=='script.googleusercontent.com'||target.username||target.password)fail(502,'Unexpected script redirect');response=await fetchImpl(target.href,{redirect:'error',signal:AbortSignal.timeout(30000)});}
  if(!response.ok)fail(502,'School script is unavailable');
  const raw=await response.text();if(raw.length>8192)fail(502,'Invalid school script connection response');
  try{return JSON.parse(raw);}catch{fail(502,'Update this school managed Apps Script deployment before connecting');}
 }
 const handler=async req=>{
 const b=req.body||{},action=b.action;if(req.method!=='POST')fail(405,'Use POST');
 if(action==='managed/live/drain'){
  if(!liveSync.enabled(b.schoolId)||!cloudflareSync.verify(b,req.headers||{}))fail(403,'Cloudflare delivery authorization required');
  const state=await mobileState(b.schoolId),e={...state.entitlement};
  if(!state.school||!e.active||e.blocked||state.school.deletedAt)fail(403,'School is inactive');
  if(e.status!=='trial'){if(!state.licence||state.licence.revoked||state.licence.schoolId!==b.schoolId)fail(403,'School licence inactive');e.expiresAt=Number(state.licence.expiresAt?.toMillis?.()??state.licence.expiresAt);}
  const owner={schoolId:b.schoolId,entitlement:e};if(!lease(owner).allowed||e.status!=='trial'&&!e.activated)fail(403,'School licence inactive');
  return {success:true,schoolId:b.schoolId,...await liveSync.drain(
   b.schoolId,body=>signedRequest(owner,body),
   // Internal signed GS read, never a public arbitrary-file capability.
   fileId=>signedRequest(owner,{action:'managed_file',fileId})
  )};
 }
 if(action==='managed/cloudflare/drain'){
  if(!edgeEnabled(b.schoolId)||!cloudflareSync.verify(b,req.headers||{})||! /^(?:attendance-[a-f0-9]{2}|notices|records|file-[a-f0-9]{64})$/.test(b.lane||''))fail(403,'Cloudflare delivery authorization required');
  let result;
  if(b.lane==='notices'||b.lane==='records'||/^file-[a-f0-9]{64}$/.test(b.lane||'')){
   const state=await mobileState(b.schoolId),e={...state.entitlement};
   if(!state.school||!e.active||e.blocked||state.school.deletedAt)fail(403,'School is inactive');
   if(e.status!=='trial'){if(!state.licence||state.licence.revoked||state.licence.schoolId!==b.schoolId)fail(403,'School licence inactive');e.expiresAt=Number(state.licence.expiresAt?.toMillis?.()??state.licence.expiresAt);}
   const m={schoolId:b.schoolId,entitlement:e};if(!lease(m).allowed||e.status!=='trial'&&!e.activated)fail(403,'School licence inactive');
   if(b.lane==='notices')result=await cloudflareSync.drainNotices(b.schoolId,body=>signedRequest(m,body));
   else result=await edgeDelivery.drain(b.schoolId,b.lane,async body=>{
    const tickets=body.action==='managed_records_batch'?await Promise.all(body.operations.map(op=>syncDelivery.prepare(m.schoolId,op))):[];
    const ack=await signedLegacy(m,body);
    if(body.action==='managed_records_batch'&&Array.isArray(ack.acknowledgements)){
     for(const receipt of ack.acknowledgements)if(receipt.success&&typeof receipt.recordRevision==='string'){
      const index=body.operations.findIndex(op=>op.operationId===receipt.operationId);if(index<0)continue;
      if(tickets[index])await syncDelivery.committed(tickets[index],receipt.recordRevision).catch(()=>{});
      else await changeHint(m.schoolId,body.operations[index].collection,body.operations[index].id);
     }
    }
    if(body.action==='managed_records'&&typeof ack.recordRevision==='string') {
     await cascadeDeleteHints(m.schoolId,body,ack);
     const data=body.data||{};const owner=['students_directory','teachers_directory'].includes(body.collection)?{personId:data.mobileStableId||body.id,role:body.collection==='students_directory'?'student':'teacher'}:data.personId?{personId:data.personId,role:data.ownerRole||data.role||'student'}:undefined;
     void notifyChanged(m.schoolId,body.operationId,false,owner).catch(()=>{});
    }
    invalidate(m.schoolId);return ack;
   });
  }else result=await edgeQueue(b.schoolId,b.lane).drain();
  return {success:true,schoolId:b.schoolId,...result};
 }

 if(action==='managed/platform/status'){
  const kind=String(b.kind||''),targetId=String(b.id||'').trim();
  if(!['block','license','trial'].includes(kind)||!/^[a-zA-Z0-9_-]{5,100}$/.test(targetId))fail(400,'Invalid platform status lookup');
  if(kind==='block'){
   const s=await db.doc('platform_school_blocks/'+targetId).get();
   return {success:true,exists:s.exists,blocked:s.exists&&s.data()?.blocked===true};
  }
  if(kind==='license'){
   const s=await db.doc('platform_license_status/'+targetId).get();
   const d=s.exists?s.data()||{}:{};
   return {success:true,exists:s.exists,data:s.exists?{revoked:d.revoked===true,expiresAt:d.expiresAt??0,days:d.days??0,schoolId:d.schoolId||''}:null};
  }
  const s=await db.doc('platform_school_trials/'+targetId).get();
  const d=s.exists?s.data()||{}:{};
  return {success:true,exists:s.exists,data:s.exists?{createdAt:d.createdAt??0}:null};
 }
 // This capability authorizes ONLY a bounded presence write, never school data.
 // Membership/licence revocation is rechecked when the 15-minute lease renews.
 if(action==='managed/presence' && !deviceAccessEnforced && !deviceManagementEnabled){
  const p=verifiedPresence(b.presenceToken);if(b.schoolId&&b.schoolId!==p.schoolId)fail(403,'Another school is not accessible');
  if(deviceEnrollmentEnabled) scheduleHint(()=>deviceAccess.observePresence(req,p).catch(()=>{}));
  await db.doc('platform_schools/'+p.schoolId).set({lastSeenAt:now()},{merge:true});
  return {success:true,schoolId:p.schoolId};
 }
 // A server-generated, short-lived capability; Firebase tokens never reach GS.
 if(action==='managed/storage/authorize'){
  const ticket=pairingTickets.get(hash(String(b.ticket||'')));
  if(!ticket||ticket.used||ticket.expiresAt<=now()||ticket.schoolId!==b.schoolId)fail(403,'Invalid school storage connection ticket');
  const m=await identity(ticket.req,ticket.schoolId);
  await deviceAccess.authorize({req:ticket.req,body:{action:'managed/storage/authorize',schoolId:ticket.schoolId},identity:m,entitlement:lease(m)});
  if(!lease(m).allowed||m.entitlement.status!=='trial'&&m.entitlement.activated!==true)fail(403,'School licence is inactive');
  ticket.used=true;return {success:true,schoolId:m.schoolId};
 }
 if(action?.startsWith('developer/managed/')){
  const admin=await developer(req),id=b.schoolId;
  if(action==='developer/managed/id-library/selection-usage'){
   return require('./global-id-card-library').readSelectionUsagePage({
    db,cursor:b.cursor??null,readSelection:readDocumentTemplateSelection
   });
  }
  if(action.startsWith('developer/managed/id-library/'))return globalIdCards.developerAction(action.substring('developer/managed/id-library/'.length),b,admin);
  if(action?.startsWith('developer/managed/security/otp/'))return developerPasswordOtp(action,b,admin,req);
  if(action==='developer/managed/repair-knowledge/status')return {success:true,...await repairKnowledge.status()};
  if(action==='developer/managed/repair-knowledge/publish')return {success:true,...await repairKnowledge.publish(b.publication,admin.uid)};
  if(action==='developer/managed/theme/get')return {success:true,theme:await windowsTheme.read()};if(action==='developer/managed/theme/save'){const theme=await windowsTheme.save(b.theme,admin.uid);mobileAppearanceCache.clear();return {success:true,theme};}if(action==='developer/managed/create'){
   const email=String(b.email||'').trim().toLowerCase(),name=String(b.schoolName||'').trim();if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||name.length<2||name.length>160)fail(400,'School name and valid login email required');
   const password=b.password;
   if(password!==undefined&&(typeof password!=='string'||password.length<12||password.length>128))fail(400,'Use an initial password of 12–128 characters');
   const schoolId='vs-'+randomUUID().replaceAll('-','');let account,reused=false;
   try{account=await auth.createUser({email,password:password??randomBytes(32).toString('base64url'),disabled:false});}
   catch(e){
    if(e.code!=='auth/email-already-exists'||b.linkExistingGoogle!==true)throw e;
    if(password===undefined)fail(400,'Enter the new school password before linking this Google login');
    account=await auth.getUserByEmail(email);const claims=account.customClaims||{};
    if(account.disabled||account.uid===admin.uid||Object.keys(claims).length>0)fail(409,'Existing account has protected access or is disabled; it cannot be converted');
    if(!account.providerData?.some(p=>p.providerId==='google.com'))fail(409,'Only an unassigned Google login can be linked; other existing accounts require account recovery');
    const membership=await db.doc('school_memberships/'+account.uid).get(),profile=await db.doc('users/'+account.uid).get();
    if(membership.exists||profile.exists&&(profile.data().role||profile.data().schoolId||profile.data().admin||profile.data().developer))fail(409,'Existing account is already assigned; account and school data are retained');
    const owned=await db.collection('schools').where('ownerUid','==',account.uid).limit(1).get();
    if(!owned.empty)fail(409,'Existing account owns school data; migration must be reviewed before linking');
    await auth.updateUser(account.uid,{password});await auth.revokeRefreshTokens(account.uid);reused=true;
   }
   try{const t=now(),batch=db.batch();batch.create(db.doc('school_memberships/'+account.uid),{schoolId,managed:true,role:'school_admin',active:true});batch.create(db.doc('schools/'+schoolId),{schoolId,ownerUid:account.uid,schoolName:name,architecture:'managed-v1'});batch.create(db.doc('platform_schools/'+schoolId),{schoolId,name,loginEmail:email,authUid:account.uid,managed:true,registrationState:'new',createdAt:t,trialStartedAt:t,blocked:false});batch.create(db.doc('school_entitlements/'+schoolId),{active:true,blocked:false,status:'trial',startsAt:t,expiresAt:t+15*86400000});await batch.commit();}catch(e){if(!reused)await auth.deleteUser(account.uid);throw e;}
   await db.collection('platform_audit').add({action,schoolId,actor:admin.uid,at:now()});return {success:true,schoolId,email,...(password===undefined?{passwordSetupLink:await auth.generatePasswordResetLink(email)}:{})};
  }
  if(action==='developer/managed/features/global/get')return {success:true,...templateGlobal(await templateGlobalRef.get())};
  if(action==='developer/managed/features/global/set'){
   if(typeof b.uploadEnabled!=='boolean'||!Number.isSafeInteger(b.expectedRevision)||b.expectedRevision<0)fail(400,'Invalid global feature change');
   const result=await db.runTransaction(async tx=>{
    const current=templateGlobal(await tx.get(templateGlobalRef));
    if(current.revision!==b.expectedRevision)fail(409,'Global feature setting changed. Refresh before saving.','FEATURE_REVISION_CONFLICT');
    if(current.uploadEnabled===b.uploadEnabled)return current;
    const next={uploadEnabled:b.uploadEnabled,revision:current.revision+1};
    tx.set(templateGlobalRef,{...next,updatedAt:now(),updatedBy:admin.uid},{merge:true});
    tx.set(db.doc('platform_audit/'+randomUUID()),{action,actor:admin.uid,at:now(),before:current.uploadEnabled,after:next.uploadEnabled,revision:next.revision});
    return next;
   });
   return {success:true,...result};
  }
  if(action==='developer/managed/monitor'){const started=now();const [metrics,cloudflare]=await Promise.all([monitor(),cloudflareMonitor()]);return {success:true,projectId,responseMs:now()-started,measuredAt:now(),metrics,cloudflare};}
  if(action==='developer/managed/platform/dashboard'){
   return cachedRead(developerViews,'platform:dashboard',async()=>{
    const mapSnap=(snap)=>snap.docs.map(d=>({id:d.id,...(d.data()||{})}));
    const [schools,summaries,licenses,trials,receipts,complaints]=await Promise.all([
     db.collection('platform_schools').get().then(mapSnap),
     db.collection('platform_school_summaries').get().then(mapSnap),
     db.collection('platform_licenses').get().then(mapSnap),
     db.collection('platform_school_trials').get().then(mapSnap),
     db.collection('platform_licence_receipts').get().then(mapSnap),
     db.collection('platform_complaints').get().then(mapSnap),
    ]);
    return {success:true,backend:db.isCloudflareD1?'cloudflare_d1':'firestore',schools,summaries,licenses,trials,receipts,complaints};
   });
  }
  if(action==='developer/managed/notifications/list'){
   const audience=typeof b.audience==='string'&&b.audience.trim()?b.audience.trim():'all';
   if(audience!=='all'&&!SCHOOL.test(audience))fail(400,'Invalid notification audience');
   const snap=await db.collection('platform_developer_notifications/'+audience+'/messages').orderBy('createdAt','desc').limit(100).get();
   return {success:true,audience,messages:snap.docs.map(d=>({id:d.id,audience,...(d.data()||{})}))};
  }
  if(action==='developer/managed/notifications/send'){
   const audience=typeof b.audience==='string'&&b.audience.trim()?b.audience.trim():'all';
   if(audience!=='all'&&!SCHOOL.test(audience))fail(400,'Invalid notification audience');
   const title=String(b.title||'').trim().slice(0,200),message=String(b.message||b.body||'').trim().slice(0,4000);
   if(!title||!message)fail(400,'Notification title and message required');
   const t=now(),id=typeof b.id==='string'&&/^[a-zA-Z0-9_-]{4,80}$/.test(b.id)?b.id:randomUUID();
   const docData={id,audience,title,message,body:message,createdAt:t,updatedAt:t,createdBy:admin.uid,active:true,...(Number.isSafeInteger(b.expiresAt)?{expiresAt:b.expiresAt}:{})};
   await db.doc('platform_developer_notifications/'+audience+'/messages/'+id).set(docData);
   await db.collection('platform_audit').add({action,audience,id,actor:admin.uid,at:t});
   return {success:true,id,audience,notification:docData};
  }
  if(action==='developer/managed/complaints/messages'){
   const cid=String(b.complaintId||'').trim();if(!/^[a-zA-Z0-9_-]{4,120}$/.test(cid))fail(400,'Invalid complaint ID');
   const snap=await db.collection('platform_complaints/'+cid+'/messages').orderBy('createdAt','asc').limit(200).get();
   return {success:true,complaintId:cid,messages:snap.docs.map(d=>({id:d.id,...(d.data()||{})}))};
  }
  if(action==='developer/managed/complaints/reply'){
   const cid=String(b.complaintId||'').trim(),text=String(b.message||'').trim().slice(0,3000);
   if(!/^[a-zA-Z0-9_-]{4,120}$/.test(cid)||!text)fail(400,'Complaint ID and reply message required');
   const t=now(),msgId=randomUUID();
   await db.runTransaction(async tx=>{
    const cref=db.doc('platform_complaints/'+cid),cs=await tx.get(cref);
    if(!cs.exists)fail(404,'Complaint not found');
    tx.set(db.doc('platform_complaints/'+cid+'/messages/'+msgId),{sender:'developer',senderUid:admin.uid,message:text,createdAt:t});
    tx.set(cref,{updatedAt:t,lastDeveloperReplyAt:t},{merge:true});
   });
   return {success:true,complaintId:cid,messageId:msgId};
  }
  if(action==='developer/managed/complaints/status'){
   const cid=String(b.complaintId||'').trim(),statusVal=String(b.status||'').trim();
   if(!/^[a-zA-Z0-9_-]{4,120}$/.test(cid)||!['open','in_progress','resolved'].includes(statusVal))fail(400,'Invalid complaint status');
   await db.doc('platform_complaints/'+cid).set({status:statusVal,updatedAt:now(),...(statusVal==='resolved'?{resolvedAt:now()}:{})},{merge:true});
   return {success:true,complaintId:cid,status:statusVal};
  }
  if(action==='developer/managed/migrate-firestore-to-d1'){
   if(!db.isCloudflareD1||typeof db.seedDocs!=='function'||!legacyDb)fail(400,'Cloudflare D1 adapter and legacy Firestore DB required for migration');
   const defaultCols=['school_memberships','schools','platform_schools','school_entitlements','school_storage_private','managed_pc_registries','platform_licenses','platform_license_status','platform_licence_receipts','platform_school_trials','platform_device_trials','platform_school_blocks','platform_school_summaries','platform_configuration','platform_feature_controls','school_theme_state','school_admin_security','school_registration_profiles','platform_complaints','global_id_card_library','global_id_card_families','global_id_card_entitlements','global_id_card_storage','managed_notification_devices'];
   const cols=Array.isArray(b.collections)&&b.collections.length?b.collections.filter(c=>typeof c==='string'&&/^[a-z0-9_]{2,64}$/.test(c)):defaultCols;
   const summary={};
   for(const col of cols){
    const snap=await legacyDb.collection(col).get();
    const docs=snap.docs.map(d=>({path:col+'/'+d.id,data:d.data()||{}}));
    summary[col]=await db.seedDocs(docs);
   }
   db.clearCache?.();
   return {success:true,migrated:summary};
  }
  if(!SCHOOL.test(id||''))fail(400,'Invalid school ID');if(!['developer/managed/exams','developer/managed/view','developer/managed/sync/status','developer/managed/overview'].includes(action))invalidate(id);const school=await cachedRead(developerViews,id,()=>db.doc('platform_schools/'+id).get());if(!school.exists||school.data().managed!==true)fail(404,'Managed school not found');const data=school.data(),ref=db.doc('school_entitlements/'+id);
  if(action==='developer/managed/features/get'||action==='developer/managed/features/set'){
   if(data.deletedAt)fail(409,'Archived school cannot change features');
   if(action.endsWith('/get')){
    const snapshot=await ref.get();if(!snapshot.exists)fail(404,'School entitlement missing');
    return {success:true,schoolId:id,...templateSchool(snapshot.data())};
   }
   if(typeof b.enabled!=='boolean'||!Number.isSafeInteger(b.expectedRevision)||b.expectedRevision<0)fail(400,'Invalid school feature change');
   const result=await db.runTransaction(async tx=>{
    const school=await tx.get(db.doc('platform_schools/'+id)),snapshot=await tx.get(ref);
    if(!school.exists||school.data().deletedAt||school.data().managed!==true||!snapshot.exists)fail(409,'School entitlement unavailable');
    const current=templateSchool(snapshot.data());
    if(current.revision!==b.expectedRevision)fail(409,'School feature setting changed. Refresh before saving.','FEATURE_REVISION_CONFLICT');
    if(current.enabled===b.enabled)return current;
    const next={enabled:b.enabled,revision:current.revision+1};
    tx.set(ref,{customTemplateForgeEnabled:next.enabled,customTemplateForgeRevision:next.revision},{merge:true});
    tx.set(db.doc('platform_audit/'+randomUUID()),{action,schoolId:id,actor:admin.uid,at:now(),before:current.enabled,after:next.enabled,revision:next.revision});
    return next;
   });
   invalidate(id);
   return {success:true,schoolId:id,...result};
  }
  if(action==='developer/managed/overview'){
   // Developer-only aggregate, never record payloads or device credentials.
   const cachedOv=developerOverviews.get(id);
   if(cachedOv&&now()-cachedOv.at<45000&&b.force!==true)return cachedOv.value;
   const registry=await db.doc('managed_pc_registries/'+id).get();
   const row=registry.exists?registry.data():null;
   if(row&&(row.schoolId!==id||row.schemaVersion!==1||
       !row.devices||Array.isArray(row.devices)))fail(403,'Device registry is inconsistent');
   const deviceCount=row?Object.values(row.devices).filter(v=>v&&v.schoolId===id&&v.status==='active').length:0;
   if(deviceCount>5)fail(502,'Invalid device registry capacity');
   const result={success:true,schoolId:id,deviceCount,deviceLimit:5,measuredAt:now()};
   const cachedGood=Number.isSafeInteger(data.studentCount)&&data.studentCount>=0&&
       Number.isSafeInteger(data.driveBytes)&&data.driveBytes>=0&&
       Number.isSafeInteger(data.summaryAt)&&data.summaryAt>0;
   if(cachedGood&&now()-data.summaryAt<300000)
    return {...result,studentCount:data.studentCount,driveBytes:data.driveBytes,
      driveBytesPartial:data.driveBytesPartial===true,summaryAt:data.summaryAt};
   // Platform summary markers may be absent on older linked schools.
   // Check the authoritative private storage binding server-side rather than
   // treating a missing public flag as evidence the school has no Drive.
   const linked=await db.doc('school_storage_private/'+id).get();
   if(linked.exists&&linked.data()?.ready===true&&!data.deletedAt) {
    try {
     const m=await signed({schoolId:id},{action:'managed_summary'});
     if(m.schoolId!==id||!Number.isSafeInteger(m.studentCount)||m.studentCount<0||
        !Number.isSafeInteger(m.driveBytes)||m.driveBytes<0||typeof m.partial!=='boolean')
      fail(502,'Unverified school summary');
     const summaryAt=now();
     await db.doc('platform_schools/'+id).set({
      studentCount:m.studentCount,driveBytes:m.driveBytes,
      driveBytesPartial:m.partial,summaryAt},{merge:true});
     const val={...result,studentCount:m.studentCount,driveBytes:m.driveBytes,
       driveBytesPartial:m.partial,summaryAt};
     developerOverviews.set(id,{at:now(),value:val});
     return val;
    }catch(error){
     // No fabricated zero; keep last known values and allow a later refresh.
     return {...result,...(cachedGood?{
       studentCount:data.studentCount,driveBytes:data.driveBytes,
       driveBytesPartial:data.driveBytesPartial===true,summaryAt:data.summaryAt,
     }:{}),summaryError:'School Drive summary not verified; retry later'};
    }
   }
   const fallbackVal={...result,...(cachedGood?{
     studentCount:data.studentCount,driveBytes:data.driveBytes,
     driveBytesPartial:data.driveBytesPartial===true,summaryAt:data.summaryAt,
   }:{}),...(cachedGood?{}:{summaryError:'School Drive not connected or not yet measured'})};
   if(cachedGood)developerOverviews.set(id,{at:now(),value:fallbackVal});
   return fallbackVal;
  }
  if(action==='developer/managed/sync/status'){
   // Dashboard evidence must not be revived by a cached developer profile.
   const fresh=(await db.doc('platform_schools/'+id).get()).data()||{};
   if(fresh.managed!==true)fail(404,'Managed school not found');
   return {success:true,schoolId:id,serverEvidence:fresh.syncServerEvidence||null,latestWindowsReport:fresh.syncWindowsReport||null,measuredAt:now()};
  }
  if(action==='developer/managed/view'){
   const known=b.knownRevisions||{};if(!known||typeof known!=='object'||Array.isArray(known)||JSON.stringify(known).length>16000)fail(400,'Invalid school view checkpoint');
   const body={action:'managed_view',knownRevisions:known};
   const out=await readView(id,body,()=>signed({schoolId:id},body));
   if(!out.groups||typeof out.groups!=='object'||!out.revisions||typeof out.revisions!=='object')fail(502,'Invalid school view response');
   const allowed=new Set(['exams','examResults','fee_settings','fee_ledger','fee_payments','school_notices','school_config','school_settings']);
   for(const [key,group]of Object.entries(out.groups))if(!allowed.has(key)||!group||!Array.isArray(group.rows)||group.rows.length>100||!Number.isSafeInteger(group.count)||group.count<group.rows.length||group.rows.some(row=>!row||row.schoolId!==id))fail(502,'School view identity mismatch');
   for(const [key,value]of Object.entries(out.revisions))if(!allowed.has(key)||typeof value!=='string'||value.length>1000)fail(502,'Invalid school view revision');
   return {success:true,schoolId:id,groups:out.groups,revisions:out.revisions,previewLimit:100,verifiedAt:now()};
  }
  if(action==='developer/managed/exams'){
   const groups={};
   for(const collection of ['exams','exam_center_results','exam_results']){
    const out=await signed({schoolId:id},{action:'managed_records',operation:'read',collection,syncProtocol:2});
    if(!out.records||typeof out.records!=='object'||Array.isArray(out.records))fail(502,'Invalid school exam response');
    for(const record of Object.values(out.records))if(!record||record.schoolId!==id)fail(502,'School exam identity mismatch');
    groups[collection]=out.records;
   }
   const removed=new Set(),results={};
   for(const collection of ['exam_center_results','exam_results'])for(const [key,row]of Object.entries(groups[collection])){
    if(row._syncDeleted||row.deleted)removed.add(key);
    else if(!results[key]||Number(row.timestamp||row.updatedAt||0)>=Number(results[key].timestamp||results[key].updatedAt||0))results[key]={...row,id:key};
   }
   return {success:true,schoolId:id,exams:Object.entries(groups.exams).filter(([,row])=>!row._syncDeleted&&!row.deleted).map(([key,row])=>({...row,id:key})),results:Object.entries(results).filter(([key])=>!removed.has(key)).map(([,row])=>row),verifiedAt:now()};
  }
  if(action==='developer/managed/password/change'){
   if(data.deletedAt||data.loginDisabled===true)fail(409,'Enable the school login before changing its password');
   if(typeof b.password!=='string'||b.password.length<12||b.password.length>128)fail(400,'Use a password of 12–128 characters');
   if(typeof data.authUid!=='string'||!data.authUid||data.authUid===admin.uid)fail(409,'School account mapping is invalid');
   const membership=await db.doc('school_memberships/'+data.authUid).get();
   if(!membership.exists||membership.data().managed!==true||membership.data().role!=='school_admin'||membership.data().schoolId!==id)fail(409,'School account mapping is invalid');
   // Update the SAME Firebase UID. Never recreate an account or touch school data.
   await auth.updateUser(data.authUid,{password:b.password});
   await auth.revokeRefreshTokens(data.authUid);
   await ref.set({sessionValidAfter:Math.floor(now()/1000)},{merge:true});
   await db.collection('platform_audit').add({action,schoolId:id,actor:admin.uid,at:now()});
   return {success:true,schoolId:id,passwordChanged:true};
  }
  if(action==='developer/managed/reset')return {success:true,passwordSetupLink:await auth.generatePasswordResetLink(data.loginEmail)};
  if(action==='developer/managed/delete'){
   // Archive the account, never delete its Drive, local or operational data.
   await ref.set({active:false,blocked:true,sessionValidAfter:Math.floor(now()/1000)},{merge:true});
   await auth.updateUser(data.authUid,{disabled:true});await auth.revokeRefreshTokens(data.authUid);
   await db.doc('school_memberships/'+data.authUid).set({active:false},{merge:true});
   await db.doc('platform_schools/'+id).set({deletedAt:now(),blocked:true,loginDisabled:true},{merge:true});
  }else if(action==='developer/managed/block'||action==='developer/managed/disable'){
   const blocked=b.blocked===true;await ref.set({...(action.endsWith('/block')?{blocked}:{active:!blocked}),sessionValidAfter:Math.floor(now()/1000)},{merge:true});
   if(action.endsWith('/disable'))await auth.updateUser(data.authUid,{disabled:blocked});await auth.revokeRefreshTokens(data.authUid);await db.doc('platform_schools/'+id).set(action.endsWith('/disable')?{loginDisabled:blocked}:{blocked},{merge:true});
   if(action.endsWith('/block')){if(blocked)await db.doc('platform_school_blocks/'+id).set({blocked:true,at:now(),actor:admin.uid},{merge:true});else await db.doc('platform_school_blocks/'+id).delete().catch(()=>{});}
  }else if(action==='developer/managed/licence/renew'){
   // Renew the SAME existing school-bound key. No new school, UID, Drive root,
   // record, outbox, device authorization or key is created or replaced.
   if(!Number.isInteger(b.days)||b.days<1||b.days>3650)fail(400,'Licence duration must be 1–3650 days');
   if(!/^[a-f0-9]{32}$/.test(b.renewalId||''))fail(400,'Unique licence renewal request required');
   const amount=b.amount===undefined?0:Number(b.amount);
   if(!Number.isFinite(amount)||amount<0||amount>100000000)fail(400,'Invalid licence purchase amount');
   const t=now(),renewed=await db.runTransaction(async tx=>{
    const entitlement=await tx.get(ref),currentSchool=await tx.get(db.doc('platform_schools/'+id));
    const e=entitlement.exists?entitlement.data():null,owner=currentSchool.exists?currentSchool.data():null;
    if(!e||!owner||e.active!==true||e.blocked===true||owner.deletedAt||
       owner.loginDisabled===true||owner.managed!==true||owner.blocked===true)
      fail(403,'School is blocked or disabled');
    const licenceId=e.licenseHash;
    if(!/^[a-f0-9]{64}$/.test(licenceId||'')||e.status==='trial'||(owner.activeLicenseHash||owner.licenseId)!==licenceId)
      fail(409,'No current existing licence to renew; generate the first key instead');
    const licenceRef=db.doc('platform_licenses/'+licenceId),statusRef=db.doc('platform_license_status/'+licenceId);
    const receiptRef=db.doc('platform_licence_receipts/'+b.renewalId);
    const [licence,status,receipt]=await Promise.all([tx.get(licenceRef),tx.get(statusRef),tx.get(receiptRef)]);
    const l=licence.exists?licence.data():null,s=status.exists?status.data():null;
    if(!l||!s||l.schoolId!==id||s.schoolId!==id||l.revoked!==false||s.revoked!==false)
      fail(409,'Existing licence was revoked or replaced; review the current school licence');
    // An old retry cannot claim success after the licence has been revoked.
    if(receipt.exists){
     const recorded=receipt.data();
     if(recorded.type!=='renew'||recorded.schoolId!==id||recorded.licenseId!==licenceId||
        recorded.days!==b.days||recorded.amount!==amount||recorded.paid!==(b.paid===true))
      fail(409,'Renewal request already belongs to another transaction');
     return {success:true,schoolId:id,renewed:true,unchanged:true,sameKey:true,licenseId:licenceId,expiresAt:recorded.expiresAt,activated:e.activated===true};
    }
    if(e.lastRenewalId===b.renewalId)return {success:true,schoolId:id,renewed:true,unchanged:true,sameKey:true,licenseId:licenceId,expiresAt:e.expiresAt,activated:e.activated===true};
    const prior=Number(l.expiresAt?.toMillis?.()??l.expiresAt);
    if(!Number.isSafeInteger(prior)||prior<=0)fail(409,'Invalid licence expiry; review before renewing');
    if(prior<=t)fail(409,'Expired licence cannot be extended. Generate a new school-bound key.');
    const expiry=prior+b.days*86400000;
    if(!Number.isSafeInteger(expiry))fail(400,'Invalid renewal expiry');
    tx.set(receiptRef,{type:'renew',schoolId:id,licenseId:licenceId,days:b.days,amount,paid:b.paid===true,at:t,previousExpiresAt:prior,expiresAt:expiry,actor:admin.uid});
    tx.set(licenceRef,{expiresAt:expiry,paid:b.paid===true,amount,renewedAt:t,renewedBy:admin.uid},{merge:true});
    tx.set(statusRef,{expiresAt:expiry,revoked:false},{merge:true});
    tx.set(ref,{expiresAt:expiry,status:b.paid===true?'paid':'licensed',lastRenewalId:b.renewalId},{merge:true});
    tx.set(db.doc('platform_schools/'+id),{licenseExpiresAt:expiry,purchased:b.paid===true},{merge:true});
    return {success:true,schoolId:id,renewed:true,sameKey:true,licenseId:licenceId,expiresAt:expiry,activated:e.activated===true};
   });
   if(!renewed.unchanged)await db.collection('platform_audit').add({action,schoolId:id,actor:admin.uid,at:t,licenseId:renewed.licenseId,expiresAt:renewed.expiresAt});
   invalidate(id);
   return renewed;
  }else if(action==='developer/managed/licence'){
   // Never rotate or replace an existing active school-bound key by mistake.
   // The original key is renewed via the exact-identity transaction above.
   if(!Number.isInteger(b.days)||b.days<1||b.days>3650)fail(400,'Licence duration must be 1–3650 days');
   const amount=b.amount===undefined?0:Number(b.amount);
   if(!Number.isFinite(amount)||amount<0||amount>100000000)fail(400,'Invalid licence purchase amount');
   const t=now(),startsAt=b.startsAt===undefined?t:Number(b.startsAt);
   if(!Number.isSafeInteger(startsAt)||startsAt<0||startsAt>t+365*86400000)fail(400,'Invalid licence start date');
   const key='VS-'+randomBytes(16).toString('hex').toUpperCase(),licenseHash=hash(key),expiresAt=startsAt+b.days*86400000;
   await db.runTransaction(async tx=>{
    const [current,schoolSnap]=await Promise.all([tx.get(ref),tx.get(db.doc('platform_schools/'+id))]);
    const prior=current.exists?current.data():{},owner=schoolSnap.exists?schoolSnap.data():{};
    if(owner.deletedAt||owner.blocked===true||owner.loginDisabled===true||prior.blocked===true)
     fail(403,'School is blocked or disabled');
    if(prior.status!=='trial'&&/^[a-f0-9]{64}$/.test(prior.licenseHash||'')){
     const previous=await tx.get(db.doc('platform_license_status/'+prior.licenseHash));
     if(previous.exists&&previous.data().schoolId===id&&previous.data().revoked===false&&Number(previous.data().expiresAt?.toMillis?.()??previous.data().expiresAt)>t)
      fail(409,'Existing active school licence must be renewed, not replaced','LICENCE_RENEW_EXISTING');
    }
    if(/^[a-f0-9]{64}$/.test(prior.licenseHash||'')&&prior.licenseHash!==licenseHash){
     tx.set(db.doc('platform_license_status/'+prior.licenseHash),{schoolId:id,revoked:true},{merge:true});
     tx.set(db.doc('platform_licenses/'+prior.licenseHash),{revoked:true,revokedAt:t,revokedBy:admin.uid},{merge:true});
    }
    tx.set(db.doc('platform_licence_receipts/'+licenseHash),{type:'issue',schoolId:id,licenseId:licenseHash,days:b.days,amount,paid:b.paid===true,at:t,expiresAt,actor:admin.uid});
    tx.set(db.doc('platform_licenses/'+licenseHash),{schoolId:id,issuedAt:t,expiresAt,startsAt,revoked:false,paid:b.paid===true,amount,keyHint:key.slice(-6),issuedBy:admin.uid});
    tx.set(db.doc('platform_license_status/'+licenseHash),{schoolId:id,expiresAt,revoked:false});
    tx.set(ref,{status:b.paid===true?'paid':'licensed',startsAt,expiresAt,licenseHash,activated:false,lastRenewalId:null},{merge:true});
    tx.set(db.doc('platform_schools/'+id),{activeLicenseHash:licenseHash,licenseId:licenseHash,licenseExpiresAt:expiresAt,purchased:b.paid===true},{merge:true});
   });
   await db.collection('platform_audit').add({action,schoolId:id,actor:admin.uid,at:t,licenseId:licenseHash,expiresAt});
   invalidate(id);
   return {success:true,key,expiresAt};
  }else if((action==='developer/managed/revoke'||action==='developer/managed/delete-licence')){
   const t=now(),snap=await ref.get(),e=snap.exists?snap.data():{};
   const batch=db.batch();
   batch.set(ref,{expiresAt:0,activated:false,licenseHash:null},{merge:true});
   if(e?.licenseHash){
    batch.set(db.doc('platform_license_status/'+e.licenseHash),{schoolId:id,expiresAt:0,revoked:true},{merge:true});
    if(action.endsWith('/delete-licence'))batch.delete(db.doc('platform_licenses/'+e.licenseHash));
    else batch.set(db.doc('platform_licenses/'+e.licenseHash),{revoked:true,revokedAt:t,revokedBy:admin.uid},{merge:true});
   }
   batch.set(db.doc('platform_schools/'+id),{licenseExpiresAt:0,activeLicenseHash:null,licenseId:null},{merge:true});
   await batch.commit();
  }else if(action==='developer/managed/storage'){
   const url=scriptUrl(b.scriptUrl);if(!/^[a-f0-9]{64}$/.test(b.secret||''))fail(400,'Copy the connection secret produced by school Script setup');const secret=protect(b.secret,encryptionKey);
   const old=await db.doc('school_storage_private/'+id).get();const staged={url,secret,ready:true};
   const timestamp=now(),nonce=randomBytes(24).toString('hex'),payload=JSON.stringify({action:'managed_health'}),signature=createHmac('sha256',b.secret).update(id+'\n'+timestamp+'\n'+nonce+'\n'+payload).digest('hex');
   let r=await fetchImpl(url,{method:'POST',redirect:'manual',headers:{'Content-Type':'application/json'},body:JSON.stringify({schoolId:id,timestamp,nonce,payload,signature}),signal:AbortSignal.timeout(30000)});if([301,302,303].includes(r.status)){const u=new URL(r.headers.get('location'));if(u.protocol!=='https:'||u.hostname!=='script.googleusercontent.com'||u.username||u.password)fail(502,'Unexpected script redirect');r=await fetchImpl(u.href,{redirect:'error',signal:AbortSignal.timeout(30000)});}if(!r.ok)fail(502,'School script is unavailable');const result=await r.json();if(result.schoolId!==id||result.success!==true||result.storageReady!==true)fail(409,'Script is not prepared for this school');if(old.exists&&old.data().url!==url&&b.replace!==true)fail(409,'Existing storage retained. Explicit replacement required');
   await db.doc('school_storage_private/'+id).set(staged);await db.doc('platform_schools/'+id).set({storageReady:true,storageCheckedAt:now()},{merge:true});uploadCapabilities.delete(id);otpCapabilities.delete(id);
  }else fail(400,'Unknown developer operation');
  await db.collection('platform_audit').add({action,schoolId:id,actor:admin.uid,at:now()});invalidate(id);return {success:true};
 }
 if(action==='managed/mobile'){
  if(!SCHOOL.test(b.schoolId||''))fail(400,'Invalid school ID');
  const state=await mobileState(b.schoolId),school=state.school,entitlement=state.entitlement;
  if(!school||school.managed!==true||school.deletedAt||!entitlement||!entitlement.active||entitlement.blocked)fail(403,'Unable to connect: school is unavailable');
  if(school.storageReady===false)fail(403,'Google Drive is not linked on the school Windows app.');
  const e={...entitlement};
  if(e.status!=='trial'){const licence=state.licence;if(!licence||licence.revoked!==false||licence.schoolId!==b.schoolId)fail(403,'Unable to connect: school licence is inactive');const end=licence.expiresAt;e.expiresAt=typeof end?.toMillis==='function'?end.toMillis():Number(end||0);}
  const m={schoolId:b.schoolId,entitlement:e};
  if(!lease(m).allowed||e.status!=='trial'&&e.activated!==true)fail(403,'Unable to connect: school trial or licence has ended');
  // Windows presence is monitoring only. Signed school storage and current licence
  // authorize mobile access independently of the management PC's availability.
  if(!b.request||typeof b.request!=='object'||JSON.stringify(b.request).length>(b.request.action==='mobile_dashboard'?220000:b.request.action==='mobile_class_submit'?150000:16000)||!['mobile_school_info','mobile_login_otp_options','mobile_login_otp_email','mobile_login_otp_school','mobile_login','mobile_refresh','mobile_logout','mobile_heartbeat','mobile_dashboard','mobile_notice','mobile_notice_create','mobile_attendance_list','mobile_attendance_summary','mobile_profile_update','mobile_leave_request','mobile_mark_attendance','mobile_attendance_status','mobile_class_roster','mobile_class_submit','mobile_class_attendance_status','mobile_asset','mobile_current_id_template','mobile_document','mobile_atomic_idcard','mobile_atomic_portrait','mobile_atomic_document','mobile_complaint','mobile_complaints'].includes(b.request.action))fail(400,'Invalid mobile operation');
  if(b.request.action==='mobile_school_info'){
   return {success:true,schoolId:m.schoolId,projectId:m.schoolId,schoolName:String(school.schoolName||school.name||'').trim()};
  }
  if(b.request.action==='mobile_login'&&b.request.cardIssueId&&!cardReaderEnforced)fail(503,'Issued card readers are not enabled','CARD_READER_DISABLED');
  const schoolCode=b.request.action==='mobile_login_otp_school';
  const otpRequest=schoolCode||b.request.action==='mobile_login_otp_email';
  const otpOptions=b.request.action==='mobile_login_otp_options';
  const otpResponse={success:true,schoolId:m.schoolId,projectId:m.schoolId};
  const otpReady=(otpOptions||otpRequest||b.request.action==='mobile_login')&&await schoolOtpReady(m);
  if(otpOptions&&!otpReady)return {...otpResponse,required:false};
  if(otpRequest&&!otpReady)fail(403,'Email login codes are unavailable');
  if(otpReady){
   const {role,personId,linkToken,dob,deviceId,otpRequestId,otpCode}=b.request;
   const identity=await signed(m,{action:'managed_mobile',
    request:{action:'mobile_verify_login_identity',projectId:m.schoolId,role,personId,linkToken,dob},
    lease:{schoolId:m.schoolId,expiresAt:e.expiresAt}});
   if(identity.success!==true||identity.role!==role||typeof identity.personId!=='string')
    fail(403,'School login identity could not be verified');
   const principal={schoolId:m.schoolId,role:identity.role,personId:identity.personId,email:identity.loginEmail,name:identity.name};
   const installationId=typeof deviceId==='string'&&/^[A-Za-z0-9_-]{43}=?$/.test(deviceId)?hash(deviceId):'';
   if(otpOptions){
    const email=String(principal.email||'').trim();
    const parts=/^([^\s@])[^\s@]*@([^\s@]+\.[^\s@]+)$/.exec(email);
    return {...otpResponse,required:true,maskedEmail:parts?parts[1]+'***@'+parts[2]:''};
   }
   if(otpRequest){
    return {...otpResponse,...await mobileLoginOtp.request({principal,installationId,
     channel:schoolCode?'school':'email'})};
   }
   await mobileLoginOtp.verify({principal,installationId,requestId:otpRequestId,code:otpCode});
   b.request={...b.request};
   delete b.request.otpRequestId;
   delete b.request.otpCode;
  }
  const cardContext=b.request.action==='mobile_login'?null:await readCard(b.schoolId,b.request);
  if(b.request.action==='mobile_current_id_template'){
   const session=await signed(m,{action:'managed_mobile',
    request:{action:'mobile_session_verify',sessionToken:b.request.sessionToken,includeIdCardUid:true},lease:{schoolId:m.schoolId,expiresAt:e.expiresAt}});
   const kind={student:'studentId',teacher:'teacherId',office_staff:'otherStaffId',other_staff:'otherStaffId'}[session.role];
   if(!kind||typeof session.personId!=='string')fail(403,'School ID session is unavailable');
   const reply=await readDocumentTemplateSelection(m.schoolId);
   if(reply.schoolId!==m.schoolId||reply.success!==true||reply.syncProtocol!==2||reply.pointRead!==true||
      !reply.records||reply.partial||reply.partialRecords||reply.missingRecords?.length)
    fail(503,'School ID template selection could not be verified');
   const row=reply.records.document_templates;
   if(row?.schoolId&&row.schoolId!==m.schoolId)fail(502,'School template identity mismatch');
   const selection=row&&!row._syncDeleted&&!row.deleted?row[kind]??null:null;
   const id=typeof selection==='string'&&selection.startsWith('manifest:')?selection.slice(9):null;
   const response={success:true,schoolId:m.schoolId,projectId:m.schoolId,selection,kind,
    ...cardContext,verifiedStudentUid:session.verifiedStudentUid||''};
   if(/^gid-[a-f0-9]{32}$/.test(id||'')){
    try{
     const packageReply=await globalIdCards.schoolAction(b.request.includePackage===true?'package':'access',{id},m,{selectedKind:kind});
     const {uid,...available}=packageReply;
     return {...available,...response};
    }catch(error){
     if(error.status===403||error.status===404)fail(409,'Selected school ID template is unavailable');
     throw error;
    }
   }
   return response;
  }
  if(['mobile_atomic_idcard','mobile_atomic_portrait'].includes(b.request.action)){
   // Both published school media receivers use the identical signed mobile
   // session and original Durable Object owner; no second photo uploader.
   const portraitRequest=b.request.action==='mobile_atomic_portrait';
   if(!atomicBundleTestSchools.includes(b.schoolId)||!liveSync.enabled(b.schoolId))
     fail(412,'Atomic mobile card is not enabled','ATOMIC_BUNDLE_TEST_DISABLED');
   const session=await signed(m,{action:'managed_mobile',
     request:{action:'mobile_session_verify',sessionToken:b.request.sessionToken},
     lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}});
   if(session?.success!==true||session.schoolId!==b.schoolId||
      !['student','teacher'].includes(session.role)||
      typeof session.personId!=='string'||session.personId.length<1)
     fail(403,'School card session did not verify');
   const bundle=await liveSync.command(b.schoolId,{command:'ownerBundle',
     role:session.role,personId:session.personId});
   if(portraitRequest){
     const pointer=bundle?.portrait;
     if(bundle?.found!==true||bundle.noPhoto===true||pointer==null)
       return {success:true,schoolId:b.schoolId,projectId:b.schoolId,
         mobileAtomicPortrait:true,available:false,...cardContext};
     if(bundle.schoolId!==b.schoolId||bundle.bundleProtocol!==1||
        typeof bundle.bundleId!=='string'||
        !/^[A-Za-z0-9_-]{16,100}$/.test(bundle.bundleId)||
        typeof pointer.id!=='string'||!/^[a-f0-9]{64}$/.test(pointer.id)||
        typeof pointer.sha256!=='string'||!/^[a-f0-9]{64}$/.test(pointer.sha256)||
        !['image/jpeg','image/png','image/webp'].includes(pointer.mime)||
        !Number.isSafeInteger(pointer.sizeBytes)||
        pointer.sizeBytes<1||pointer.sizeBytes>40*1024)
       fail(502,'Published school portrait pointer invalid');
     let file;
     try{
       file=await publishedBundleBytes(b.schoolId,bundle.bundleId,'photo',pointer.id);
     }catch(error){
       // Original Cloudflare bytes expire after the verified retention window.
       // Drive is a fallback ONLY after the same school Durable Object proves
       // this original bundle's full immutable media archive is complete.
       // A revoked/foreign/current-version denial can never be bypassed.
       if([400,401,403,409,412].includes(error?.status))throw error;
       const archive=await liveSync.command(b.schoolId,{
         command:'bundleArchive',bundleId:bundle.bundleId});
       if(archive?.bundleProtocol!==1||archive.schoolId!==b.schoolId||
          archive.bundleId!==bundle.bundleId||archive.archiveReady!==true||
          !Array.isArray(archive.files))
         fail(503,'Verified archived portrait unavailable');
       const photos=archive.files.filter(f=>f.kind==='photo');
       const saved=photos.length===1?photos[0]:null;
       if(!saved||saved.id!==pointer.id||saved.sha256!==pointer.sha256||
          saved.mime!==pointer.mime||saved.sizeBytes!==pointer.sizeBytes||
          typeof saved.fileId!=='string'||
          !/^[A-Za-z0-9_-]{1,200}$/.test(saved.fileId))
         fail(502,'Archived portrait identity differs from live bundle');
       const reply=await signed(m,{action:'managed_file',fileId:saved.fileId});
       const encoded=reply?.base64;
       if(reply?.success!==true||reply.schoolId!==b.schoolId||
          reply.mime!==pointer.mime||typeof encoded!=='string'||
          encoded.length!==Math.ceil(pointer.sizeBytes/3)*4||
          !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded))
         fail(502,'Signed school Drive portrait readback missing');
       const bytes=Buffer.from(encoded,'base64');
       if(bytes.length!==pointer.sizeBytes||
          bytes.toString('base64')!==encoded||hash(bytes)!==pointer.sha256)
         fail(502,'Archived portrait bytes differ from published SHA');
       const current=await liveSync.command(b.schoolId,{
         command:'ownerBundle',role:session.role,personId:session.personId});
       if(current?.found!==true||current.schoolId!==b.schoolId||
          current.bundleId!==bundle.bundleId||current.noPhoto===true||
          current.portrait?.id!==pointer.id||
          current.portrait?.sha256!==pointer.sha256)
         fail(409,'Published portrait changed during verified archive read');
       file={success:true,schoolId:b.schoolId,bundleProtocol:1,
         bundleId:bundle.bundleId,kind:'photo',id:pointer.id,
         mime:pointer.mime,sizeBytes:bytes.length,sha256:pointer.sha256,
         base64:encoded,ownerRole:session.role,personId:session.personId,
         fileId:saved.fileId,archiveReady:true};
     }
     if(file.ownerRole!==session.role||file.personId!==session.personId||
        file.sha256!==pointer.sha256||file.mime!==pointer.mime||
        file.sizeBytes!==pointer.sizeBytes)
       fail(403,'Another person portrait is not accessible');
     return {...file,projectId:b.schoolId,mobileAtomicPortrait:true,
       available:true,portraitRevision:'atomic-'+bundle.bundleId,
       contentHash:file.sha256,...cardContext};
   }
   if(bundle?.found!==true)return {success:true,schoolId:b.schoolId,
     projectId:b.schoolId,mobileAtomicIdCard:true,available:false,...cardContext};
   if(bundle.schoolId!==b.schoolId||bundle.bundleProtocol!==1||
      bundle.mime!=='application/pdf'||!/^[a-f0-9]{64}$/.test(bundle.sha256||''))
     fail(502,'Published atomic card identity invalid');
   const file=await publishedBundleBytes(b.schoolId,bundle.bundleId,'idCard',bundle.id);
   if(file.ownerRole!==session.role||file.personId!==session.personId||
      file.sha256!==bundle.sha256)
     fail(403,'Another person ID card is not accessible');
   return {...file,projectId:b.schoolId,mobileAtomicIdCard:true,available:true,
     documentRevision:'atomic-'+bundle.bundleId,contentHash:file.sha256,
     noPhoto:bundle.noPhoto===true,...cardContext};
  }
  if(b.request.action==='mobile_atomic_document'){
   // TEST-only mobile document viewer; exact original document and signed
   // student generation. No arbitrary school document ID can cross tenants.
   if(!atomicBundleTestSchools.includes(b.schoolId)||!liveSync.enabled(b.schoolId))
     fail(412,'Atomic school documents are not enabled','ATOMIC_BUNDLE_TEST_DISABLED');
   const kind=b.request.kind,documentId=b.request.documentId;
   if(!['receipt','marksheet'].includes(kind)||
      typeof documentId!=='string'||documentId.length<1||
      documentId.length>200||documentId.includes('/')||
      ['.','..','__proto__','constructor','prototype'].includes(documentId))
     fail(400,'Invalid student financial document request');
   const session=await signed(m,{action:'managed_mobile',
     request:{action:'mobile_session_verify',sessionToken:b.request.sessionToken},
     lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}});
   if(session?.success!==true||session.schoolId!==b.schoolId||
      session.role!=='student'||typeof session.personId!=='string'||
      session.personId.length<1)
     fail(403,'Student session does not own requested financial document');
   const role=kind==='receipt'?'feeReceipt':'marksheet';
   const bundle=await liveSync.command(b.schoolId,{command:'ownerFinancialBundle',
     role,personId:session.personId,documentId});
   if(bundle?.found!==true)
     return {success:true,schoolId:b.schoolId,projectId:b.schoolId,
       mobileAtomicDocument:true,available:false,...cardContext};
   if(bundle.schoolId!==b.schoolId||bundle.bundleProtocol!==1||
      bundle.documentId!==documentId||bundle.kind!==kind||
      bundle.mime!=='application/pdf'||!/^[a-f0-9]{64}$/.test(bundle.sha256||''))
     fail(502,'Authenticated financial document pointer invalid');
   const file=await publishedBundleBytes(b.schoolId,bundle.bundleId,kind,bundle.id);
   if(file.ownerRole!==role||file.personId!==session.personId||
      file.sha256!==bundle.sha256||file.id!==bundle.id)
     fail(403,'Another student financial document is not accessible');
   return {...file,projectId:b.schoolId,mobileAtomicDocument:true,
     available:true,documentId,documentRevision:'atomic-'+bundle.bundleId,
     contentHash:file.sha256,...cardContext};
  }
  if(['mobile_complaint','mobile_complaints'].includes(b.request.action)){
   const result=await require('./mobile-complaints').createMobileComplaints({db,now,fail,verify:async details=>signed(m,{action:'managed_mobile',request:{...b.request,action:details?'mobile_dashboard':'mobile_session_verify',afterSignal:true},lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}})})(b.schoolId,b.request);
   return {...result,...cardContext,policyExpiresAt:Math.min(e.expiresAt,now()+72*3600000)};
  }
  if(b.request.action==='mobile_attendance_status'){
   const permit=verifyAttendanceIdentity(b.schoolId,b.request),ids=b.request.operationIds;
   if(!Array.isArray(ids)||ids.length<1||ids.length>25||ids.some(id=>!/^[a-f0-9]{64}$/.test(id))||new Set(ids).size!==ids.length)fail(400,'Invalid attendance status batch');
   const rows=await Promise.all(ids.map(id=>attendanceRow(b.schoolId,id)));
   const operations=rows.map((row,index)=>{
    if(!row.exists)return {operationId:ids[index],state:'unknown'};
    const value=row.data();if(value.schoolId!==b.schoolId)fail(403,'Another school is not accessible');
    const payload=value.attendancePayloadPurged===true?(require('./attendance-payload-receipt').attendanceReceiptOwns({schoolId:b.schoolId,operationId:ids[index],row:value,permit})?{personId:permit.personId,documentId:permit.documentId,role:permit.role}:null):value.payloadTransport==='cloudflare-v1'?cloudflareSync.decryptAttendance(value.payload):JSON.parse(unprotect(value.payload,encryptionKey));
    if(!payload)fail(403,'Another person attendance is not accessible');
    const exact=payload.personId===permit.personId&&(payload.documentId??payload.personId)===permit.documentId;
     const legacy=payload.documentId===undefined&&payload.personId===permit.documentId&&ids[index]===hash(JSON.stringify([b.schoolId,permit.role,permit.personId,value.day,value.mode]));
     if((!exact&&!legacy)||payload.role!==permit.role)fail(403,'Another person attendance is not accessible');
    return {operationId:ids[index],state:value.state,createdAt:value.createdAt,
      ...(value.state==='completed'?{completedAt:value.completedAt}:{})};
   });
   return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,operations,...cardContext};
  }
  if(b.request.action==='mobile_class_attendance_status'){
   const permit=verifyAttendanceIdentity(b.schoolId,b.request),ids=b.request.operationIds;
   if(permit.role!=='teacher'||!Array.isArray(ids)||ids.length!==1||!/^[a-f0-9]{64}$/.test(ids[0]))fail(400,'Invalid class attendance status');
   const found=await attendanceRow(b.schoolId,ids[0]),row=found.exists?found.data():null;
   if(!row||row.mode!=='class'||row.schoolId!==b.schoolId||row.actorPersonId!==permit.personId||row.actorDocumentId!==permit.documentId)
     fail(409,'Class attendance receipt unavailable; school review required','CLASS_ATTENDANCE_REVIEW');
   const proof=row.attendanceOwnerReceipt;
   const verified=row.state==='completed'&&row.attendancePayloadPurged===true&&proof?.version===1&&proof.driveVerified===true&&
     proof.schoolId===b.schoolId&&proof.operationId===ids[0]&&proof.mode==='class'&&proof.role==='teacher'&&proof.classId===row.classId&&proof.day===row.day&&
     /^[a-f0-9]{64}$/.test(proof.requestHash||'')&&/^[a-f0-9]{64}$/.test(proof.payloadHash||'')&&
     proof.personId===row.actorPersonId&&proof.documentId===row.actorDocumentId&&proof.submissionHash===row.submissionHash&&proof.rosterCount===row.rosterCount&&
     Number.isSafeInteger(row.rosterCount)&&row.rosterCount>0&&row.verifiedCount===row.rosterCount;
   return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,operations:[{operationId:ids[0],
     state:row.state==='completed'&&!verified?'needsAttention':row.state,createdAt:row.createdAt,
     totalCount:row.rosterCount,verifiedCount:row.verifiedCount||0,...(verified?{completedAt:row.completedAt}:{})}],...cardContext};
  }
  if(b.request.action==='mobile_class_submit'){
   const request=b.request,permit=verifyAttendanceIdentity(b.schoolId,request);
   if(permit.role!=='teacher'||!edgeEnabled(b.schoolId))fail(409,'Verified Cloudflare class attendance is unavailable','CLASS_ATTENDANCE_REVIEW');
   if(!/^(?:[1-9]|1[0-2])$/.test(request.classId)||!/^\d{4}-\d{2}-\d{2}$/.test(request.day)||
      !Array.isArray(request.marks)||request.marks.length<1||request.marks.length>500)fail(400,'Invalid class attendance');
   const marks=request.marks.slice().sort((a,b)=>String(a?.[0])<String(b?.[0])?-1:String(a?.[0])>String(b?.[0])?1:0);
   if(marks.some(mark=>!Array.isArray(mark)||mark.length!==3||typeof mark[0]!=='string'||typeof mark[1]!=='string'||
     !['present','absent','leave'].includes(mark[2]))||new Set(marks.map(mark=>mark[0])).size!==marks.length)
     fail(400,'Invalid class attendance');
   const operationId=hash(JSON.stringify([b.schoolId,'teacher','class:'+request.classId,request.day,'class'])),submissionHash=hash(JSON.stringify(marks));
   // A lost network response, including after midnight, may recover only the
   // identical already-admitted operation. No new expired grant is accepted.
   const previous=await attendanceRow(b.schoolId,operationId);
   if(previous.exists){
    const row=previous.data();
    if(row.mode!=='class'||row.schoolId!==b.schoolId||row.actorPersonId!==permit.personId||row.actorDocumentId!==permit.documentId||
       row.submissionHash!==submissionHash||row.rosterCount!==marks.length)
     fail(409,'Class already submitted; school review required','CLASS_ATTENDANCE_CONFLICT');
    if(previous.source!=='cloudflare')fail(409,'Class attendance receipt needs school review','CLASS_ATTENDANCE_REVIEW');
    if(row.state!=='staging')
      return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,accepted:true,duplicate:true,operationId,cloudflareAccepted:true,...cardContext};
    // R2 staging is not a durable admission ACK. Resume the exact staged
    // original envelope instead of substituting a new encrypted request.
    const resumed=await edgeQueue(b.schoolId).enqueue({schoolId:b.schoolId,role:'teacher',personId:'class:'+row.classId,day:row.day,mode:'class',
      classAdmission:{...row,rosterCount:row.rosterCount},payload:row.payload});
    return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,...resumed,cloudflareAccepted:true,driveState:'pending',...cardContext};
   }
   if(request.day!==permit.day||request.day!==new Date(now()+19800000).toISOString().slice(0,10))
    fail(409,'Class attendance date expired; school review required','CLASS_ATTENDANCE_REVIEW');
   const approval=await signed(m,{action:'managed_mobile',request:{...request,marks,action:'mobile_class_validate'},
    lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}});
   const a=approval.classAdmission;
   if(approval.classAdmissionDenied||!a||a.version!==1||a.schoolId!==b.schoolId||a.actorPersonId!==permit.personId||
     a.actorDocumentId!==permit.documentId||a.operationId!==operationId||a.classId!==request.classId||a.day!==request.day||
     a.submissionHash!==submissionHash||a.rosterHash!==request.rosterHash||!Array.isArray(a.roster)||a.roster.length!==marks.length||
     !Array.isArray(a.marks)||hash(JSON.stringify(a.marks))!==submissionHash||!Number.isSafeInteger(a.approvedAt)||
     a.approvedAt>now()+120000||now()-a.approvedAt>120000)
    fail(409,'Class permission, roster, check-in, GPS or schedule needs school review','CLASS_ATTENDANCE_REVIEW');
   // The signed admission is sufficient for the trusted delivery owner.
   // Never retain raw QR, session or device credentials in a class payload.
   const original=JSON.stringify({action:'mobile_class_commit',role:'teacher',
     personId:permit.personId,documentId:permit.documentId,classAdmission:a,clientCapturedAt:a.capturedAt});
   if(Buffer.byteLength(original)>175000)fail(413,'Class attendance exceeds verified payload size; original capture retained','CLASS_ATTENDANCE_REVIEW');
   const result=await edgeQueue(b.schoolId).enqueue({schoolId:b.schoolId,role:'teacher',personId:'class:'+a.classId,day:a.day,mode:'class',
     classAdmission:{...a,rosterCount:marks.length},payload:protect(original,encryptionKey)});
   // Discovery is independent of durable admission. Windows also performs
   // bounded receipt lookup, so loss of a notification cannot lose a class.
   void notifyChanged(b.schoolId,operationId,false).catch(()=>{});
   return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,...result,cloudflareAccepted:true,driveState:'pending',...cardContext};
  }
  if(b.request.action==='mobile_mark_attendance'&&b.request.attendancePermit){
   const permit=verifyAttendance(b.schoolId,b.request);
   if(cardReaderEnforced)cardReader.verifyCapture({schoolId:b.schoolId,request:b.request});
   const captured=b.request.clientCapturedAt;
   if(captured!==undefined&&(!Number.isSafeInteger(captured)||captured<=0||captured>now()+120000||new Date(captured+19800000).toISOString().slice(0,10)!==permit.day))fail(409,'Attendance capture date needs school review; original data retained.','ATTENDANCE_CAPTURE_REVIEW');
   const result=await (edgeEnabled(b.schoolId)?edgeQueue(b.schoolId):queue).enqueue({schoolId:b.schoolId,role:permit.role,personId:permit.personId,day:permit.day,mode:b.request.mode==='exit'?'exit':'entry',payload:protect(JSON.stringify({...b.request,personId:permit.personId,documentId:permit.documentId,attendancePermit:undefined}),encryptionKey)});
   if(!edgeEnabled(b.schoolId))attendanceWake();
   return {success:true,schoolId:b.schoolId,projectId:b.schoolId,syncProtocol:2,...result,...(!cardReaderEnforced&&edgeEnabled(b.schoolId)?{cloudflareLane:cloudflareSync.grant(permit)}:{}),...cardContext};
  }
  const body={action:'managed_mobile',request:b.request,lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}};
  const noticeMigrationState=liveSync.enabled(b.schoolId)?await liveMigration.state(b.schoolId,'school_notices'):'legacy';
  const liveNotices=noticeMigrationState==='active';
  const driveNotices=liveSync.enabled(b.schoolId)&&await liveMigration.rolledBack(b.schoolId,'school_notices');
  let result=edgeEnabled(b.schoolId)&&b.request.action==='mobile_notice'
   ?await signed(m,{...body,request:{...b.request,action:'mobile_session_verify'}})
   :b.request.action==='mobile_dashboard'&&b.request.afterSignal!==true
   ?await readView(m.schoolId,body,()=>signed(m,body),true):await signed(m,body);
  if(b.request.action==='mobile_class_roster'&&result.classAttendance&&edgeEnabled(b.schoolId)){
   const info=result.classAttendance;
   if(/^(?:[1-9]|1[0-2])$/.test(info.classId||'')&&/^\d{4}-\d{2}-\d{2}$/.test(info.day||'')){
    const id=hash(JSON.stringify([b.schoolId,'teacher','class:'+info.classId,info.day,'class']));
    const found=await attendanceRow(b.schoolId,id);
    if(found.exists){const row=found.data();if(row.schoolId!==b.schoolId||row.classId!==info.classId||row.day!==info.day||row.mode!=='class')fail(409,'Class receipt needs review','CLASS_ATTENDANCE_REVIEW');
      result={...result,classAttendance:{...info,submissionState:row.state}};}
   }
  }
  if(edgeEnabled(b.schoolId)&&['mobile_dashboard','mobile_notice'].includes(b.request.action)){
   if(noticeMigrationState==='rolling_back')fail(503,'Verified rollback pending; notices retained','LIVE_ROLLBACK_PENDING');
   const state=liveNotices?await (async()=>{
    const view=await liveGateway.records(b.schoolId,{operation:'read',collection:'school_notices',syncProtocol:2,liveProtocol:1},record=>signedRequest(m,record));
    return {records:view.records,revision:view.collectionRevision};
   })():driveNotices?await (async()=>{
    const view=await signedRequest(m,{action:'managed_records',operation:'read',collection:'school_notices',syncProtocol:2});
    if(view.syncProtocol!==2||!view.records||typeof view.collectionRevision!=='string')fail(503,'School notices verification pending','LIVE_ROLLBACK_UNVERIFIED');
    return {records:view.records,revision:view.collectionRevision};
   })():await cloudflareSync.notices(b.schoolId,()=>noticeBaseline(b.schoolId));
   if(b.request.action==='mobile_notice'){const record=state.records[b.request.noticeId];if(!record||record._syncDeleted)fail(404,'School notice unavailable');result={...result,notice:record};}
   else {
    const rows=Object.entries(state.records).filter(([,r])=>!r._syncDeleted).map(([id,r])=>({...r,id,_noticeRevision:r._syncRevision})).sort((a,b)=>Number(b.timestamp||b.createdAt||0)-Number(a.timestamp||a.createdAt||0)).slice(0,100);
    result={...result,unchanged:false,notices:rows,revisions:{...result.revisions,notices:state.revision},cloudflareNoticesVersion:1};
    if(b.request.mobileRecordDeltaVersion===1){result.mobileRecordDeltaVersion=1;result.groupRecordDeltas={...result.groupRecordDeltas,notices:{ids:rows.map(r=>r.id)}};result.notices=rows.map(r=>({...r,_mobileRecordId:r.id,_mobileRecordRevision:hash(JSON.stringify(r))}));delete result.noticesDelta;delete result.noticeIds;}
    else {result.noticesDelta=true;result.noticeIds=rows.map(r=>r.id);}
   }
  }
  if(b.request.action==='mobile_dashboard'&&
     atomicBundleTestSchools.includes(b.schoolId)&&liveSync.enabled(b.schoolId)){
   // TEST-only discovery. The signed school storage session, not client
   // supplied person IDs, decides which ID Card the Android app can see.
   const session=await signed(m,{action:'managed_mobile',
     request:{action:'mobile_session_verify',sessionToken:b.request.sessionToken},
     lease:{schoolId:m.schoolId,expiresAt:lease(m).expiresAt}});
   if(session?.success===true&&session.schoolId===b.schoolId&&
      ['student','teacher'].includes(session.role)&&
      typeof session.personId==='string'){
     // A verified negative owner lookup must revoke an old PDF/photo cache
     // pointer. Do not silently retain a deleted or photo-free generation.
     result.atomicBundleDiscoveryVersion=1;
     const bundle=await liveSync.command(b.schoolId,{command:'ownerBundle',
       role:session.role,personId:session.personId});
     if(bundle?.found===true&&bundle.schoolId===b.schoolId&&
        bundle.bundleProtocol===1&&bundle.mime==='application/pdf'&&
        /^[a-f0-9]{64}$/.test(bundle.sha256||'')){
       result.atomicIdCardBundle={bundleId:bundle.bundleId,
         id:bundle.id,sha256:bundle.sha256,
         noPhoto:bundle.noPhoto===true};
       if(bundle.portrait&&bundle.noPhoto!==true&&
          typeof bundle.portrait.id==='string'&&
          /^[a-f0-9]{64}$/.test(bundle.portrait.id)&&
          typeof bundle.portrait.sha256==='string'&&
          /^[a-f0-9]{64}$/.test(bundle.portrait.sha256))
         result.atomicPortraitBundle={
           bundleId:bundle.bundleId,id:bundle.portrait.id,
           sha256:bundle.portrait.sha256,mime:bundle.portrait.mime,
           sizeBytes:bundle.portrait.sizeBytes,
         };
     }
   }
  }
  if(b.request.action==='mobile_mark_attendance')await changeHint(m.schoolId,'attendance_records');
   if(b.request.action==='mobile_leave_request')await changeHint(m.schoolId,'school_settings');
    if(b.request.action==='mobile_profile_update'){invalidate(m.schoolId);await changeHint(m.schoolId,'students_directory');}
    if(b.request.action==='mobile_notice_create'){
     const notice=result.notice;
     if(!notice||notice.schoolId!==m.schoolId||notice.kind!=='mobile_notice')fail(502,'Mobile notice acknowledgement is invalid');
     const recipients=result.recipientPersonIds;
     delete result.recipientPersonIds;
     invalidate(m.schoolId);
     try{
      await changeHint(m.schoolId,'school_settings');
      if(notice.audience==='school')await notifyChanged(m.schoolId,notice.id,true);
      else await notifyMobileNoticeRecipients(m.schoolId,notice.id,recipients);
     }catch(error){
      try{pushDiagnostics({event:'managed_mobile_notice_push_failure',code:error?.code||'FCM_UNAVAILABLE'});}catch{}
     }
    }
  if(['mobile_logout','mobile_mark_attendance','mobile_leave_request','mobile_complaint','mobile_profile_update','mobile_notice_create'].includes(b.request.action))invalidate(m.schoolId);
  const verifiedCard=b.request.action==='mobile_login'?await cardReader.verifyLogin({schoolId:b.schoolId,role:b.request.role,personId:b.request.personId,linkToken:b.request.linkToken,deviceId:b.request.deviceId,cardIssueId:b.request.cardIssueId},result):cardContext;
  await registerDevice(b.schoolId,b.request,result);
  if(result.attendancePolicy) result.attendancePermit=attendancePermit(b.schoolId,b.request.sessionToken||result.sessionToken,result.attendancePolicy,e.expiresAt);
  if(result.attendancePolicy) result.attendanceStatus={version:result.attendancePolicy.scheduleVersion===1?1:0,day:result.attendancePolicy.day,recorded:result.attendancePolicy.recorded===true,verifiedAbsent:result.attendancePolicy.verifiedAbsent===true,checkedOut:result.attendancePolicy.checkedOut===true,...(typeof result.attendancePolicy.open==='boolean'?{open:result.attendancePolicy.open}:{}),scheduleRole:result.attendancePolicy.scheduleRole??null,schedule:result.attendancePolicy.schedule??null};
  if(!cardReaderEnforced&&edgeEnabled(b.schoolId)&&result.attendancePermit){const permit=JSON.parse(Buffer.from(result.attendancePermit.split('.')[0],'base64url').toString('utf8'));result.cloudflareLane=cloudflareSync.grant(permit);}
  delete result.attendancePolicy;
  if(result.success===true&&b.request.appearanceProtocol===1&&['mobile_login','mobile_dashboard'].includes(b.request.action)){
   try{result.publishedAppearance=await cachedRead(mobileAppearanceCache,'published',()=>windowsTheme.read());}catch{/* Appearance must not deny school access. */}
  }
  return {...result,...verifiedCard,policyExpiresAt:Math.min(e.expiresAt,now()+72*3600000)};
 }
 const m=await identity(req,b.schoolId);
 m.edgeDeliveryVersion=b.edgeDeliveryVersion===1?1:0;
 const deviceDecision=await deviceAccess.authorize({req,body:b,identity:m,entitlement:lease(m)});if(deviceDecision.handled)return deviceDecision.result;
 if(action==='managed/mobile-login-codes/list'||action==='managed/mobile-login-codes/reveal'){
  if(!lease(m).allowed||!await schoolOtpReady(m))fail(403,'Mobile login codes are unavailable');
  if(action.endsWith('/list'))return {success:true,schoolId:m.schoolId,requests:await mobileLoginOtp.listSchoolCodes(m.schoolId)};
  return {success:true,schoolId:m.schoolId,...await mobileLoginOtp.revealSchoolCode({
   schoolId:m.schoolId,principal:{schoolId:m.schoolId,role:b.role,personId:b.personId},requestId:b.requestId})};
 }
 if(action.startsWith('managed/app-lock/otp/')){
  fail(400,'Email OTP App Lock recovery has been retired. Update the Windows app.');
 }
 if(action==='managed/app-lock/recovery/verify'||action==='managed/app-lock/recovery/consume'){
  if(!lease(m).allowed)fail(403,'School licence is inactive');
  return schoolAppLockRecovery(action,b,m,await deviceAccess.themeDevices(req,m));
 }
 if(action==='managed/admin/security'){
  if(!lease(m).allowed)fail(403,'School licence is inactive');
  return schoolAdminSecurity.handle(b,m);
 }
 if(action==='managed/repair-knowledge/pull'){if(!lease(m).allowed)fail(403,'School licence is inactive');return {success:true,schoolId:m.schoolId,...await repairKnowledge.pull(m,b.observation||{})};}
 if(['managed/support/list','managed/support/changes','managed/support/create','managed/support/createWithScreenshot','managed/support/thread','managed/support/reply','managed/support/resolve','managed/support/markResolved','managed/support/attachment','managed/support/readReceipts'].includes(action))return createManagedSupport({db,now,fail})(action,b,m);
 // A restored Firebase session predates enrollment on existing PCs. Optional
 // directory admission is background metadata, never a new school-data gate.
 if(action==='managed/session'&&deviceEnrollmentEnabled&&!deviceManagementEnabled&&!deviceAccessEnforced)
  scheduleHint(()=>deviceAccess.observeSession(req,b,m,lease(m)).catch(()=>{}));
 if(action==='managed/theme/unlock'){
  if(!lease(m).allowed)fail(403,'School licence is inactive');
  const devices=await deviceAccess.themeDevices(req,m);
  return {success:true,schoolId:m.schoolId,activation:'app-lock-unlock-v2',windowsTheme:await windowsTheme.unlock(m.schoolId,devices.deviceId,devices.devices)};
 }
 if(action==='managed/theme/state'){
  if(!lease(m).allowed)fail(403,'School licence is inactive');
  const devices=await deviceAccess.themeDevices(req,m);
  return {success:true,schoolId:m.schoolId,windowsTheme:await windowsTheme.schoolState(m.schoolId,devices.deviceId,b.locked,devices.devices)};
 }
 if(action==='managed/presence'){
  const p=verifiedPresence(b.presenceToken);if(p.schoolId!==m.schoolId||p.uid!==m.uid)fail(403,'Another school is not accessible');
  await db.doc('platform_schools/'+m.schoolId).set({lastSeenAt:now()},{merge:true});return {success:true,schoolId:m.schoolId};
 }
 if(action==='managed/session'){const access=lease(m);let appearance;if(b.appearance===true){appearance={...DEFAULT_THEME};try{appearance=await windowsTheme.readSchool(m.schoolId);}catch(_){/* Presentation failure must not deny school access. */}}const registration=await db.doc('school_registration_profiles/'+m.schoolId).get();const account=await db.doc('platform_schools/'+m.schoolId).get();access.registrationState=registration.exists?'complete':account.data()?.registrationState==='new'?'new':'unknown';const nextSeen=access.allowed?now():0,prevSeen=Number(account.data()?.lastSeenAt||0);if((nextSeen===0&&prevSeen!==0)||(nextSeen>0&&Math.abs(nextSeen-prevSeen)>=45000))await db.doc('platform_schools/'+m.schoolId).set({lastSeenAt:nextSeen},{merge:true});const storage=await db.doc('school_storage_private/'+m.schoolId).get();return {...access,...(appearance?{windowsTheme:appearance}:{}),deviceEnforced:deviceDecision.deviceEnforced===true,...(deviceDecision.deviceManaged===true?{deviceManaged:true,device:deviceDecision.device}:{}),...(deviceDecision.deviceEnforced===true?{device:deviceDecision.device,offlineLease:deviceDecision.offlineLease,offlineExpiresAt:deviceDecision.offlineExpiresAt}:{}),presenceToken:presence(m,access),storageReady:storage.exists&&storage.data().ready===true,scriptUrl:storage.exists&&storage.data().ready===true?(storage.data().url||''):'',storageMode:storage.exists&&storage.data().ready===true?(storage.data().mode||''):'',googleEmail:storage.exists&&storage.data().ready===true?(storage.data().googleEmail||''):''};}
 if(action==='managed/disconnect'){invalidate(m.schoolId);await db.doc('platform_schools/'+m.schoolId).set({lastSeenAt:0},{merge:true});return {success:true};}
  if(action==='managed/notifications/list'){
   const [allSnap,schoolSnap]=await Promise.all([
    db.collection('platform_developer_notifications/all/messages').orderBy('createdAt','desc').limit(50).get(),
    db.collection('platform_developer_notifications/'+m.schoolId+'/messages').orderBy('createdAt','desc').limit(50).get(),
   ]);
   const items=[...allSnap.docs.map(d=>({id:d.id,audience:'all',...(d.data()||{})})),...schoolSnap.docs.map(d=>({id:d.id,audience:m.schoolId,...(d.data()||{})}))].sort((a,b)=>Number(b.createdAt||0)-Number(a.createdAt||0));
   return {success:true,schoolId:m.schoolId,messages:items};
  }
 if(action==='managed/summary'){
  if(!lease(m).allowed||m.entitlement.status!=='trial'&&m.entitlement.activated!==true)fail(403,'School licence is inactive');
  const school=await db.doc('platform_schools/'+m.schoolId).get();
  const cached=school.data()||{};
  if(Number.isSafeInteger(cached.summaryAt)&&cached.summaryAt>0&&cached.summaryAt<=now()&&now()-cached.summaryAt<300000&&Number.isSafeInteger(cached.studentCount)&&cached.studentCount>=0&&Number.isSafeInteger(cached.driveBytes)&&cached.driveBytes>=0)return {success:true,schoolId:m.schoolId,cached:true,studentCount:cached.studentCount,driveBytes:cached.driveBytes,partial:cached.driveBytesPartial===true,measuredAt:cached.summaryAt};
  const result=await signed(m,{action:'managed_summary'});
  if(!Number.isSafeInteger(result.studentCount)||result.studentCount<0||!Number.isSafeInteger(result.driveBytes)||result.driveBytes<0||typeof result.partial!=='boolean')fail(502,'Invalid school storage summary');
  await db.doc('platform_schools/'+m.schoolId).set({studentCount:result.studentCount,driveBytes:result.driveBytes,driveBytesPartial:result.partial===true,summaryAt:now()},{merge:true});return {success:true,schoolId:m.schoolId,cached:false,studentCount:result.studentCount,driveBytes:result.driveBytes,partial:result.partial===true,measuredAt:now()};
 }
 if(action==='managed/licence/activate'){const t=now();if(hash(String(b.key||'').trim().toUpperCase())!==m.entitlement.licenseHash||!lease(m).allowed)fail(403,'Licence does not belong to this school or has expired');const ref=db.doc('school_entitlements/'+m.schoolId),statusRef=db.doc('platform_license_status/'+m.entitlement.licenseHash);
 await db.runTransaction(async tx=>{const [current,statusSnap]=await Promise.all([tx.get(ref),tx.get(statusRef)]);const e=current.data(),s=statusSnap.exists?statusSnap.data():null;if(!e||e.active!==true||e.blocked===true||e.licenseHash!==m.entitlement.licenseHash||!s||s.revoked!==false||s.schoolId!==m.schoolId||Number(e.expiresAt)<=t||Number(e.startsAt||0)>t)fail(403,'School licence changed or access was blocked');tx.set(ref,{activated:true,activatedAt:e.activatedAt||t},{merge:true});});invalidate(m.schoolId);return {...lease(m),activated:true,status:'licensed'};}
 if(!lease(m).allowed||(m.entitlement.status!=='trial'&&m.entitlement.activated!==true))fail(403,'Activate the school licence before normal operations');
 if(action.startsWith('managed/id-library/'))return globalIdCards.schoolAction(action.substring('managed/id-library/'.length),b,m);
 if(action==='managed/features')return templatePolicy(m);
 if(action==='managed/features/template-upload')return requireTemplateUpload(m);
 if(action==='managed/mobile/health'){
  // Authenticated PC/device probe. Never mint a student session or heartbeat.
  const state=await mobileState(m.schoolId),school=state.school,entitlement=state.entitlement;
  if(!school||school.managed!==true||school.deletedAt||!entitlement||!entitlement.active||entitlement.blocked)
   fail(403,'Unable to connect: school is unavailable');
  const e={...entitlement};
  if(e.status!=='trial'){
   const licence=state.licence;
   if(!licence||licence.revoked!==false||licence.schoolId!==m.schoolId)fail(403,'School licence is inactive');
   const end=licence.expiresAt;e.expiresAt=typeof end?.toMillis==='function'?end.toMillis():Number(end||0);
  }
  const mobileIdentity={schoolId:m.schoolId,entitlement:e},access=lease(mobileIdentity);
  if(!access.allowed||(e.status!=='trial'&&e.activated!==true))fail(403,'School licence is inactive');
  const result=await signedRequest(m,{action:'managed_mobile',
   request:{action:'mobile_project_info'},lease:{schoolId:m.schoolId,expiresAt:access.expiresAt}});
  if(result.success!==true||result.schoolId!==m.schoolId||result.projectId!==m.schoolId||result.mobileProtocol!==3)
   fail(502,'Mobile server readiness could not be verified','MOBILE_HEALTH_UNVERIFIED');
  return {success:true,schoolId:m.schoolId,mobileHealthVersion:1,mobileReady:true,mobileProtocol:3,observedAt:now()};
 }
 if(typeof action==='string'&&action.startsWith('managed/live/')){
  if(action==='managed/live/rollout-status')return require('./live-sync-rollout-status').rolloutStatus({schoolId:m.schoolId,enabled:liveSync.enabled(m.schoolId),db,edge:cloudflareSync,readDrive:body=>signedRequest(m,body)});
  if(!liveSync.enabled(m.schoolId))fail(412,'Live sync is not enabled for this school','LIVE_SYNC_DISABLED');
  if(b.liveProtocol!==1)fail(412,'Live sync protocol negotiation required','LIVE_PROTOCOL_REQUIRED');
  const operation=action.slice('managed/live/'.length);
  if(operation==='uid-status'){
   const result=await liveSync.command(m.schoolId,{command:'uidStatus'});
   if(result?.schoolId!==m.schoolId||result.uidProtocol!==1||
      !['test_ready','migration_required','recovery_required'].includes(result.state))
    fail(502,'School UID status could not be verified','UID_STATUS_UNVERIFIED');
   return {success:true,...result};
  }
  if(operation==='uid-reserve'){
   // The school administrator's session and licence are verified above.
   // A client supplies an immutable owner binding, never a UID/name/serial.
   if(!['students_directory','teachers_directory','staff_payroll_directory'].includes(b.collection)||
      typeof b.id!=='string'||!/^[^/]{1,200}$/.test(b.id)||
      ['.','..','__proto__','constructor','prototype'].includes(b.id)||
      !/^p-[a-f0-9]{32,64}$/.test(b.generation||''))
    fail(400,'Verified person identity required','UID_OWNER_INVALID');
   await liveMigration.assertCohortAdmission(m.schoolId,'school_config');
   let record;
   if(b.collection==='staff_payroll_directory'){
    const directory=await personLifecycle.read(m.schoolId,'school_settings','staff_payroll_directory');
    const matches=Array.isArray(directory?.staff)
     ?directory.staff.filter(row=>row?.id===b.id||row?.mobileStableId===b.generation):[];
    if(directory?._syncDeleted!==true&&matches.length===1&&matches[0].id===b.id){
     const staff=matches[0];
     record={id:staff.id,mobileStableId:staff.mobileStableId,name:staff.name,
      role:staff.role,active:staff.active,_syncDeleted:staff._syncDeleted,deleted:staff.deleted};
    }
   }else{
    await liveMigration.assertCohortAdmission(m.schoolId,b.collection);
    const current=await liveSync.read(m.schoolId,b.collection,b.id,record=>signedRequest(m,record));
    if(current?.schoolId===m.schoolId&&current.liveProtocol===1&&
       current.record?.schoolId===m.schoolId&&current.record._syncRevision===current.recordRevision)
     record=current.record;
   }
   if(!record||record.mobileStableId!==b.generation||
      record._syncDeleted===true||record.deleted===true||record.active===false)
    fail(409,'Person changed or pending cloud save','UID_OWNER_CHANGED');
   const result=await liveSync.command(m.schoolId,{command:'uidReservePerson',
     collection:b.collection,id:b.id,generation:b.generation,record});
   if(result?.schoolId!==m.schoolId||result.uidProtocol!==1||result.personId!==b.generation||
      typeof result.universalUid!=='string'||result.reservationId!=='universal_uid_v1_'+b.generation||
      !['pending','verified'].includes(result.backupState))
    fail(502,'School UID reservation could not be verified','UID_RESERVATION_UNVERIFIED');
   if(result.created===true)await changeHint(m.schoolId,'school_config',result.reservationId);
   return {success:true,...result};
  }
  if(operation==='settle-test-student-slot-review'){
   if(!atomicBundleTestSchools.includes(m.schoolId))fail(412,'Atomic bundle pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   if(!/^[a-f0-9]{64}$/.test(b.id||'')||!/^[a-f0-9]{64}$/.test(b.successorId||'')||
      !/^TEST2-DEMO-\d{6}$/.test(b.recordId||''))
    fail(400,'Exact synthetic student slot receipts required');
   const source=await signedRequest(m,{action:'managed_records',operation:'read',
     collection:'students_directory',id:b.recordId,syncProtocol:2});
   const current=source.records?.[b.recordId];
   if(source.syncProtocol!==2||source.pointRead!==true||current?.schoolId!==m.schoolId||
      current.syntheticTest!==true||current._syncDeleted===true||
      !/^p-[a-f0-9]{32,64}$/.test(current.mobileStableId||'')||
      !/^[A-Za-z0-9_-]{16,100}$/.test(current._syncOperationId||'')||
      typeof current._syncRevision!=='string'||!current._syncRevision)
    fail(409,'Signed current synthetic student proof required','STUDENT_SLOT_SUCCESSOR_UNVERIFIED');
   const result=await cloudflareSync.rpc(m.schoolId,'records',{command:'settleTestStudentSlotReview',
     id:b.id,successorId:b.successorId,recordId:b.recordId,generation:current.mobileStableId,
     operationId:current._syncOperationId,revision:current._syncRevision});
   if(result?.schoolId!==m.schoolId||result.id!==b.id||result.successorId!==b.successorId||
      result.state!=='superseded')fail(503,'Student slot review settlement unverified');
   return {success:true,...result};
  }
  const requirePayrollBackup=async()=>{
   const health=await signedRequest(m,{action:'managed_health'});
   if(health?.success!==true||health.schoolId!==m.schoolId||health.storageReady!==true||
      health.payrollLedgerVersion!==2||health.payrollLeaveVersion!==1||health.payrollRecoveryBackupVersion!==1)
    fail(412,'Deploy the updated school-owner Apps Script before paired salary recovery','PAYROLL_SCRIPT_UPGRADE_REQUIRED');
  };
  if(operation==='payroll-recovery-preview'){
   if(!atomicBundleTestSchools.includes(m.schoolId))fail(412,'Payroll recovery pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   const validOp=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{16,100}$/.test(value);
   if(b.confirmIsolatedBundleTest!==true||!validOp(b.bundleId)||!validOp(b.salaryOperationId)||!validOp(b.advanceOperationId)||
      b.salaryOperationId===b.advanceOperationId||typeof b.salaryId!=='string'||!/^[^/]{1,200}$/.test(b.salaryId)||
      !/^payroll_advance_[a-f0-9]{64}$/.test(b.advanceId||'')||!Number.isSafeInteger(b.amountPaise)||b.amountPaise<=0||
      typeof b.eventId!=='string'||!b.eventId||b.eventId.length>200||typeof b.reference!=='string'||!b.reference.trim()||b.reference.length>500)
     fail(400,'Invalid payroll recovery proposal');
   for(const collection of ['teacher_salary','school_settings'])await liveMigration.assertActive(m.schoolId,collection);
   await requirePayrollBackup();
   const result=await liveSync.payrollRecovery(m.schoolId,{command:'payrollRecoveryPreview',bundleId:b.bundleId,
    salaryId:b.salaryId,advanceId:b.advanceId,salaryOperationId:b.salaryOperationId,advanceOperationId:b.advanceOperationId,
    amountPaise:b.amountPaise,eventId:b.eventId,reference:b.reference.trim()},body=>signedRequest(m,body));
   if(result?.schoolId!==m.schoolId||result.bundleProtocol!==1||result.bundleId!==b.bundleId||result.preview!==true||
      !Array.isArray(result.operations)||result.operations.length!==2||
      !result.operations.every((op,i)=>op.collection===['teacher_salary','school_settings'][i]&&op.id===[b.salaryId,b.advanceId][i]&&
       op.operationId===[b.salaryOperationId,b.advanceOperationId][i]&&op.operation==='write'&&op.data?.schoolId===m.schoolId&&
       typeof op.expectedRevision==='string'&&op.expectedRevision))
    fail(502,'Verified payroll proposal unavailable');
   return {success:true,...result};
  }
  if(operation==='payroll-recovery-publish'||operation==='payroll-recovery-receipt'){
   // Opt-in TEST only until local durable admission and the signed Drive
   // paired write/recovery proof are complete. Never fall back to two writes.
   if(!atomicBundleTestSchools.includes(m.schoolId))fail(412,'Payroll recovery pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   if(b.confirmIsolatedBundleTest!==true||!/^[A-Za-z0-9_-]{16,100}$/.test(b.bundleId||'')||
      !Array.isArray(b.operations)||b.operations.length!==2||JSON.stringify(b).length>256000||
      b.media!==undefined||b.mediaManifestHash!==undefined)fail(400,'Invalid paired payroll request');
   const [salary,advance]=b.operations;
   if(salary?.collection!=='teacher_salary'||advance?.collection!=='school_settings'||
      !/^payroll_advance_[a-f0-9]{64}$/.test(advance?.id||'')||
      b.operations.some(op=>!op||Object.keys(op).some(k=>!['collection','id','operation','operationId','expectedRevision','data'].includes(k))||
       op.operation!=='write'||typeof op.id!=='string'||!op.id||op.id.length>200||op.id.includes('/')||
       !/^[A-Za-z0-9_-]{16,100}$/.test(op.operationId||'')||
       typeof op.expectedRevision!=='string'||!op.expectedRevision||op.expectedRevision.length>100||
       !op.data||typeof op.data!=='object'||Array.isArray(op.data)||op.data.schoolId!==m.schoolId)||
      salary.operationId===advance.operationId)fail(400,'Exact same-school payroll recovery snapshots required');
   const operations=b.operations.map(item=>({...item,data:clean(item.data)}));
   const wire={bundleId:b.bundleId,operations};
   const verifiedReceipt=result=>result?.schoolId===m.schoolId&&result.bundleProtocol===1&&result.bundleId===b.bundleId&&
    result.cloudState==='committed'&&['pending','verified'].includes(result.backupState)&&
    Array.isArray(result.acknowledgements)&&result.acknowledgements.length===2&&
    result.acknowledgements.every((ack,i)=>ack.operationId===operations[i].operationId&&
     typeof ack.recordRevision==='string'&&ack.recordRevision.startsWith('live-')&&ack.cloudState==='committed');
   if(operation==='payroll-recovery-receipt'){
    const result=await liveSync.command(m.schoolId,{command:'bundleReceipt',...wire});
    if(result?.found===false&&result.schoolId===m.schoolId)return {success:true,schoolId:m.schoolId,bundleProtocol:1,found:false};
    if(result?.found!==true||!verifiedReceipt(result.receipt)||!Array.isArray(result.backups)||result.backups.length!==2||
       !result.backups.every((proof,i)=>proof.operationId===operations[i].operationId&&proof.collection===operations[i].collection&&
         proof.id===operations[i].id&&proof.recordRevision===result.receipt.acknowledgements[i].recordRevision)||
       result.driveVerified!==result.backups.every(proof=>proof.driveVerified===true))
      fail(502,'Paired payroll receipt cannot be verified');
    return {success:true,schoolId:m.schoolId,...result};
   }
   const result=await liveMigration.live(m.schoolId,'teacher_salary',
     async()=>{await requirePayrollBackup();return liveSync.payrollRecovery(m.schoolId,{command:'bundleCommit',...wire},body=>signedRequest(m,body));},
     {action:'managed_records',operation:'write',collection:'teacher_salary',id:salary.id,
      operationId:salary.operationId,expectedRecordRevision:salary.expectedRevision,data:operations[0].data},
     ['school_settings']);
   if(!verifiedReceipt(result))fail(502,'Paired payroll acknowledgement cannot be verified');
   return {success:true,schoolId:m.schoolId,...result};
  }
  if(operation==='bundle-media'){
   if(!atomicBundleTestSchools.includes(m.schoolId))
     fail(412,'Atomic media pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   if(!/^[A-Za-z0-9_-]{16,100}$/.test(b.bundleId||'')||
      !['idCard','photo','receipt','marksheet'].includes(b.kind)||
      !/^[a-f0-9]{64}$/.test(b.id||''))
     fail(400,'Invalid published atomic media lookup');
   return publishedBundleBytes(m.schoolId,b.bundleId,b.kind,b.id);
  }
  if(operation==='bundle-receipt'){
   // Recover a lost publish ACK using the exact original wire operations.
   // Matching an opaque bundle ID alone is never authorization or proof.
   if(!atomicBundleTestSchools.includes(m.schoolId))
     fail(412,'Atomic bundle pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   if(!/^[A-Za-z0-9_-]{16,100}$/.test(b.bundleId||'')||
      !/^[a-f0-9]{64}$/.test(b.mediaManifestHash||'')||
      !Array.isArray(b.operations)||![2,3].includes(b.operations.length)||
      !Array.isArray(b.media)||b.media.length<1||b.media.length>2||
      JSON.stringify(b).length>256000)
     fail(400,'Invalid immutable atomic receipt lookup');
   const result=await liveSync.command(m.schoolId,{
     command:'bundleReceipt',bundleId:b.bundleId,
     operations:b.operations.map(item=>({...item,data:clean(item.data)})),
     media:b.media,mediaManifestHash:b.mediaManifestHash});
   if(result?.found===false)return {success:true,schoolId:m.schoolId,
     bundleProtocol:1,found:false};
   if(result?.found!==true||result.schoolId!==m.schoolId||
      result.bundleProtocol!==1||result.receipt?.bundleId!==b.bundleId||
      !Array.isArray(result.backups)||result.backups.length!==b.operations.length)
     fail(502,'Atomic bundle receipt cannot be verified');
   return {success:true,schoolId:m.schoolId,...result};
  }
  if(operation==='bundle-stage'){
   // TEST-only outbound Windows file lane. The original school Durable Object
   // retains the bytes and independently schedules Drive; no second uploader.
   // A Cloudflare stage receipt is never a Google Drive ACK.
   if(!atomicBundleTestSchools.includes(m.schoolId)||!edgeEnabled(m.schoolId))
     fail(412,'Atomic media pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   const kind=b.kind,mime=b.mime;
   const pdfLimits={idCard:85*1024,receipt:30*1024,marksheet:150*1024};
   const limit=kind==='photo'?40*1024:pdfLimits[kind];
   if(!['idCard','photo','receipt','marksheet'].includes(kind)||
      !(kind==='photo'?['image/jpeg','image/png','image/webp'].includes(mime):
        mime==='application/pdf')||
      typeof b.uploadKey!=='string'||!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey)||
      typeof b.name!=='string'||b.name.length<1||b.name.length>200||
      /[/\\]/.test(b.name)||typeof b.base64!=='string'||
      b.base64.length<1||b.base64.length>210000||
      !/^[A-Za-z0-9+/]*={0,2}$/.test(b.base64)||
      typeof b.sha256!=='string'||!/^[a-f0-9]{64}$/.test(b.sha256)||
      !Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||
      b.sizeBytes>limit)
     fail(400,'Invalid isolated atomic file stage');
   const bytes=Buffer.from(b.base64,'base64');
   if(bytes.length!==b.sizeBytes||bytes.toString('base64')!==b.base64||
      hash(bytes)!==b.sha256)fail(409,'Atomic file bytes differ from manifest');
   if(kind!=='photo'){
    // Receipt and marksheet PDFs follow the same immutable Cloudflare file
    // owner but use their own existing print size limits. Publishing these
    // kinds in an atomic business transaction is deliberately gated later.
    if(!b.name.toLowerCase().endsWith('.pdf')||bytes.length<16||
       bytes.subarray(0,5).toString('ascii')!=='%PDF-'||
       !bytes.subarray(Math.max(0,bytes.length-2048))
         .toString('latin1').includes('%%EOF'))
      fail(400,'Invalid TEST school PDF container');
   }
   if(kind==='photo'){
    // Isolated TEST photo admission: reject wrong MIME, truncated containers
    // and filenames that lie about the encoded format before any Drive job.
    // A signature is only a preflight; the original file DO and client still
    // require immutable SHA-256 and a decodable image.
    const suffix=b.name.toLowerCase();
    const jpeg=mime==='image/jpeg'&&/\.(jpg|jpeg)$/.test(suffix)&&
      bytes.length>=32&&bytes[0]===0xff&&bytes[1]===0xd8&&
      bytes[2]===0xff&&bytes[bytes.length-2]===0xff&&bytes[bytes.length-1]===0xd9;
    const png=mime==='image/png'&&suffix.endsWith('.png')&&bytes.length>=57&&
      bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))&&
      bytes.toString('ascii',12,16)==='IHDR'&&
      bytes.readUInt32BE(8)===13&&bytes.readUInt32BE(16)>0&&
      bytes.readUInt32BE(20)>0&&
      bytes.readUInt32BE(16)*bytes.readUInt32BE(20)<=20000000&&
      bytes.readUInt32BE(bytes.length-12)===0&&
      bytes.toString('ascii',bytes.length-8,bytes.length-4)==='IEND';
    const webp=mime==='image/webp'&&suffix.endsWith('.webp')&&bytes.length>=20&&
      bytes.toString('ascii',0,4)==='RIFF'&&
      bytes.toString('ascii',8,12)==='WEBP'&&
      ['VP8 ','VP8L','VP8X'].includes(bytes.toString('ascii',12,16))&&
      bytes.readUInt32LE(4)+8===bytes.length;
    if(!jpeg&&!png&&!webp)
      fail(400,'Invalid TEST atomic photo container or MIME');
   }
   const provider=await cachedRead(uploadCapabilities,m.schoolId,
      ()=>signedRequest(m,{action:'managed_health'}),300000);
   if(provider?.success!==true||provider.storageReady!==true||
      provider.schoolId!==m.schoolId||provider.uploadResumableVersion!==1)
     fail(503,'Verified school Drive uploader required','EDGE_UPLOAD_PROVIDER_UNVERIFIED');
   const upload=await edgeDelivery.wholeFile(m.schoolId,{
      uploadKey:b.uploadKey,name:b.name,mime,base64:b.base64});
   if(upload?.success!==true||upload.schoolId!==m.schoolId||
      upload.cloudflareAccepted!==true)
     fail(502,'Atomic Cloudflare staging acknowledgement missing');
   const id=hash(JSON.stringify([m.schoolId,b.uploadKey]));
   const proof=await cloudflareSync.rpc(m.schoolId,'file-'+id,{
      command:'bundleProof',id,requireDrive:false});
   if(proof?.version!==1||proof.schoolId!==m.schoolId||proof.id!==id||
      proof.uploadKey!==b.uploadKey||proof.sha256!==b.sha256||
      proof.sizeBytes!==b.sizeBytes||proof.mime!==mime||
      proof.staged!==true)
     fail(502,'Atomic file Durable Object proof unavailable');
   return {success:true,schoolId:m.schoolId,bundleProtocol:1,
      mediaReady:true,cloudflareAccepted:true,driveVerified:proof.driveVerified===true,
      media:{kind,id,uploadKey:b.uploadKey,sha256:b.sha256,
        sizeBytes:b.sizeBytes,mime},
      ...(proof.driveVerified===true?{fileId:proof.fileId}:{})};
  }
  if(operation==='bundle-preflight'){
   // Existing authenticated school broker, not a new storage or sync owner.
   // Read-only preparation does NOT mean the person/card bundle committed.
   if(!/^[A-Za-z0-9_-]{16,100}$/.test(String(b.bundleId||''))||
      !Array.isArray(b.media)||b.media.length<1||b.media.length>2||
      (b.requireDrive!==undefined&&typeof b.requireDrive!=='boolean'))
     fail(400,'Invalid atomic media preflight request');
   const proof=await liveSync.command(m.schoolId,{command:'bundlePrepare',
     bundleId:b.bundleId,media:b.media,requireDrive:b.requireDrive===true});
   if(proof?.schoolId!==m.schoolId||proof.mediaReady!==true||
      proof.bundleProtocol!==1||!/^[a-f0-9]{64}$/.test(proof.manifestHash||'')||
      !Array.isArray(proof.proofs)||proof.proofs.length!==b.media.length||
      (b.requireDrive===true&&(proof.archiveReady!==true||
       !proof.proofs.every(item=>item.driveVerified===true&&/^[A-Za-z0-9_-]{1,200}$/.test(item.fileId||'')))))
     fail(502,'Atomic media readiness proof unavailable');
   return {success:true,schoolId:m.schoolId,...proof};
  }
  if(operation==='bundle-publish'){
   // Server-controlled feature gate, not a client-provided TEST checkbox.
   if(!atomicBundleTestSchools.includes(m.schoolId))
    fail(412,'Atomic person bundle pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   // TEST-only opt-in protocol: no legacy/partially migrated person cohort.
   // Keep both person and document owners fenced before the atomic DO call.
   if(b.confirmIsolatedBundleTest!==true||
      !/^[A-Za-z0-9_-]{16,100}$/.test(b.bundleId||'')||
      !/^[a-f0-9]{64}$/.test(b.mediaManifestHash||'')||
      !Array.isArray(b.media)||b.media.length<1||b.media.length>2||
      !Array.isArray(b.operations)||![2,3].includes(b.operations.length)||
      JSON.stringify(b).length>256000)
    fail(400,'Invalid isolated atomic bundle publish');
   const [first,...rest]=b.operations;
   const last=rest[rest.length-1],type=b.media[0]?.kind;
   const person=['students_directory','teachers_directory'].includes(first?.collection);
   const fee=first?.collection==='fee_payments'&&b.operations.length===3&&
     b.operations[1]?.collection==='fee_ledger'&&type==='receipt';
   const exam=['exam_results','exam_center_results'].includes(first?.collection)&&
     b.operations.length===2&&
     type==='marksheet';
   if(!last||last.collection!=='documents'||
      !(person&&b.operations.length===2&&type==='idCard'||fee||exam))
    fail(400,'Original school records and PDF bundle do not match');
   // Every original member must be migration-fenced before one DO commit.
   const collections=[...new Set(b.operations.map(op=>op.collection))];
   for(const name of collections)if(
       (await liveMigration.state(m.schoolId,name))!=='active')
     fail(503,'Every atomic collection must have verified TEST baseline',
       'LIVE_MIGRATION_NOT_ACTIVE');
   const operations=b.operations.map(item=>({...item,data:clean(item.data)}));
   const result=await liveMigration.live(m.schoolId,first.collection,
     ()=>liveSync.command(m.schoolId,{command:'bundlePublish',bundleId:b.bundleId,
       operations,media:b.media,mediaManifestHash:b.mediaManifestHash}),
     {action:'managed_records',operation:'write',collection:first.collection,
       id:first.id,operationId:first.operationId,expectedRecordRevision:first.expectedRevision});
   if(result?.schoolId!==m.schoolId||result.bundleProtocol!==1||
      result.cloudState!=='committed'||result.mediaReady!==true||
      typeof result.archiveReady!=='boolean'||
      !Array.isArray(result.acknowledgements)||result.acknowledgements.length!==b.operations.length)
    fail(502,'Verified atomic bundle receipt unavailable');
   return {success:true,schoolId:m.schoolId,...result};
  }
  if(operation==='reconcile')return reconcileAdmission(m,25);
  const deliveryDrained=async()=>{
   const stats=await Promise.all(['records','notices'].map(lane=>cloudflareSync.rpc(m.schoolId,lane,{command:'stats'})));
   return stats.every(s=>s.pending===0&&s.needsAttention===0);
  };
  if(['prepare-person-bundle','rollback-person-bundle'].includes(operation)){
   if(!atomicBundleTestSchools.includes(m.schoolId))
    fail(412,'Atomic person bundle pilot is disabled','ATOMIC_BUNDLE_TEST_DISABLED');
   if(b.confirmIsolatedBundleTest!==true||Object.hasOwn(b,'collection')||Object.hasOwn(b,'collections'))
    fail(400,'Explicit confirmation of the fixed isolated person bundle group required');
   const collections=['students_directory','teachers_directory','documents'];
   await reconcileAdmission(m);
   if(operation==='rollback-person-bundle'){
    const result=await liveMigration.rollbackGroup(m.schoolId,collections,
      proof=>liveSync.rollback(m.schoolId,proof.collection,body=>signedRequest(m,body),proof.rollbackToken,{readCollection:true}));
    return {success:true,...result};
   }
   const result=await liveMigration.prepareGroup(m.schoolId,collections,deliveryDrained,
     collection=>liveSync.prepare(m.schoolId,collection,body=>signedRequest(m,body)));
   return {success:true,...result};
  }
  if(operation==='prepare'){
   if(b.confirmIsolatedMigration!==true)fail(400,'Explicit isolated migration confirmation required');
   await reconcileAdmission(m);
   const prepared=await liveMigration.prepare(m.schoolId,b.collection,deliveryDrained,()=>liveSync.prepare(m.schoolId,b.collection,body=>signedRequest(m,body)));
   if(b.collection==='school_notices')await cloudflareSync.rpc(m.schoolId,'notices',{command:'retireNoticeCache'});
   return {success:true,...prepared};
  }
  if(operation==='rollback'){
   if(b.confirmVerifiedRollback!==true)fail(400,'Explicit verified rollback request required');
   await reconcileAdmission(m);
   return {success:true,...await liveMigration.rollback(m.schoolId,b.collection,proof=>liveSync.rollback(m.schoolId,b.collection,body=>signedRequest(m,body),proof.rollbackToken))};
  }
  if(operation==='grant'){
   await liveMigration.assertCohortAdmission(m.schoolId);
   return {success:true,...cloudflareSync.liveGrant({schoolId:m.schoolId,uid:m.uid})};
  }
  const allowed=new Set(['commit','read','head','changes','snapshot','received','stats','operationReceipt','backupHistory','backupHourly']);
  if(operation==='operationReceipt'&&!/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId||''))fail(400,'Invalid live operation identity');
  if(!allowed.has(operation))fail(400,'Unknown live sync operation');
  // Explicit fields only; public clients cannot claim/finish backup jobs or seed.
  const body={command:operation,...Object.fromEntries(['collection','id','operation','operationId','expectedRevision','data','after','at','cursor','createIntent','cachedBaseline'].filter(k=>b[k]!==undefined).map(k=>[k,['data','cachedBaseline'].includes(k)?clean(b[k]):b[k]])),...(operation==='received'?{device:hash(m.schoolId+'\n'+m.uid+'\n'+String(b.deviceId||''))}:{})};
  if(operation==='received'&&!/^[A-Za-z0-9_-]{16,100}$/.test(b.deviceId||''))fail(400,'Persistent device identity required');
  if(['read','snapshot','changes','head'].includes(operation))
   await liveMigration.assertCohortAdmission(m.schoolId,
     ['read','snapshot'].includes(operation)?body.collection:undefined);
  const drive=record=>signedRequest(m,record);
  const result=operation==='read'?await liveSync.read(m.schoolId,body.collection,body.id,drive):
    operation==='commit'?await liveMigration.live(m.schoolId,body.collection,()=>liveSync.commit(m.schoolId,body,drive),body):
    ['changes','snapshot'].includes(operation)?await liveSync.replay(m.schoolId,body,drive):await liveSync.command(m.schoolId,body);
  return {success:true,schoolId:m.schoolId,...result};
 }
 // Lightweight enrollment metadata is independent of the PC and school Drive.
 // Media and operational records remain in the school's own storage.
 if(action==='managed/profile'){
  const ref=db.doc('school_registration_profiles/'+m.schoolId);
  if(b.operation==='initialize'){
   const name=String(b.schoolName||'').trim(),principal=String(b.principalName||'').trim(),contact=String(b.schoolContactNo||'').trim();
   if(contact&&!/^\+?[0-9][0-9 -]{5,18}[0-9]$/.test(contact))fail(400,'Valid school contact number required');
   if(name.length<2||name.length>160||principal.length<2||principal.length>160)fail(400,'Valid school and principal names required');
   await db.runTransaction(async tx=>{
    const entitlement=await tx.get(db.doc('school_entitlements/'+m.schoolId)),existing=await tx.get(ref);
    const current={...m,entitlement:entitlement.data()||{}};
    if(current.entitlement.active!==true||current.entitlement.blocked===true||!lease(current).allowed||current.entitlement.status!=='trial'&&current.entitlement.activated!==true||current.entitlement.licenseHash!==m.entitlement.licenseHash)fail(403,'School access changed during registration');
    if(!existing.exists)tx.set(ref,{schoolId:m.schoolId,schoolName:name,principalName:principal,...(contact?{schoolContactNo:contact}:{}),completedAt:now()});
   });
  }else if(b.operation!=='read')fail(400,'Invalid school profile operation');
  const profile=await ref.get(),school=await db.doc('platform_schools/'+m.schoolId).get(),storage=await db.doc('school_storage_private/'+m.schoolId).get();
  const data=profile.data();
  if(profile.exists&&(data.schoolId!==m.schoolId||typeof data.schoolName!=='string'||data.schoolName.trim().length<2||typeof data.principalName!=='string'||data.principalName.trim().length<2))fail(409,'Saved school registration requires recovery');
  let registrationState=profile.exists?'complete':school.data()?.registrationState==='new'?'new':'unknown';
  let recovered=profile.exists?{schoolId:m.schoolId,schoolName:data.schoolName,principalName:data.principalName,...(data.schoolContactNo?{schoolContactNo:data.schoolContactNo}:{})}:null;
  // Pre-marker accounts already have an authoritative developer-created name.
  // Recover that SAME account, without asserting that missing registration or
  // operational data was backed up, and without creating/changing any records.
  if(registrationState==='unknown'){
   const account=school.data(),owned=await db.doc('schools/'+m.schoolId).get(),details=owned.data();
   if(account?.managed===true&&account.authUid===m.uid&&account.schoolId===m.schoolId&&
      details?.schoolId===m.schoolId&&details.ownerUid===m.uid&&
      typeof account.name==='string'&&account.name.trim().length>=2&&typeof details.schoolName==='string'&&account.name.trim()===details.schoolName.trim()){
    registrationState='recovery';recovered={schoolId:m.schoolId,schoolName:account.name.trim(),principalName:''};
   }
  }
  return {success:true,schoolId:m.schoolId,registrationState,profile:recovered,storageReady:storage.exists&&storage.data().ready===true};
 }
 if(action==='managed/storage/connect'){
 uploadCapabilities.delete(m.schoolId);invalidate(m.schoolId);
  const url=scriptUrl(b.scriptUrl),ref=db.doc('school_storage_private/'+m.schoolId),old=await ref.get();
  if(old.exists&&old.data().ready===true){
   if(old.data().url!==url){if(b.replace!==true||b.expectedScriptUrl!==old.data().url)fail(409,'Existing storage retained. Confirm the current school Drive connection before replacement');}
   else {const health=await signed(m,{action:'managed_health'});if(health.storageReady!==true)fail(502,'School Drive verification failed');return {success:true,schoolId:m.schoolId,storageReady:true,scriptUrl:url,googleEmail:health.googleEmail||''};}
  }
  for(const [k,v] of pairingTickets)if(v.expiresAt<=now())pairingTickets.delete(k);
  if(pairingTickets.size>=100)fail(429,'Retry storage connection shortly');
  const ticket=randomBytes(32).toString('hex'),ticketHash=hash(ticket),entry={schoolId:m.schoolId,req,expiresAt:now()+120000,used:false};pairingTickets.set(ticketHash,entry);
  try {
   const result=await scriptRequest(url,{action:'managed_connect',schoolId:m.schoolId,ticket});
   if(!entry.used||result.success!==true||result.schoolId!==m.schoolId||result.storageReady!==true||!/^[a-f0-9]{64}$/.test(result.connectionSecret||''))fail(409,'Update and prepare the managed Apps Script for this School ID');
   const secret=result.connectionSecret,timestamp=now(),nonce=randomBytes(24).toString('hex'),payload=JSON.stringify({action:'managed_health'}),signature=createHmac('sha256',secret).update(m.schoolId+'\n'+timestamp+'\n'+nonce+'\n'+payload).digest('hex');
   const health=await scriptRequest(url,{schoolId:m.schoolId,timestamp,nonce,payload,signature});
   if(health.success!==true||health.schoolId!==m.schoolId||health.storageReady!==true)fail(409,'Script is not prepared for this school');
   const fresh=await identity(req,m.schoolId);if(!lease(fresh).allowed||fresh.entitlement.status!=='trial'&&fresh.entitlement.activated!==true)fail(403,'School licence is inactive');
   await db.runTransaction(async tx=>{
    const current=await tx.get(ref);
    // A readiness-only placeholder is not a storage identity. Recheck both
    // snapshots so a binding created while the signed handshake ran is retained.
    const empty=s=>s.exists&&s.data().ready!==true&&!s.data().url&&!s.data().secret&&!s.data().refreshToken&&
      (s.data().previousConnections===undefined||Array.isArray(s.data().previousConnections)&&s.data().previousConnections.length===0);
    const disconnected=s=>s.exists&&s.data().ready!==true&&!s.data().url&&!s.data().secret&&!s.data().refreshToken;
    const firstPairing=empty(old)&&empty(current);
    const canPairDisconnected=disconnected(old)&&disconnected(current);
    if(current.exists&&!firstPairing&&!canPairDisconnected&&(!old.exists||b.replace!==true||b.expectedScriptUrl!==current.data().url))fail(409,'Existing storage retained. Confirm the current school Drive connection before replacement');
    const archivePrevious=current.exists&&!firstPairing&&!!current.data().url&&!!current.data().secret;
    tx.set(ref,{url,secret:protect(secret,encryptionKey),ready:true,...(archivePrevious?{previousConnections:[...(current.data().previousConnections||[]),{url:current.data().url,secret:current.data().secret,at:now()}]}:{})},{merge:true});
   });
   // A concurrent readiness read may have cached the missing pre-pairing snapshot.
   // Invalidate after the durable binding commit, not only before pairing starts.
   invalidate(m.schoolId);
   await db.doc('platform_schools/'+m.schoolId).set({storageReady:true,storageCheckedAt:now()},{merge:true});
   await db.collection('platform_audit').add({action,schoolId:m.schoolId,actor:m.uid,at:now()});
   return {success:true,schoolId:m.schoolId,storageReady:true,scriptUrl:url,googleEmail:health.googleEmail||''};
  }finally{pairingTickets.delete(ticketHash);}
 }
 if(action==='managed/storage/connect-oauth'){
  uploadCapabilities.delete(m.schoolId);invalidate(m.schoolId);
  const refreshToken=typeof b.refreshToken==='string'?b.refreshToken.trim():'';
  const accessToken=typeof b.accessToken==='string'?b.accessToken.trim():'';
  if(!refreshToken||refreshToken.length<10)fail(400,'Valid Google Drive offline refresh token is required');
  const connected=await oauthDriveStorage.connectOAuth({schoolId:m.schoolId,refreshToken,accessToken,expectedEmail:b.googleEmail||''});
  const fresh=await identity(req,m.schoolId);if(!lease(fresh).allowed||fresh.entitlement.status!=='trial'&&fresh.entitlement.activated!==true)fail(403,'School licence is inactive');
  const ref=db.doc('school_storage_private/'+m.schoolId),old=await ref.get();
  await db.runTransaction(async tx=>{
   const current=await tx.get(ref);
   const empty=s=>s.exists&&s.data().ready!==true&&!s.data().url&&!s.data().secret&&!s.data().refreshToken&&
     (s.data().previousConnections===undefined||Array.isArray(s.data().previousConnections)&&s.data().previousConnections.length===0);
   const disconnected=s=>s.exists&&s.data().ready!==true&&!s.data().url&&!s.data().secret&&!s.data().refreshToken;
   const firstPairing=empty(old)&&empty(current);
   const canPairDisconnected=disconnected(old)&&disconnected(current);
   const hasPrior=current.exists&&((current.data().url&&current.data().secret)||(current.data().mode==='oauth_drive'&&current.data().refreshToken));
   if(current.exists&&!firstPairing&&!canPairDisconnected&&b.replace!==true)fail(409,'Existing storage retained. Confirm the current school Drive connection before replacement');
   const prev=hasPrior?[...(current.data().previousConnections||[]),{...(current.data().url?{url:current.data().url,secret:current.data().secret}:{}),...(current.data().refreshToken?{mode:current.data().mode||'oauth_drive',refreshToken:current.data().refreshToken,rootFolderId:current.data().rootFolderId||'',googleEmail:current.data().googleEmail||''}:{}),at:now()}]:(current.data()?.previousConnections||[]);
   tx.set(ref,{mode:'oauth_drive',url:'',secret:null,refreshToken:protect(refreshToken,encryptionKey),rootFolderId:connected.rootFolderId,googleEmail:connected.googleEmail,ready:true,previousConnections:prev},{merge:true});
  });
  invalidate(m.schoolId);
  await db.doc('platform_schools/'+m.schoolId).set({storageReady:true,storageCheckedAt:now()},{merge:true});
  await db.collection('platform_audit').add({action,schoolId:m.schoolId,actor:m.uid,at:now()});
  return {success:true,schoolId:m.schoolId,storageReady:true,mode:'oauth_drive',rootFolderId:connected.rootFolderId,googleEmail:connected.googleEmail,scriptUrl:''};
 }
 if(action==='managed/storage/disconnect'){
  uploadCapabilities.delete(m.schoolId);invalidate(m.schoolId);
  const ref=db.doc('school_storage_private/'+m.schoolId);
  await db.runTransaction(async tx=>{
   const old=await tx.get(ref);
   const hasPrior=old.exists&&((old.data().url&&old.data().secret)||(old.data().mode==='oauth_drive'&&old.data().refreshToken));
   const prev=hasPrior
    ?[...(old.data().previousConnections||[]),{...(old.data().url?{url:old.data().url,secret:old.data().secret}:{}),...(old.data().refreshToken?{mode:old.data().mode||'oauth_drive',refreshToken:old.data().refreshToken,rootFolderId:old.data().rootFolderId||'',googleEmail:old.data().googleEmail||''}:{}),at:now()}]
    :(old.data()?.previousConnections||[]);
   tx.set(ref,{ready:false,mode:'',url:'',secret:null,refreshToken:null,rootFolderId:'',googleEmail:'',disconnectedAt:now(),previousConnections:prev},{merge:true});
  });
  invalidate(m.schoolId);
  await db.doc('platform_schools/'+m.schoolId).set({storageReady:false,storageCheckedAt:now()},{merge:true});
  await db.collection('platform_audit').add({action,schoolId:m.schoolId,actor:m.uid,at:now()});
  return {success:true,schoolId:m.schoolId,storageReady:false};
 }
 if(action==='managed/sync/status'){
  if(b.report!==undefined){const r=b.report;
   if(!r||typeof r!=='object'||Array.isArray(r)||Object.keys(r).some(k=>!['pending','needsAttention','verifiedReceiptCount','lastCloudAckMillis','appVersion','conflictCount','documentPending','lastReconciliationMillis','lastLocalBackupMillis','mediaPending','mediaInventoryState','lastClientSyncMillis','cloudflareOwnedPendingDrive','lastCloudflareHandoffMicros'].includes(k))||
     !['pending','needsAttention','verifiedReceiptCount','lastCloudAckMillis'].every(k=>Number.isSafeInteger(r[k])&&r[k]>=0)||r.needsAttention>r.pending||r.pending>100000||r.verifiedReceiptCount>10000000||r.lastCloudAckMillis>now()+300000)fail(400,'Invalid aggregate Windows sync report');
   if(r.appVersion!==undefined&&(typeof r.appVersion!=='string'||! /^[A-Za-z0-9._+-]{1,80}$/.test(r.appVersion))||['conflictCount','documentPending','lastReconciliationMillis','lastLocalBackupMillis','mediaPending','lastClientSyncMillis'].some(k=>r[k]!==undefined&&(!Number.isSafeInteger(r[k])||r[k]<0))||r.conflictCount!==undefined&&r.conflictCount>r.needsAttention||r.documentPending!==undefined&&r.documentPending>r.pending||['lastReconciliationMillis','lastLocalBackupMillis','lastClientSyncMillis'].some(k=>r[k]!==undefined&&r[k]>now()+300000))fail(400,'Invalid aggregate Windows sync evidence');
   if(r.mediaPending!==undefined&&(r.mediaPending>100000 || !['PARTIAL','VERIFIED'].includes(r.mediaInventoryState)) || r.mediaInventoryState!==undefined&&!['UNKNOWN','PARTIAL','VERIFIED'].includes(r.mediaInventoryState))fail(400,'Invalid measured media evidence');
   if(r.cloudflareOwnedPendingDrive!==undefined&&(!Number.isSafeInteger(r.cloudflareOwnedPendingDrive)||r.cloudflareOwnedPendingDrive<0||r.cloudflareOwnedPendingDrive>100000)||
      r.lastCloudflareHandoffMicros!==undefined&&(!Number.isSafeInteger(r.lastCloudflareHandoffMicros)||r.lastCloudflareHandoffMicros<0||r.lastCloudflareHandoffMicros>86400000000))fail(400,'Invalid Cloudflare handoff evidence');
   const row=await db.doc('platform_schools/'+m.schoolId).get(),previous=row.data()?.syncWindowsReport;
   if(!previous||now()-previous.receivedAt>=300000)await db.doc('platform_schools/'+m.schoolId).update({syncWindowsReport:{version:1,receivedAt:now(),source:'latest_windows_client_report',...r}});
  }
  const row=await db.doc('platform_schools/'+m.schoolId).get(),data=row.data()||{};
  return {success:true,schoolId:m.schoolId,serverEvidence:data.syncServerEvidence||null,latestWindowsReport:data.syncWindowsReport||null,measuredAt:now()};
 }
 if(action==='managed/events'){
  if(!lease(m).allowed)fail(403,'School licence is inactive');
  await deliveryBudget(syncDelivery.recover(m.schoolId,async ticket=>{
   const response=await signed(m,{action:'managed_records',operation:'read',collection:ticket.collection,id:ticket.id,syncProtocol:2});
   const record=response.records?.[ticket.id];
   return response.schoolId===m.schoolId && response.syncProtocol===2 && record?.schoolId===m.schoolId &&
    record._syncOperationId===ticket.operationId && typeof record._syncRevision==='string' && !!record._syncRevision;
  })).catch(()=>{});
  if(b.changeFeedReplayVersion!==undefined&&b.changeFeedReplayVersion!==1)fail(400,'Unsupported change replay version');
  const event=await changeFeed.wait(m.schoolId,b.cursor,{replayVersion:b.changeFeedReplayVersion||0});
  const fresh=await identity(req,m.schoolId);if(!lease(fresh).allowed||(fresh.entitlement.status!=='trial'&&fresh.entitlement.activated!==true))fail(403,'School licence is inactive');
  await deviceAccess.authorize({req,body:b,identity:fresh,entitlement:lease(fresh)});
  return {success:true,schoolId:m.schoolId,changeFeedVersion:1,...event};
 }
 if(action==='managed/cloudflare/retry-delete'){
  if(!edgeEnabled(m.schoolId))fail(503,'Cloudflare delivery is not enabled','EDGE_DELIVERY_DISABLED');
  const access=lease(m);
  if(!access.allowed||access.status!=='trial'&&!access.activated)fail(403,'School licence is inactive');
  if(b.lane!=='records'||typeof b.id!=='string'||!/^[a-f0-9]{64}$/.test(b.id)||
     typeof b.operationId!=='string'||!/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId)||
     typeof b.recordId!=='string'||!/^[-A-Za-z0-9_]{1,200}$/.test(b.recordId)||
     typeof b.expectedRecordRevision!=='string'||!b.expectedRecordRevision||
     b.expectedRecordRevision.length>100||
     typeof b.deletedStudentGeneration!=='string'||!/^p-[a-f0-9]{32,64}$/.test(b.deletedStudentGeneration)||
     typeof b.credentialFingerprint!=='string'||!/^[a-f0-9]{64}$/.test(b.credentialFingerprint))
    fail(400,'Invalid original Delete Everywhere review identity','DELETE_REVIEW_INVALID');
  if(firebaseCredentialFingerprint!==null&&b.credentialFingerprint!==firebaseCredentialFingerprint)
   fail(409,'Runtime Firebase identity changed','DELETE_REVIEW_CREDENTIAL_MISMATCH');
  if(b.diagnoseOnly===true){
   const review=await cloudflareSync.rpc(m.schoolId,'records',{
    command:'diagnoseDeleteReview',id:b.id,operationId:b.operationId,
    recordId:b.recordId,expectedRecordRevision:b.expectedRecordRevision,
    deletedStudentGeneration:b.deletedStudentGeneration,
    credentialFingerprint:b.credentialFingerprint
   });
   if(!review||typeof review.state!=='string'||!Number.isInteger(review.retryCount)||
      typeof review.immutable!=='boolean')
    fail(503,'Delete review diagnostic not verified','DELETE_REVIEW_DIAGNOSTIC_UNVERIFIED');
   return {success:true,schoolId:m.schoolId,reviewDiagnosis:review,diagnosticReadOnly:true};
  }
  // Cloudflare itself verifies the immutable stored payload, fingerprint,
  // original operation ID, revision and failure class before reopening.
  const reopened=await cloudflareSync.rpc(m.schoolId,'records',{
   command:'retryDeleteReview',id:b.id,operationId:b.operationId,
   recordId:b.recordId,expectedRecordRevision:b.expectedRecordRevision,
   deletedStudentGeneration:b.deletedStudentGeneration,credentialFingerprint:b.credentialFingerprint
  });
  if(reopened?.id!==b.id||reopened.state!=='retry'||
     ![1,2].includes(reopened.response?.reviewRetryCount)||
     reopened.response?.reviewCredentialFingerprint!==b.credentialFingerprint)
   fail(409,'Original Delete Everywhere receipt was not safely reopened','DELETE_REVIEW_REOPEN_FAILED');
  const drained=await edgeDelivery.drain(m.schoolId,'records',body=>signedRequest(m,body));
  const receipt=await edgeDelivery.status(m.schoolId,'records',b.id,body=>signedRequest(m,body));
  return {success:true,schoolId:m.schoolId,retried:true,processed:drained.processed,...receipt};
 }
 if(action==='managed/cloudflare/operation'){
  if(!edgeEnabled(m.schoolId))fail(503,'Cloudflare delivery is not enabled','EDGE_DELIVERY_DISABLED');
  const until=Date.now()+Math.min(20000,Math.max(0,Number(b.waitMillis)||0));
  let result;
  do {result=await edgeDelivery.status(m.schoolId,b.lane,b.id,record=>signedRequest(m,record));if(!result.delivery||Date.now()>=until)break;await new Promise(resolve=>setTimeout(resolve,1000));}while(true);
  return result;
 }
 if(action==='managed/domain/projection'){
  if(!liveSync.enabled(m.schoolId))fail(412,'Domain projection is not enabled','LIVE_SYNC_DISABLED');
  return domainDelivery.projection(m.schoolId,{lane:b.lane,id:b.id},record=>signedRequest(m,record));
 }
 if(action==='managed/storage/quota')return signed(m,{action:'managed_storage_quota',schoolId:m.schoolId});
 if(action==='managed/storage/check'){
  const liveSyncCollections=[];if(liveSync.enabled(m.schoolId))for(const collection of require('./live-sync').COLLECTIONS)if(await liveMigration.state(m.schoolId,collection)==='active')liveSyncCollections.push(collection);
  if(b.fresh===true)uploadCapabilities.delete(m.schoolId);
  return {...(liveSyncCollections.length?{brokerLiveSyncVersion:1,liveSyncCollections}:{}),...(b.profilePhoto===true?await signed(m,{action:'managed_health',profilePhoto:true}):await cachedRead(uploadCapabilities,m.schoolId,()=>signed(m,{action:'managed_health'}),300000)),brokerEdgeDeliveryVersion:allEdge(m.schoolId)?1:0,brokerPersonDeleteHandoffVersion:allEdge(m.schoolId)?1:0,brokerSyncHandoffMonitorVersion:1,brokerDocumentStageVersion:allEdge(m.schoolId)?1:0,brokerDocumentReplacementStageVersion:allEdge(m.schoolId)?1:0,brokerPhotoRecordStageVersion:allEdge(m.schoolId)?1:0,brokerPhotoReceiptVersion:1,brokerAtomicSmallFilesVersion:cloudflareAtomicSmallFiles===true&&allEdge(m.schoolId)?1:0,brokerUploadResumableVersion:1,brokerSheetIntegrityAuditVersion:1,brokerRecordSyncVersion:2,brokerRecordWriteBatchVersion:1,brokerRecordDeltaRecordsVersion:1,brokerChangeHeadsVersion:1,brokerChangeFeedVersion:changeFeed.enabled?1:0,brokerChangeFeedReplayVersion:changeFeed.enabled?1:0,brokerDisasterRehearsalVersion:5,brokerDisasterReadbackVersion:1};
 }
 if(action==='managed/cloudflare/auditJournalPage'){
  // School-authenticated, paginated OWNER inventory. Never expose job bodies,
  // secret Script replies, provider tokens or another school's journal.
  // This is only one notice/attendance lane, not all-original Drive proof.
  if(!edgeEnabled(m.schoolId))return {success:true,schoolId:m.schoolId,
    enabled:false,statusScope:'unavailable'};
  const lane=b.lane,after=b.after??0,limit=b.limit??50;
  if(typeof lane!=='string'||
     !/^(?:records|notices|attendance-[a-f0-9]{2})$/.test(lane)||
     !Number.isSafeInteger(after)||after<0||
     !Number.isSafeInteger(limit)||limit<1||limit>100)
    fail(400,'Invalid school owner journal page','EDGE_AUDIT_PAGE_INVALID');
  const result=await cloudflareSync.rpc(m.schoolId,lane,{
    command:'auditJournalPage',after,limit});
  const source=lane==='records'?'records':lane==='notices'?'legacy-notices':'legacy-attendance';
  const scope=lane==='records'?'immutableSpoolOwnerJournal':'legacyImmutableOwnerJournal';
  const entries=result?.entries;
  let last=after;
  const valid=Array.isArray(entries)&&entries.length<=limit&&
    entries.every(entry=>{
      if(!entry||typeof entry!=='object'||
         !Number.isSafeInteger(entry.sequence)||entry.sequence<=last||
         typeof entry.id!=='string'||!/^[a-f0-9]{64}$/.test(entry.id)||
         !['pending','retry','processing','completed','needsAttention','staging','superseded'].includes(entry.state)||
         typeof entry.driveOwnerReceiptPresent!=='boolean'||
         !(entry.acceptedAt===null||
           Number.isSafeInteger(entry.acceptedAt)&&entry.acceptedAt>0)||
         !(entry.verifiedAt===null||
           Number.isSafeInteger(entry.verifiedAt)&&entry.verifiedAt>0)||
         (entry.driveOwnerReceiptPresent===true&&entry.state!=='completed')||
         (entry.driveOwnerReceiptPresent===false&&entry.verifiedAt!==null)||
         (entry.verifiedAt!==null&&
           (entry.acceptedAt===null||entry.verifiedAt<entry.acceptedAt)))
        return false;
      last=entry.sequence;
      return true;
    });
  if(!result||result.version!==1||result.schoolId!==m.schoolId||
     result.scope!==scope||
     result.source!==source||result.lane!==lane||
     result.partial!==true||result.coverage!=='one-owner-journal-only'||
     !valid||
     !(result.nextCursor===null||
       Number.isSafeInteger(result.nextCursor)&&entries.length>0&&
       result.nextCursor===last))
    fail(502,'Cloudflare owner audit page unverified','EDGE_AUDIT_PAGE_UNVERIFIED');
  return {success:true,schoolId:m.schoolId,enabled:true,
    version:1,statusScope:'one-owner-journal-only',source,lane,
    coverage:'one-owner-journal-only',partial:true,
    entries:entries.map(row=>({
      sequence:row.sequence,id:row.id,state:row.state,
      acceptedAt:row.acceptedAt,
      driveOwnerReceiptPresent:row.driveOwnerReceiptPresent,
      verifiedAt:row.verifiedAt
    })),
    nextCursor:result.nextCursor};
 }
 if(action==='managed/cloudflare/backupHourly'){
  if(!edgeEnabled(m.schoolId))return {success:true,schoolId:m.schoolId,enabled:false,
   statusScope:'unavailable'};
  // Records-only inventory; cannot certify notices, files, attendance, mobile
  // or authenticated Google Drive readback for the entire school.
  const report=await cloudflareSync.rpc(m.schoolId,'records',{command:'backupHourly'});
  const safeCount=value=>Number.isSafeInteger(value)&&value>=0&&value<=1000000000;
  const fields=['admitted','proofStamped','completedWithoutProofTimestamp',
   'pending','retry','processing','needsAttention'];
  const hourMs=60*60*1000;
  if(!report||report.version!==1||report.schoolId!==m.schoolId||
    report.scope!=='records_spool_only'||
    report.countUnit!=='original_spool_entries_batches_count_as_one'||
    !Number.isSafeInteger(report.observedAt)||report.observedAt<=0||
    !Number.isSafeInteger(report.firstHourMillis)||report.firstHourMillis<=0||
    !safeCount(report.unattributed)||!Array.isArray(report.hours)||
    report.hours.length!==24||
    Math.floor(report.observedAt/hourMs)*hourMs-23*hourMs!==report.firstHourMillis||
    !report.hours.every((h,i)=>h&&h.hourStartMillis===report.firstHourMillis+i*hourMs&&
      fields.every(k=>safeCount(h[k]))&&
      h.proofStamped+h.completedWithoutProofTimestamp<=h.admitted&&
      h.pending+h.retry+h.processing+h.needsAttention<=h.admitted))
   fail(502,'Cloudflare hourly record inventory unverified','EDGE_HOURLY_UNVERIFIED');
  return {success:true,schoolId:m.schoolId,enabled:true,
   statusScope:'records_spool_only',countUnit:report.countUnit,
   observedAt:report.observedAt,firstHourMillis:report.firstHourMillis,
   hours:report.hours.map(h=>({hourStartMillis:h.hourStartMillis,
    ...Object.fromEntries(fields.map(k=>[k,h[k]]))})),
   unattributed:report.unattributed};
 }
 if(action==='managed/cloudflare/status'){
  if(!edgeEnabled(m.schoolId))return {success:true,schoolId:m.schoolId,enabled:false};
  return readView(m.schoolId,{action:'managed/cloudflare/status'},async()=>{
   // The device has already finished its upload at the durable edge ACK.
   // Observe the existing school-owned durable queues, never drain them or
   // infer a Google Drive ACK from an aggregate pending count.
   const [notices,records,delivery]=await Promise.all([
    cloudflareSync.rpc(m.schoolId,'notices',{command:'stats'}),
    cloudflareSync.rpc(m.schoolId,'records',{command:'stats'}),
    cloudflareSync.rpc(m.schoolId,'delivery',{command:'stats'})
   ]);
   const valid=(item,keys)=>item&&typeof item==='object'&&
    keys.every(key=>Number.isSafeInteger(item[key])&&item[key]>=0&&item[key]<=1000000000);
   if(!valid(notices,['pending','needsAttention'])||
      !valid(records,['pending','needsAttention'])||
      !valid(delivery,['pendingPartitions','needsAttention']))
    fail(502,'Cloudflare queue report unverified','EDGE_STATUS_UNVERIFIED');
   return {success:true,schoolId:m.schoolId,enabled:true,
    // Files and mobile attendance have separate dynamic lanes; this is NOT
    // proof of a complete all-lane/hourly provider backup inventory.
    statusScope:'records_notices_delivery',observedAt:now(),
    notices,records:{pending:records.pending,needsAttention:records.needsAttention,
     ...(Number.isSafeInteger(records.due)&&records.due>=0?{due:records.due}:{})},delivery};
  });
 }
 if(action==='managed/attendance/classPending'){
  // Admin membership and device access were checked before this branch.
  const day=b.day,classes=b.classes;
  if(!/^\d{4}-\d{2}-\d{2}$/.test(day||'')||day!==new Date(now()+19800000).toISOString().slice(0,10)||
     !Array.isArray(classes)||classes.length<1||classes.length>4||
     classes.some(c=>typeof c!=='string'||!/^(?:[1-9]|1[0-2])$/.test(c))||new Set(classes).size!==classes.length)
    fail(400,'Invalid class receipt lookup');
  if(!edgeEnabled(m.schoolId))return {success:true,schoolId:m.schoolId,day,classes,available:false,rows:[],receipts:[]};
  const results=await Promise.all(classes.map(async cls=>{
   const op=hash(JSON.stringify([m.schoolId,'teacher','class:'+cls,day,'class']));
   // Read only the Cloudflare owner; no Firestore fallback or full collection scan.
   const row=await cloudflareSync.attendanceStore(m.schoolId).get(op);
   if(!row)return {classId:cls,state:'notSubmitted',rows:[]};
   if(row.schoolId!==m.schoolId||row.operationId!==op||row.classId!==cls||row.day!==day||row.mode!=='class')
     fail(502,'Class receipt identity needs review');
   if(row.state==='staging')return {classId:cls,state:'staging',rows:[]};
   if(row.state==='completed'||row.attendancePayloadPurged===true){
    const proof=row.attendanceOwnerReceipt;
    const verified=row.state==='completed'&&row.attendancePayloadPurged===true&&proof?.driveVerified===true&&
      proof.schoolId===m.schoolId&&proof.operationId===op&&proof.mode==='class'&&proof.classId===cls&&
      proof.submissionHash===row.submissionHash&&proof.rosterCount===row.rosterCount&&proof.personId===row.actorPersonId&&proof.documentId===row.actorDocumentId&&
      /^[a-f0-9]{64}$/.test(proof.requestHash||'')&&/^[a-f0-9]{64}$/.test(proof.payloadHash||'');
    if(!verified)fail(502,'Class completion proof needs review');
    return {classId:cls,state:'completed',operationId:op,submissionHash:row.submissionHash,rows:[]};
   }
   if(row.schoolId!==m.schoolId||row.operationId!==op||row.classId!==cls||row.day!==day||row.mode!=='class'||
      !['pending','retry','processing','needsAttention'].includes(row.state))
    fail(502,'Class receipt identity needs review');
   const request=JSON.parse(unprotect(row.payload,encryptionKey)),a=request.classAdmission;
   if(request.action!=='mobile_class_commit'||!a||a.schoolId!==m.schoolId||a.day!==day||a.operationId!==op||
      a.classId!==cls||a.actorPersonId!==row.actorPersonId||a.actorDocumentId!==row.actorDocumentId||
      a.submissionHash!==row.submissionHash||!Array.isArray(a.marks)||!Array.isArray(a.roster)||
      a.marks.length!==row.rosterCount||a.roster.length!==row.rosterCount||
      hash(JSON.stringify(a.marks))!==a.submissionHash||hash(JSON.stringify(a.roster.map(p=>[p.documentId,p.personId])))!==a.rosterHash)
     fail(502,'Class original proof mismatch');
   const rows=a.roster.map((p,i)=>{
    const mark=a.marks[i];
    if(!Array.isArray(mark)||mark[0]!==p.documentId||mark[1]!==p.personId||!['present','absent','leave'].includes(mark[2]))
      fail(502,'Class original roster mismatch');
    return {schoolId:m.schoolId,role:'student',personId:p.personId,documentId:p.documentId,
      name:p.name,studentClass:'Class '+cls,rollNo:p.rollNo,date:day,source:'CLASS_TEACHER',
      attendanceStatus:mark[2],markedByPersonId:a.actorPersonId,markedByDocumentId:a.actorDocumentId,markedByName:a.actorName,
      markedByKind:a.kind,markedAt:a.capturedAt,classOperationId:op,classSubmissionHash:a.submissionHash,
      cloudflareState:row.state,cloudflareAcceptedAt:row.createdAt};
   });
   return {classId:cls,state:row.state,operationId:op,submissionHash:row.submissionHash,rows};
  }));
  return {success:true,schoolId:m.schoolId,day,classes,available:true,
   rows:results.flatMap(r=>r.rows),receipts:results.map(({rows,...receipt})=>receipt)};
 }
 if(action==='managed/attendance/status'){
  if(!Array.isArray(b.operationIds)||b.operationIds.length>25||b.operationIds.some(id=>!/^[a-f0-9]{64}$/.test(id))||new Set(b.operationIds).size!==b.operationIds.length)fail(400,'Invalid attendance status batch');
  const rows=await Promise.all(b.operationIds.map(id=>attendanceRow(m.schoolId,id)));
  const operations=rows.map((row,index)=>{
   if(row.exists&&row.data().schoolId!==m.schoolId)fail(403,'Another school is not accessible');
   const value=row.data()||{},operationId=b.operationIds[index],receipt=value.attendanceOwnerReceipt;
   const verified=value.state==='completed'&&value.attendancePayloadPurged===true&&receipt?.version===1&&receipt.schoolId===m.schoolId&&receipt.operationId===operationId&&receipt.driveVerified===true&&/^[a-f0-9]{64}$/.test(receipt.payloadHash||'')&&/^[a-f0-9]{64}$/.test(receipt.requestHash||'');
   return {operationId,state:row.exists?value.state:'unknown',source:row.exists?row.source:null,createdAt:value.createdAt||null,cloudflareAcceptedAt:row.exists&&row.source==='cloudflare'&&value.state!=='staging'?value.createdAt||null:null,completedAt:value.state==='completed'?value.completedAt:null,driveProofVerified:verified===true,...(value.mode==='class'?{totalCount:value.rosterCount,verifiedCount:value.verifiedCount||0}: {})};
  });
  return {success:true,schoolId:m.schoolId,operations};
 }
 if(action==='managed/integrity/audit'){
  if(!COLLECTIONS.has(b.collection)||!Number.isSafeInteger(b.afterRow??2)||(b.afterRow??2)<2||(b.afterRow??2)>10000000)fail(400,'Invalid integrity audit');
  return signed(m,{action:'managed_integrity_audit',collection:b.collection,afterRow:b.afterRow??2});
 }
 if(action==='managed/changes'){
  const collections=b.collections,known=b.knownRevisions||{};
  if(!Array.isArray(collections)||collections.length>22||new Set(collections).size!==collections.length||collections.some(col=>!COLLECTIONS.has(col))||!known||typeof known!=='object'||Array.isArray(known)||Object.entries(known).some(([key,value])=>!collections.includes(key)||typeof value!=='string'||value.length>1000))fail(400,'Invalid delta checkpoint');
  if(b.headOnly!==undefined&&typeof b.headOnly!=='boolean')fail(400,'Invalid delta mode');
  const recordCheckpoints=b.knownRecordRevisions;
  if(recordCheckpoints!==undefined){
   if(!recordCheckpoints||typeof recordCheckpoints!=='object'||Array.isArray(recordCheckpoints))fail(400,'Invalid record checkpoint');
   let count=0;for(const [col,rows] of Object.entries(recordCheckpoints)){
    if(!collections.includes(col)||!rows||typeof rows!=='object'||Array.isArray(rows))fail(400,'Invalid record checkpoint');
    for(const [id,revision] of Object.entries(rows))if(++count>100000||!id||id.length>200||id.includes('/')||['.','..'].includes(id)||typeof revision!=='string'||!revision||revision.length>1000)fail(400,'Invalid record checkpoint');
   }
  }
  const body={action:'managed_delta',collections,knownRevisions:known,...(recordCheckpoints!==undefined?{knownRecordRevisions:recordCheckpoints}:{}),...(b.headOnly===true?{headOnly:true}:{})};
  const liveCollections=[];
  if(liveSync.enabled(m.schoolId))for(const collection of collections){
   if(!require('./live-sync').COLLECTIONS.has(collection))continue;
   const state=await liveMigration.state(m.schoolId,collection);
   if(state==='rolling_back')fail(503,'Verified rollback pending; checkpoint retained','LIVE_ROLLBACK_PENDING');
   if(state==='active')liveCollections.push(collection);
  }
  if(liveCollections.length&&b.liveProtocol!==1)fail(412,'Live sync protocol negotiation required','LIVE_PROTOCOL_REQUIRED');
  // A commit on another broker cannot invalidate this process's five-second
  // view cache. Verified delta apply must read current authoritative records.
  const cfNotices=edgeEnabled(m.schoolId)&&collections.includes('school_notices')&&!liveCollections.includes('school_notices')&&!(liveSync.enabled(m.schoolId)&&await liveMigration.rolledBack(m.schoolId,'school_notices'));
  const excluded=new Set([...liveCollections,...(cfNotices?['school_notices']:[])]);
  const driveBody=excluded.size?{...body,collections:collections.filter(c=>!excluded.has(c)),knownRevisions:Object.fromEntries(Object.entries(known).filter(([k])=>!excluded.has(k))),...(recordCheckpoints?{knownRecordRevisions:Object.fromEntries(Object.entries(recordCheckpoints).filter(([k])=>!excluded.has(k)))}:{})}:body;
  const provider=driveBody.collections.length?(b.headOnly===true?await readView(m.schoolId,driveBody,()=>signed(m,driveBody)):await schoolDeltaSingleflight(m.schoolId,driveBody,()=>signed(m,driveBody))):{success:true,schoolId:m.schoolId,syncProtocol:2,...(b.headOnly===true?{headOnly:true,revisions:{}}:{changes:{}})};
  // Each caller adds its own Cloudflare/live lanes, never mutating an in-flight
  // provider snapshot shared with a concurrent same-school authenticated read.
  const result={...provider,...(provider.changes?{changes:{...provider.changes}}:{}),...(provider.revisions?{revisions:{...provider.revisions}}:{})};
  if(cfNotices){const state=await cloudflareSync.notices(m.schoolId,()=>noticeBaseline(m.schoolId));if(b.headOnly===true)result.revisions={...result.revisions,school_notices:state.revision};else {const checkpoint=recordCheckpoints?.school_notices;const unchanged=known.school_notices===state.revision;const records=unchanged?{}:checkpoint?Object.fromEntries(Object.entries(state.records).filter(([id,r])=>checkpoint[id]!==r._syncRevision)):state.records;result.changes={...result.changes,school_notices:{syncProtocol:2,collectionRevision:state.revision,records,unchanged,...(checkpoint?{partialRecords:true}:{})}};}}
  if(liveCollections.length){
   const head=await liveSync.command(m.schoolId,{command:'head'});
   for(const collection of liveCollections){
    const cursor=head.collections?.find(item=>item.collection===collection&&item.state==='active')?.cursor;
    if(!Number.isSafeInteger(cursor)||cursor<0)fail(503,'Live collection head unverified','LIVE_HEAD_UNVERIFIED');
    const revision=(await liveGateway.head(m.schoolId,collection,record=>signedRequest(m,record),head)).collectionRevision;
    if(b.headOnly===true){result.revisions={...result.revisions,[collection]:revision};continue;}
    const group=await liveGateway.records(m.schoolId,{operation:'read',collection,syncProtocol:2,liveProtocol:1,knownRevision:known[collection]},record=>signedRequest(m,record));
    const checkpoint=recordCheckpoints?.[collection];
    if(checkpoint){group.records=Object.fromEntries(Object.entries(group.records).filter(([id,row])=>checkpoint[id]!==row._syncRevision));group.partialRecords=true;}
    result.changes={...result.changes,[collection]:group};
   }
  }

  if(b.headOnly===true){
   if(result.headOnly!==true||result.syncProtocol!==2||!result.revisions||typeof result.revisions!=='object'||Array.isArray(result.revisions)||Object.keys(result.revisions).length!==collections.length||collections.some(col=>typeof result.revisions[col]!=='string'||!result.revisions[col]||result.revisions[col].length>1000))fail(502,'Invalid school change heads');
   return {success:true,schoolId:m.schoolId,syncProtocol:2,headOnly:true,revisions:result.revisions};
  }
  if(result.syncProtocol!==2||!result.changes||typeof result.changes!=='object'||Object.keys(result.changes).length!==collections.length)fail(502,'Invalid delta response');
  for(const col of collections){const group=result.changes[col];if(!group||(group.partialRecords!==undefined&&typeof group.partialRecords!=='boolean')||group.partialRecords===true&&(!recordCheckpoints||!Object.prototype.hasOwnProperty.call(recordCheckpoints,col))||group.syncProtocol!==2||typeof group.collectionRevision!=='string'||!group.records||typeof group.records!=='object'||Array.isArray(group.records)||Object.values(group.records).some(row=>!row||row.schoolId!==m.schoolId))fail(502,'Foreign or invalid school delta');}
  return result;
 }
 // Inactive controlled-import foundation. No arbitrary managed Sheet edits.
 if(['managed/student-import/preview','managed/student-import/commit','managed/student-import/sheet/setup','managed/student-import/sheet/read'].includes(action)){
  if(studentImportEnabled!==true)fail(503,'Controlled student import is not enabled','IMPORT_DISABLED');
  let importRows=b.rows;
  const readSheet=async(create=false)=>{
   const result=await signed(m,{action:create?'managed_import_sheet_setup':'managed_import_sheet_read',...(create?{confirmCreate:b.confirmCreate===true}:{})});
   if(result.headerVersion!==1||result.source!=='designated-sheet'||typeof result.sheetId!=='string'||result.sheetId.length>200||!Array.isArray(result.rows)||result.rows.length>100||typeof result.fingerprint!=='string'||result.fingerprint.length>200)fail(502,'Unverified designated Import Sheet');
   return result;
  };
  if(action.endsWith('/sheet/setup')){if(b.confirmCreate!==true)fail(400,'Confirm designated Import Sheet creation');return readSheet(true);}
  if(action.endsWith('/sheet/read'))return readSheet();
  let sourceFingerprint=null,sourceSheetId=null;
  if(b.source!==undefined&&b.source!=='designated-sheet')fail(400,'Invalid import source');
  if(b.source==='designated-sheet'){if(b.rows!==undefined)fail(400,'Sheet source cannot accept replacement rows');const source=await readSheet();importRows=source.rows;sourceFingerprint=source.fingerprint;sourceSheetId=source.sheetId;}
  if(!Array.isArray(importRows)||importRows.length<1||importRows.length>100||JSON.stringify(importRows).length>100000)fail(400,'Import requires 1–100 bounded rows');
  const rowsHash=canonicalHash(importRows);
  const read=async()=>{
   const result=await signed(m,{action:'managed_records',collection:'students_directory',operation:'read',syncProtocol:2});
   if(result.syncProtocol!==2||typeof result.collectionRevision!=='string'||!result.records||typeof result.records!=='object'||Array.isArray(result.records)||Object.keys(result.records).length>100000)fail(502,'Unverified student snapshot');
   for(const [id,r]of Object.entries(result.records))if(['__proto__','prototype','constructor','.','..'].includes(id)||!r||r.schoolId!==m.schoolId||typeof r._syncRevision!=='string'||!r._syncRevision||r._syncRevision.length>100)fail(409,'Student snapshot needs administrator review');
   return result.records;
  };
  const records=await read();
  const refFor=slot=>db.doc('school_import_preview_private/'+hash(m.schoolId+'/'+slot));
  const relevant=r=>Object.fromEntries(Object.entries(r).filter(([k])=>!k.startsWith('_sync')));
  if(action.endsWith('/preview')){
   let plan;try{plan=planStudentImport({schoolId:m.schoolId,rows:importRows,currentRecords:Object.entries(records).map(([studentId,r])=>({schoolId:m.schoolId,studentId,name:r.name,class:r.studentClass??r.class,section:r.section??'',rollNo:r.rollNo,revision:r._syncRevision,deleted:r._syncDeleted===true}))});}catch{fail(409,'Student snapshot or import requires review');}
   if(!plan.valid)return {success:true,...plan};
   const operations=plan.operations.map(op=>{
    const prior=records[op.studentId]||{};
    const data={...prior,schoolId:m.schoolId,name:op.record.name,studentClass:op.record.class,section:op.record.section,rollNo:op.record.rollNo};
    if(!records[op.studentId]||Object.hasOwn(prior,'class'))data.class=op.record.class;
    for(const key of Object.keys(data))if(key.startsWith('_sync'))delete data[key];
    return {...op,data,operationId:canonicalHash([op.operationId,data])};
   });
   const planId=canonicalHash([plan.planId,operations,sourceFingerprint,sourceSheetId]);
   if(Buffer.byteLength(JSON.stringify(operations))>500000)fail(400,'Import preview exceeds safe storage bound');
   const expiresAt=now()+1800000,admission=db.doc('school_import_admission_private/'+m.schoolId);
   await db.runTransaction(async tx=>{
    const saved=await tx.get(admission);let ledger={schoolId:m.schoolId,plans:[]};
    try{if(saved.exists)ledger=JSON.parse(unprotect(saved.data().sealed,encryptionKey));}catch{fail(503,'Import admission requires administrator review');}
    if(ledger.schoolId!==m.schoolId||!Array.isArray(ledger.plans)||ledger.plans.length>20)fail(503,'Import admission requires administrator review');
    const active=ledger.plans.filter(p=>p.expiresAt>now());
    if(active.some(p=>!Number.isInteger(p.slot)||p.slot<0||p.slot>=20)||new Set(active.map(p=>p.slot)).size!==active.length)fail(503,'Import admission requires administrator review');
    const old=active.find(p=>p.planId===planId),occupied=new Set(active.map(p=>p.slot));
    if(!old&&active.length>=20)fail(429,'Too many active import previews; wait for expiry');
    const slot=old?old.slot:Array.from({length:20},(_,i)=>i).find(i=>!occupied.has(i));
    tx.set(admission,{sealed:protect(JSON.stringify({schoolId:m.schoolId,plans:[...active.filter(p=>p.planId!==planId),{planId,expiresAt,slot}]}),encryptionKey)});
    tx.set(refFor(slot),{sealed:protect(JSON.stringify({planId,schoolId:m.schoolId,actor:m.uid,rowsHash,sourceFingerprint,sourceSheetId,expiresAt,operations}),encryptionKey)});
   });
   return {success:true,...plan,planId,sourceFingerprint,sourceSheetId,expiresAt,operations:operations.map(({data,...op})=>op),requiresAdminCommit:true};
  }
  if(!/^[a-f0-9]{64}$/.test(b.planId||''))fail(400,'Exact preview plan required');
  const admission=await db.doc('school_import_admission_private/'+m.schoolId).get();let entry;
  try{const ledger=admission.exists?JSON.parse(unprotect(admission.data().sealed,encryptionKey)):null;if(ledger?.schoolId===m.schoolId&&Array.isArray(ledger.plans)&&ledger.plans.length<=20)entry=ledger.plans.find(p=>p.planId===b.planId&&p.expiresAt>now());}catch{fail(409,'Import preview verification failed');}
  if(!entry||!Number.isInteger(entry.slot)||entry.slot<0||entry.slot>=20)fail(409,'Import preview changed or expired');
  const saved=await refFor(entry.slot).get();let plan;
  try{if(saved.exists)plan=JSON.parse(unprotect(saved.data().sealed,encryptionKey));}catch{fail(409,'Import preview verification failed');}
  if(!saved.exists||plan.planId!==b.planId||plan.schoolId!==m.schoolId||plan.actor!==m.uid||plan.rowsHash!==rowsHash||plan.sourceFingerprint!==sourceFingerprint||plan.sourceSheetId!==sourceSheetId||plan.expiresAt<=now())fail(409,'Import preview changed or expired');
  const outcomes=[];
  for(const op of plan.operations){
   const current=records[op.studentId];
   if(current?._syncOperationId===op.operationId&&canonicalHash(relevant(current))===canonicalHash(op.data)){outcomes.push({studentId:op.studentId,operationId:op.operationId,state:'verified',recordRevision:current._syncRevision});continue;}
   if((current?._syncRevision??null)!==op.expectedRevision){outcomes.push({studentId:op.studentId,operationId:op.operationId,state:'conflict'});break;}
   try{
    const fresh=await identity(req,m.schoolId);if(!lease(fresh).allowed||fresh.entitlement.status!=='trial'&&fresh.entitlement.activated!==true)fail(403,'School access changed');
    const ack=await signed(fresh,{action:'managed_records',collection:'students_directory',operation:'write',syncProtocol:2,id:op.studentId,data:op.data,operationId:op.operationId,expectedRecordRevision:op.expectedRevision??''});
    invalidate(m.schoolId);
    if(ack.syncProtocol!==2||typeof ack.recordRevision!=='string'||!ack.recordRevision)throw Error('Unverified import ACK');
    const final=(await read())[op.studentId];
    if(!final||final._syncRevision!==ack.recordRevision||final._syncOperationId!==op.operationId||canonicalHash(relevant(final))!==canonicalHash(op.data))throw Error('Import readback pending');
    outcomes.push({studentId:op.studentId,operationId:op.operationId,state:'verified',recordRevision:ack.recordRevision});
   }catch(error){outcomes.push({studentId:op.studentId,operationId:op.operationId,state:error.status===409?'conflict':'pending'});break;}
  }
  return {success:true,schoolId:m.schoolId,planId:b.planId,atomicBatch:false,outcomes,remaining:plan.operations.length-outcomes.length,verified:outcomes.length===plan.operations.length&&outcomes.every(o=>o.state==='verified')};
 }
 if(['managed/card/issue','managed/card/reissue','managed/card/revoke','managed/card/status','managed/card/verify'].includes(action)){
  if(cardIssueEnabled!==true)fail(503,'Card lifecycle is not enabled','CARD_ISSUE_DISABLED');
  const operation=action.substring('managed/card/'.length);
  if(!lease(m).allowed||(m.entitlement.status!=='trial'&&m.entitlement.activated!==true))fail(403,'School licence is inactive');
  const readPerson=async(school,role,personId)=>{
   if(school!==m.schoolId)fail(403,'Another school is not accessible');
   if(role==='office_staff'||role==='other_staff'){
    const result=await signed(m,{action:'managed_records',collection:'school_settings',id:'staff_payroll_directory',operation:'read',syncProtocol:2});
    if(!result||result.syncProtocol!==2||!result.records||typeof result.records!=='object'||Array.isArray(result.records))fail(502,'Verified staff directory required','CARD_PERSON_UNVERIFIED');
    const directory=result.records.staff_payroll_directory,rows=Array.isArray(directory?.staff)?directory.staff:[];
    const matches=rows.filter(row=>row&&row.mobileStableId===personId&&row.active!==false&&row.deleted!==true&&row._syncDeleted!==true&&
      (role==='office_staff'?row.role==='Office staff':['Other staff','Driver','Guard','Support staff','Other'].includes(row.role)));
    if(matches.length!==1)fail(409,'Staff card identity requires review');
    return {...matches[0],schoolId};
   }
   const collection=role==='student'?'students_directory':'teachers_directory';
   const result=await signed(m,{action:'managed_records',collection,operation:'read',syncProtocol:2});
   if(!result||result.syncProtocol!==2||!result.records||typeof result.records!=='object'||Array.isArray(result.records)||Object.keys(result.records).length>100000)fail(502,'Verified school person inventory required','CARD_PERSON_UNVERIFIED');
   const direct=result.records[personId];
   if(direct&&direct.schoolId===school)return direct;
   const matches=Object.values(result.records).filter(r=>r&&r.schoolId===school&&r.mobileStableId===personId);
   if(matches.length!==1)fail(409,'Card person identity requires review');
   return matches[0];
  };
  return cardAuthority({request:{...b,operation},identity:m,readPerson});
 }
 if(action==='managed/records/batch'){
  if(Array.isArray(b.operations)&&b.operations.some(op=>op?.collection==='school_settings'&&String(op.id||'').startsWith('attendance_class_receipt_')))fail(403,'Attendance receipt is managed by the delivery owner');
  if(Array.isArray(b.operations)&&b.operations.some(op=>op?.collection==='school_config'&&typeof op.id==='string'&&op.id.startsWith('universal_uid_v1_')))fail(403,'UID reservations are server-owned','UID_OWNER_REQUIRED');
  if(!Array.isArray(b.operations)||b.operations.length<1||b.operations.length>10||JSON.stringify(b.operations).length>256000)fail(400,'Invalid record batch');
  if(b.operations.some(op=>['fee_payments','fee_ledger'].includes(op?.collection)&&op?.data?.feeBillingPolicyVersion===1))
   fail(409,'Versioned fee records require the Cloudflare financial validation path','FEE_CLOUDFLARE_VALIDATION_REQUIRED');
  const seen=new Set(),operationIds=new Set();
  const operations=b.operations.map(op=>{
   if(!op||!COLLECTIONS.has(op.collection)||['students_directory','teachers_directory','documents','backups'].includes(op.collection)||
     op.operation!=='write'||op.syncProtocol!==2||typeof op.id!=='string'||!/^[^/]{1,200}$/.test(op.id)||['.','..','__proto__','prototype','constructor'].includes(op.id)||
     !/^[A-Za-z0-9_-]{16,100}$/.test(op.operationId||'')||typeof op.expectedRecordRevision!=='string'||op.expectedRecordRevision.length>100||(seen.has(op.collection+'/'+op.id)||operationIds.has(op.operationId)))fail(400,'Invalid batch operation');
   seen.add(op.collection+'/'+op.id);operationIds.add(op.operationId);return {action:'managed_records',operation:'write',collection:op.collection,id:op.id,...(b.liveProtocol===1?{liveProtocol:1,createIntent:op.createIntent===true}:{}),
    syncProtocol:2,operationId:op.operationId,expectedRecordRevision:op.expectedRecordRevision,data:{...clean(op.data),schoolId:m.schoolId}};
  });
  for(const op of operations)await guardTemplateManifest(m,op);
  if(liveSync.enabled(m.schoolId)){
   const states=await Promise.all(operations.map(op=>liveMigration.state(m.schoolId,op.collection)));
   const rolledBackNotices=operations.some(op=>op.collection==='school_notices')&&await liveMigration.rolledBack(m.schoolId,'school_notices');
   if(rolledBackNotices||states.some(state=>state==='active'||state==='rolling_back')){
    if(b.liveProtocol!==1)fail(412,'Live sync protocol negotiation required','LIVE_PROTOCOL_REQUIRED');
    if(states.some(state=>state==='rolling_back'||state==='preparing'))fail(503,'Sync migration pending; saved changes retained','LIVE_MIGRATION_PENDING');
    const acknowledgements=[];
    for(const op of operations){
     try{acknowledgements.push({...await signed(m,op),operationId:op.operationId,success:true});}
     catch(error){acknowledgements.push({operationId:op.operationId,success:false,code:error.code==='RECORD_REVISION_CONFLICT'?'SCRIPT_RECORD_REVISION_CONFLICT':error.code||'SCRIPT_OPERATION_FAILED'});}
    }
    return {success:true,schoolId:m.schoolId,syncProtocol:2,recordWriteBatchVersion:1,acknowledgements};
   }
  }
  if(!(allEdge(m.schoolId)&&m.edgeDeliveryVersion===1)&&edgeEnabled(m.schoolId)&&operations.some(op=>op.collection==='school_notices')){const acknowledgements=[];for(const op of operations){try{const ack=await signed(m,op);acknowledgements.push({...ack,operationId:op.operationId,success:true});}catch(error){acknowledgements.push({operationId:op.operationId,success:false,code:error.code==='RECORD_REVISION_CONFLICT'?'SCRIPT_RECORD_REVISION_CONFLICT':'SCRIPT_OPERATION_FAILED'});}}return {success:true,schoolId:m.schoolId,syncProtocol:2,recordWriteBatchVersion:1,acknowledgements};}
  if(allEdge(m.schoolId)&&m.edgeDeliveryVersion===1&&operations.some(op=>op.collection==='school_notices'))fail(400,'Notice batches use their existing dedicated lane','EDGE_BATCH_NOTICE_MIX');
  const tickets=[];for(const op of operations)tickets.push(await deliveryBudget(syncDelivery.prepare(m.schoolId,op)));
  const result=await signed(m,{action:'managed_records_batch',operations});
  if(result.edgeDeliveryVersion===1&&result.delivery)return result;
  if(result.syncProtocol!==2||result.recordWriteBatchVersion!==1||!Array.isArray(result.acknowledgements)||result.acknowledgements.length>operations.length)fail(502,'Invalid batch acknowledgement');
  const replied=new Set();
  for(const ack of result.acknowledgements){
   const index=operations.findIndex(op=>op.operationId===ack.operationId);
   if(index<0||replied.has(ack.operationId)||typeof ack.success!=='boolean'||ack.success&&(typeof ack.recordRevision!=='string'||!ack.recordRevision))fail(502,'Unverified batch receipt');
   replied.add(ack.operationId);
   if(ack.success){if(tickets[index])await deliveryBudget(syncDelivery.committed(tickets[index],ack.recordRevision)).catch(()=>{});else await changeHint(m.schoolId,operations[index].collection,operations[index].id);}
   else if(ack.code==='SCRIPT_RECORD_REVISION_CONFLICT'&&tickets[index])await syncDelivery.rejected(tickets[index]).catch(()=>{});
  }
  invalidate(m.schoolId);return result;
 }
 if(action==='managed/records'){
  if(b.collection==='school_settings'&&b.operation!=='read'&&String(b.id||'').startsWith('attendance_class_receipt_'))fail(403,'Attendance receipt is managed by the delivery owner');
  if(b.collection==='school_config'&&b.operation!=='read'&&typeof b.id==='string'&&b.id.startsWith('universal_uid_v1_'))fail(403,'UID reservations are server-owned','UID_OWNER_REQUIRED');
  if(!COLLECTIONS.has(b.collection)||!['read','write','delete','recover'].includes(b.operation))fail(400,'Invalid school collection operation');if(b.operation!=='read'&&(!/^[^/]{1,200}$/.test(b.id||'')||['.','..'].includes(b.id)))fail(400,'Invalid record ID');const data=['write','recover'].includes(b.operation)?{...clean(b.data),schoolId:m.schoolId}:undefined;
  if(b.operation!=='read'&&['fee_payments','fee_ledger'].includes(b.collection)&&data?.feeBillingPolicyVersion===1){
   const feeStates=await Promise.all(['students_directory','fee_payments','fee_ledger'].map(collection=>liveMigration.state(m.schoolId,collection)));
   if(!(allEdge(m.schoolId)&&liveSync.enabled(m.schoolId)&&feeStates.every(state=>state==='active')))
    fail(503,'Versioned fee writes require active Cloudflare student, payment and ledger baselines; local save retained','FEE_CLOUDFLARE_VALIDATION_REQUIRED');
  }
  if(b.expectedRevision!==undefined&&(b.collection!=='documents'||typeof b.expectedRevision!=='string'||b.expectedRevision.length>100))fail(400,'Invalid document version');if(b.syncProtocol!==undefined&&b.syncProtocol!==2)fail(400,'Invalid sync protocol');
  if(b.syncProtocol===2&&b.operation!=='read'&&(!/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId||'')||typeof b.expectedRecordRevision!=='string'||b.expectedRecordRevision.length>100))fail(400,'Invalid sync operation');
  if(b.deletedTeacherGeneration!==undefined&&(b.collection!=='teachers_directory'||b.operation!=='delete'||typeof b.deletedTeacherGeneration!=='string'||!b.deletedTeacherGeneration||b.deletedTeacherGeneration.length>200))fail(400,'Invalid teacher deletion generation');
  if(b.deletedStudentGeneration!==undefined&&(b.collection!=='students_directory'||b.operation!=='delete'||typeof b.deletedStudentGeneration!=='string'||!b.deletedStudentGeneration||b.deletedStudentGeneration.length>200))fail(400,'Invalid student deletion generation');
  if(b.deleteEverywhereVersion!==undefined&&(b.deleteEverywhereVersion!==1||b.operation!=='delete'||b.syncProtocol!==2))fail(400,'Invalid delete-everywhere operation');
  if(b.operation==='read'&&b.collection==='school_settings'&&b.id==='document_templates'&&
     b.syncProtocol===2&&b.liveProtocol===1&&b.knownRevision===undefined)
   return readDocumentTemplateSelection(m.schoolId);
  await guardTemplateManifest(m,{...b,data});
  const acknowledged=await signed(m,{action:'managed_records',operation:b.operation,collection:b.collection,
    ...(b.liveProtocol===1?{liveProtocol:1,createIntent:b.createIntent===true,...(b.cachedBaseline?{cachedBaseline:clean(b.cachedBaseline)}:{})}:{}),
    ...(b.syncProtocol===2?{syncProtocol:2,...(b.operation==='read'?{knownRevision:typeof b.knownRevision==='string'?b.knownRevision:''}:{operationId:b.operationId,expectedRecordRevision:b.expectedRecordRevision})}:{}),...(b.id?{id:b.id}:{}),...(data?{data}:{}),...(b.deletedStudentGeneration!==undefined?{deletedStudentGeneration:b.deletedStudentGeneration}:{}),...(b.deletedTeacherGeneration!==undefined?{deletedTeacherGeneration:b.deletedTeacherGeneration}:{}),...(b.expectedRevision!==undefined?{expectedRevision:b.expectedRevision}:{}),...(b.deleteEverywhereVersion===1?{deleteEverywhereVersion:1}:{}),...(Number.isFinite(b.expectedUploadedAt)?{expectedUploadedAt:b.expectedUploadedAt}:{})});
  if(b.operation!=='read')invalidate(m.schoolId);
  // Only verified durable Script ACK permits a hint. FCM is optional and never
  // changes the storage acknowledgement or sends private school content.
  const owner=b.operation==='write'&&(b.collection==='students_directory'||b.collection==='teachers_directory')?{personId:data.mobileStableId||b.id,role:b.collection==='students_directory'?'student':'teacher'}:b.operation==='write'&&data?.personId?{personId:data.personId,role:data.ownerRole||data.role||'student'}:undefined;
  if((b.syncProtocol===2||(b.collection==='documents'&&typeof b.expectedRevision==='string'))&&acknowledged.syncProtocol===2&&typeof acknowledged.recordRevision==='string'&&b.operation!=='read'&&['school_notices','school_config','school_settings','school_calendar','students_directory','teachers_directory','teacher_schedules','attendance_records','attendance_logs','teacher_attendance','fee_settings','fee_ledger','fee_payments','teacher_salary','exams','exam_center_results','exam_results','documents'].includes(b.collection))
   void notifyChanged(m.schoolId,b.operationId||hash(m.schoolId+'/'+b.collection+'/'+b.id+'/'+acknowledged.recordRevision),b.collection==='school_notices'&&b.operation==='write',owner).catch(error=>{const safe=['messaging/authentication-error','messaging/mismatched-credential','messaging/server-unavailable'];try{pushDiagnostics({event:'managed_push_hint_failure',code:safe.includes(error.code)?error.code:'FCM_UNAVAILABLE'});}catch{}});
  return acknowledged;
 }
 if(action==='managed/file/inventory'){
  if(b.cursor!==undefined&&b.cursor!==null&&!/^[A-Za-z0-9_-]{1,200}$/.test(b.cursor))fail(400,'Invalid binary inventory cursor');
  const result=await signed(m,{action:'managed_binary_inventory',...(b.cursor?{cursor:b.cursor}:{})});
  if(result.binaryInventoryVersion!==1||!/^[a-f0-9]{64}$/.test(result.inventoryFingerprint||'')||result.inventoryScope!=='application_media_folders'||!Number.isSafeInteger(result.observedAt)||typeof result.partial!=='boolean'||typeof result.scanLimited!=='boolean'||typeof result.coverageComplete!=='boolean'||!Array.isArray(result.items)||result.items.length>5||(result.nextCursor!==null&&!/^[A-Za-z0-9_-]{1,200}$/.test(result.nextCursor||'')))fail(502,'Unverified binary inventory','BINARY_INVENTORY_UNVERIFIED');
  const ids=new Set();for(const item of result.items){if(!item||! /^[A-Za-z0-9_-]{1,200}$/.test(item.fileId||'')||ids.has(item.fileId)||!Number.isSafeInteger(item.sizeBytes)||item.sizeBytes<0||typeof item.name!=='string'||item.name.length>1000||typeof item.mime!=='string'||item.mime.length>200)fail(502,'Invalid binary inventory','BINARY_INVENTORY_UNVERIFIED');ids.add(item.fileId);
   if(item.verification==='bytes_hashed'){if(item.sizeBytes<1||item.sizeBytes>20*1024*1024||!/^[a-f0-9]{64}$/.test(item.sha256||'')||typeof item.version!=='string'||item.version.length>150)fail(502,'Invalid binary verification','BINARY_INVENTORY_UNVERIFIED');}
   else if(item.verification!=='unavailable'||result.partial!==true||result.coverageComplete!==false)fail(502,'Binary hashes unavailable','BINARY_INVENTORY_UNVERIFIED');
  }return {...result,binaryRangeVersion:1};
 }
 if(action==='managed/file/download/part'){
  if(!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||'')||!/^[a-f0-9]{64}$/.test(b.expectedSha256||'')||typeof b.expectedVersion!=='string'||b.expectedVersion.length<1||b.expectedVersion.length>150||!Number.isSafeInteger(b.offset)||b.offset<0||b.offset>=20*1024*1024||!Number.isSafeInteger(b.length)||b.length<1||b.length>512*1024)fail(400,'Invalid binary range');
  const item=await rangedBinary(m,b);
  if(b.offset>=item.sizeBytes)fail(400,'Binary range exceeds verified file');
  const bytes=item.bytes.subarray(b.offset,Math.min(item.sizeBytes,b.offset+b.length));
  return {success:true,schoolId:m.schoolId,binaryRangeVersion:1,fileId:item.fileId,sha256:item.sha256,version:item.version,sizeBytes:item.sizeBytes,offset:b.offset,nextOffset:b.offset+bytes.length,chunkSha256:createHash('sha256').update(bytes).digest('hex'),base64:bytes.toString('base64')};
 }
 if(action==='managed/file/download'){
  if(!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||'')||!/^[a-f0-9]{64}$/.test(b.expectedSha256||'')||typeof b.expectedVersion!=='string'||b.expectedVersion.length<1||b.expectedVersion.length>150)fail(400,'Invalid binary download');
  const result=await signed(m,{action:'managed_binary_download',fileId:b.fileId,expectedSha256:b.expectedSha256,expectedVersion:b.expectedVersion});
  if(result.binaryDownloadVersion!==1||result.fileId!==b.fileId||result.sha256!==b.expectedSha256||result.version!==b.expectedVersion||typeof result.base64!=='string'||result.base64.length>28*1024*1024||!Number.isSafeInteger(result.sizeBytes)||result.sizeBytes<1||result.sizeBytes>20*1024*1024)fail(502,'Unverified binary download','BINARY_DOWNLOAD_UNVERIFIED');
  const bytes=Buffer.from(result.base64,'base64');if(bytes.length!==result.sizeBytes||createHash('sha256').update(bytes).digest('hex')!==b.expectedSha256)fail(502,'Binary content verification failed','BINARY_DOWNLOAD_UNVERIFIED');return result;
 }
 if(action==='managed/record/media/stage/resumable'){
  // Original school person record + ONE original portrait share an immutable
  // R2-backed Cloudflare file receipt. Other media and atomic bundles retain
  // their original version-safe owners until explicitly migrated.
  if(!allEdge(m.schoolId)||!edgeDelivery)
   fail(503,'Cloudflare media record delivery is disabled','PHOTO_RECORD_STAGE_UNAVAILABLE');
  const r=b.record,d=r?.data;
  if(r?.version!==1||r.schoolId!==m.schoolId||
     !['students_directory','teachers_directory'].includes(r.collection)||
     r.operation!=='write'||r.mediaPrefix!=='photo'||
     !/^[A-Za-z0-9_-]{1,200}$/.test(r.id||'')||
     !/^[A-Za-z0-9_-]{16,100}$/.test(r.operationId||'')||
     typeof r.expectedRecordRevision!=='string'||r.expectedRecordRevision.length>100||
     !/^[a-f0-9]{64}$/.test(r.sourceHash||'')||
     !d||typeof d!=='object'||Array.isArray(d)||
     d.schoolId!==m.schoolId||d.photoSourceHash!==r.sourceHash||
     Object.hasOwn(d,'photoUrl')||Object.hasOwn(d,'photoFileId')||
     Object.keys(d).some(k=>/base64|localpath|password|private_key|secret/i.test(k))||
     JSON.stringify(r).length>190000)
   fail(400,'Invalid original person/photo stage');
  if(!['begin','part'].includes(b.operation)||
     !/^[a-f0-9]{64}$/.test(b.uploadKey||'')||
     !/^[a-f0-9]{64}$/.test(b.sha256||'')||
     b.uploadKey!==hash(JSON.stringify([m.schoolId,r.collection,r.id,r.operationId,b.sha256]))||
     !Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||
     b.sizeBytes>20*1024*1024||
     typeof b.name!=='string'||!b.name||b.name.length>200||
     !/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||''))
   fail(400,'Invalid portrait chunk stage');
  if(b.operation==='part'){
   if(!Number.isSafeInteger(b.offset)||b.offset<0||b.offset>=b.sizeBytes||
      typeof b.base64!=='string'||!b.base64||b.base64.length>700000||
      !/^[A-Za-z0-9+/]*={0,2}$/.test(b.base64)||
      !/^[a-f0-9]{64}$/.test(b.chunkSha256||''))
    fail(400,'Invalid portrait chunk');
   const bytes=Buffer.from(b.base64,'base64');
   if(!bytes.length||bytes.length>512*1024||
      b.offset+bytes.length>b.sizeBytes||
      bytes.toString('base64')!==b.base64||
      hash(bytes)!==b.chunkSha256)
    fail(400,'Invalid portrait chunk SHA-256');
  }else{
   // Never wait on slow Google Apps Script just to accept durable bytes.
   // School linkage is checked by the broker; later Drive retries own itself.
   const configured=await cachedRead(storageStates,m.schoolId,
     ()=>db.doc('school_storage_private/'+m.schoolId).get());
   if(!configured.exists||configured.data().ready!==true)
    fail(409,'Connect this school Drive before uploading','SCHOOL_STORAGE_NOT_CONNECTED');
  }
  const out=await edgeDelivery.file(m.schoolId,{
    action:'managed_upload_resumable',operation:b.operation,
    uploadKey:b.uploadKey,sha256:b.sha256,sizeBytes:b.sizeBytes,
    name:b.name,mime:b.mime,record:clean(r),
    ...(b.operation==='part'?{
      offset:b.offset,base64:b.base64,chunkSha256:b.chunkSha256}:{})});
  if(out?.success===true&&out.schoolId===m.schoolId&&
     out.cloudflareAccepted===true&&out.edgeDeliveryVersion===1&&
     out.delivery?.lane==='file-'+out.delivery.id)return out;
  if(out?.success===true&&out.schoolId===m.schoolId&&
     out.uploadResumableVersion===1&&out.uploadKey===b.uploadKey&&
     out.sha256===b.sha256&&out.sizeBytes===b.sizeBytes&&
     out.cloudflareAccepted===true&&out.driveState==='receiving')return out;
  fail(502,'Original portrait stage ACK unverified','PHOTO_RECORD_STAGE_UNVERIFIED');
 }
 if(action==='managed/document/stage/resumable'){
  // Every chunk carries the identical, immutable document sidecar. No client
  // receives a Drive fileId until the broker has published its metadata.
  if(!allEdge(m.schoolId)||!edgeDelivery)
   fail(503,'Cloudflare document delivery is not enabled','DOCUMENT_STAGE_UNAVAILABLE');
  const d=b.document,meta=d?.data;
  if(d?.version!==1||d.schoolId!==m.schoolId||
     !/^[A-Za-z0-9_-]{1,200}$/.test(d.id||'')||
     !/^[A-Za-z0-9_-]{16,100}$/.test(d.operationId||'')||
     typeof d.expectedRecordRevision!=='string'||d.expectedRecordRevision.length>100||
     (d.expectedRevision!==undefined&&
      (typeof d.expectedRevision!=='string'||d.expectedRevision.length>100||
       d.expectedRevision.length>0&&!d.expectedRecordRevision))||
     (d.expectedUploadedAt!==undefined&&
      (!Number.isFinite(d.expectedUploadedAt)||d.expectedUploadedAt<0))||
     !meta||typeof meta!=='object'||Array.isArray(meta)||
     meta.schoolId!==m.schoolId||meta.documentId!==d.id||
     meta.documentRevision!==d.operationId||
     typeof meta.studentId!=='string'||!meta.studentId||
     !/^[a-f0-9]{64}$/.test(meta.contentHash||'')||
     Object.keys(meta).some(k=>/base64|localpath|password|private_key|secret/i.test(k)||
      ['fileId','fileUrl','_syncRevision','_syncOperationId'].includes(k))||
     JSON.stringify(d).length>24000)
   fail(400,'Invalid immutable document staging request');
  if(!['begin','part'].includes(b.operation)||
     !/^[a-f0-9]{64}$/.test(b.uploadKey||'')||
     b.uploadKey!==hash(d.id+':'+d.operationId)||
     !/^[a-f0-9]{64}$/.test(b.sha256||'')||
     b.sha256!==meta.contentHash||
     !Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||
     b.sizeBytes>20*1024*1024||
     typeof b.name!=='string'||!b.name||b.name.length>200||
     !/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||''))
   fail(400,'Invalid document chunk manifest');
  if(meta.scanQuotaVersion===1&&(!Number.isSafeInteger(meta.pageCount)||meta.pageCount<1||meta.pageCount>8||meta.sizeBytes!==b.sizeBytes||b.sizeBytes>500*1024))fail(422,'Student scan inventory limit exceeded','SCRIPT_STUDENT_SCAN_LIMIT');
  if(b.operation==='part'){
   if(!Number.isSafeInteger(b.offset)||b.offset<0||b.offset>=b.sizeBytes||
      typeof b.base64!=='string'||!b.base64||b.base64.length>700000||
      !/^[A-Za-z0-9+/]*={0,2}$/.test(b.base64)||
      !/^[a-f0-9]{64}$/.test(b.chunkSha256||''))
    fail(400,'Invalid document chunk');
   const bytes=Buffer.from(b.base64,'base64');
   if(!bytes.length||bytes.length>512*1024||
      b.offset+bytes.length>b.sizeBytes||
      bytes.toString('base64')!==b.base64||
      hash(bytes)!==b.chunkSha256)
    fail(400,'Invalid document chunk SHA-256');
  }else{
   // Verified on school setup; do not wait on Google Script availability
   // while saving durable bytes at Cloudflare. Broker retries Drive later.
   const configured=await cachedRead(storageStates,m.schoolId,
     ()=>db.doc('school_storage_private/'+m.schoolId).get());
   if(!configured.exists||configured.data().ready!==true)
    fail(409,'Connect this school Drive before uploading','SCHOOL_STORAGE_NOT_CONNECTED');
  }
  const out=await edgeDelivery.file(m.schoolId,{
   action:'managed_upload_resumable',operation:b.operation,
   uploadKey:b.uploadKey,sha256:b.sha256,sizeBytes:b.sizeBytes,
   name:b.name,mime:b.mime,document:clean(d),
   ...(b.operation==='part'?{offset:b.offset,base64:b.base64,chunkSha256:b.chunkSha256}:{})});
  if(out?.success===true&&out.schoolId===m.schoolId&&
     out.cloudflareAccepted===true&&out.edgeDeliveryVersion===1&&
     out.delivery?.lane==='file-'+out.delivery.id)return out;
  if(out?.success===true&&out.schoolId===m.schoolId&&
     out.uploadResumableVersion===1&&out.uploadKey===b.uploadKey&&
     out.sha256===b.sha256&&out.sizeBytes===b.sizeBytes&&
     out.cloudflareAccepted===true&&out.driveState==='receiving')return out;
  fail(502,'Document staged upload receipt unverified','DOCUMENT_STAGE_UNVERIFIED');
 }
 if(action==='managed/document/stage'){
  // New independent document owner is explicitly opt-in. Legacy clients keep
  // their version-safe Drive-dependent flow until the app journal is upgraded.
  if(!allEdge(m.schoolId)||!edgeDelivery)
   fail(503,'Cloudflare document delivery is not enabled','DOCUMENT_STAGE_UNAVAILABLE');
  const d=b.document,meta=d?.data;
  if(d?.version!==1||d.schoolId!==m.schoolId||
     !/^[A-Za-z0-9_-]{1,200}$/.test(d.id||'')||
     !/^[A-Za-z0-9_-]{16,100}$/.test(d.operationId||'')||
     typeof d.expectedRecordRevision!=='string'||d.expectedRecordRevision.length>100||
     !meta||typeof meta!=='object'||Array.isArray(meta)||
     meta.schoolId!==m.schoolId||meta.documentId!==d.id||
     meta.documentRevision!==d.operationId||
     typeof meta.studentId!=='string'||!meta.studentId||
     !/^[a-f0-9]{64}$/.test(meta.contentHash||'')||
     Object.keys(meta).some(k=>/base64|localpath|password|private_key|secret/i.test(k)||
      ['fileId','fileUrl','_syncRevision','_syncOperationId'].includes(k))||
     JSON.stringify(d).length>24000)
   fail(400,'Invalid immutable document staging request');
  if(!/^[a-f0-9]{64}$/.test(b.uploadKey||'')||
     b.uploadKey!==hash(d.id+':'+d.operationId)||
     typeof b.name!=='string'||!b.name||b.name.length>200||
     !/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||'')||
     typeof b.base64!=='string'||b.base64.length>28*1024*1024||
     !/^[A-Za-z0-9+/]*={0,2}$/.test(b.base64))
   fail(400,'Invalid document file staging request');
  const bytes=Buffer.from(b.base64,'base64');
  if(!bytes.length||bytes.length>20*1024*1024||
     bytes.toString('base64')!==b.base64||
     hash(bytes)!==meta.contentHash)
   fail(400,'Document content SHA-256 mismatch');
  // No client may obtain a Cloudflare ACK for an unconfigured Drive owner.
  // Only durable per-school linkage is required for Cloudflare staging.
  // Provider health is a later server background dependency, not an ACK gate.
  const configured=await cachedRead(storageStates,m.schoolId,
    ()=>db.doc('school_storage_private/'+m.schoolId).get());
  if(!configured.exists||configured.data().ready!==true)
   fail(409,'Connect this school Drive before uploading','SCHOOL_STORAGE_NOT_CONNECTED');
  const result=await edgeDelivery.wholeFile(m.schoolId,{
   uploadKey:b.uploadKey,name:b.name,mime:b.mime,base64:b.base64,
   document:clean(d)});
  if(result?.success!==true||result.schoolId!==m.schoolId||
     result.cloudflareAccepted!==true||
     !['pending','verified'].includes(result.driveState))
   fail(502,'Durable Cloudflare document staging ACK missing','DOCUMENT_STAGE_UNVERIFIED');
  return result;
 }
 if(action==='managed/file/upload/resumable'){
  if(isTemplateUpload(b))await requireTemplateUpload(m);
  if(!['begin','status','part'].includes(b.operation)||!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey||'')||!/^[a-f0-9]{64}$/.test(b.sha256||'')||!Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||b.sizeBytes>20*1024*1024||typeof b.name!=='string'||!b.name||b.name.length>200||!/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||'')||b.mime.startsWith('application/vnd.google-apps.'))fail(400,'Invalid resumable school upload');
  const payload={action:'managed_upload_resumable',operation:b.operation,uploadKey:b.uploadKey,sha256:b.sha256,sizeBytes:b.sizeBytes,name:b.name,mime:b.mime};
  if(b.operation==='part'){
   if(!Number.isSafeInteger(b.offset)||b.offset<0||b.offset>=b.sizeBytes||typeof b.base64!=='string'||!b.base64||b.base64.length>700000||!/^[A-Za-z0-9+/]*={0,2}$/.test(b.base64)||!/^[a-f0-9]{64}$/.test(b.chunkSha256||''))fail(400,'Invalid upload chunk');
   const bytes=Buffer.from(b.base64,'base64');
   if(!bytes.length||bytes.length>512*1024||b.offset+bytes.length>b.sizeBytes||(b.offset+bytes.length<b.sizeBytes&&bytes.length%(256*1024)!==0)||createHash('sha256').update(bytes).digest('hex')!==b.chunkSha256)fail(400,'Invalid upload chunk');
   Object.assign(payload,{offset:b.offset,base64:b.base64,chunkSha256:b.chunkSha256});
  }
  const out=await signed(m,payload);
  if(out.edgeDeliveryVersion===1&&out.delivery)return out;
  if(out.uploadResumableVersion!==1||out.uploadKey!==b.uploadKey||out.sha256!==b.sha256||out.sizeBytes!==b.sizeBytes||typeof out.committed!=='boolean'||!Number.isSafeInteger(out.offset)||out.offset<0||out.offset>b.sizeBytes||out.committed&&out.offset!==b.sizeBytes||!out.committed&&out.offset===b.sizeBytes||out.committed&&!/^[A-Za-z0-9_-]{1,200}$/.test(out.fileId||''))fail(502,'Upload progress or completion is unverified','UPLOAD_ACK_UNVERIFIED');
  return {success:true,schoolId:m.schoolId,uploadResumableVersion:1,uploadKey:b.uploadKey,sha256:b.sha256,sizeBytes:b.sizeBytes,offset:out.offset,committed:out.committed,...(out.cloudflareAccepted===true&&!out.committed&&out.driveState==='receiving'?{cloudflareAccepted:true,driveState:'receiving'}:{}),...(out.committed?{fileId:out.fileId,fileUrl:'https://drive.google.com/file/d/'+out.fileId+'/view'}:{})};
 }
 if(action==='managed/file/receipt'){
  // Read-only recovery for an original photo whose Apps Script reply timed
  // out. Only the signed school owner may certify the original Drive bytes.
  if(typeof b.uploadKey!=='string'||!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey)||
    !/^[a-f0-9]{64}$/.test(b.sha256||'')||
    !Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||b.sizeBytes>512*1024||
    typeof b.name!=='string'||!b.name||b.name.length>200||
    !['image/jpeg','image/png','image/webp'].includes(b.mime))
   fail(400,'Invalid original photo receipt inquiry','PHOTO_RECEIPT_INVALID');
  const result=await signed(m,{action:'managed_upload_receipt',uploadKey:b.uploadKey,
    sha256:b.sha256,sizeBytes:b.sizeBytes,name:b.name,mime:b.mime});
  if(result?.success!==true||result.schoolId!==m.schoolId||
    result.photoReceiptVersion!==1||result.uploadKey!==b.uploadKey||
    result.sha256!==b.sha256||result.sizeBytes!==b.sizeBytes||
    result.name!==b.name||result.mime!==b.mime||
    typeof result.verified!=='boolean'||
    (result.verified===true&&!/^[A-Za-z0-9_-]{1,200}$/.test(result.fileId||''))||
    (result.verified===false&&(result.fileId!==undefined||
      result.fileUrl!==undefined||result.status!=='unknown')))
   fail(502,'Original photo Drive receipt is unverified','PHOTO_RECEIPT_UNVERIFIED');
  return {success:true,schoolId:m.schoolId,photoReceiptVersion:1,
    uploadKey:b.uploadKey,sha256:b.sha256,sizeBytes:b.sizeBytes,
    name:b.name,mime:b.mime,verified:result.verified,
    ...(result.verified===true?{fileId:result.fileId,
      fileUrl:'https://drive.google.com/file/d/'+result.fileId+'/view'}:
      {status:'unknown'})};
 }
 if(action==='managed/file/upload'){
  if(isTemplateUpload(b))await requireTemplateUpload(m);
  if(typeof b.base64!=='string'||b.base64.length>28*1024*1024||!b.base64.length||!/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||'')||typeof b.name!=='string'||b.name.length>200)fail(400,'Invalid school file');if(b.uploadKey!==undefined&&!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey))fail(400,'Invalid upload key');return signed(m,{action:'managed_upload',name:b.name,mime:b.mime,base64:b.base64,...(b.uploadKey?{uploadKey:b.uploadKey}:{})});
 }
 if(action==='managed/file/read'){if(!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||''))fail(400,'Invalid file ID');return signed(m,{action:'managed_file',fileId:b.fileId});}
 if(action==='managed/recycle'){
  if(b.operation==='list'){
   if(!COLLECTIONS.has(b.collection)||(b.after!==undefined&&typeof b.after!=='string')||(b.after||'').length>200)fail(400,'Invalid recycle inventory');
   return signed(m,{action:'managed_recycle',operation:'list',collection:b.collection,after:b.after||''});
  }
  if(!['restore','purge'].includes(b.operation)||! /^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||'')||
     !/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId||'')||typeof b.expectedRecordRevision!=='string'||b.expectedRecordRevision.length>100)fail(400,'Invalid recycle operation');
  const result=await signed(m,{action:'managed_recycle',operation:b.operation,fileId:b.fileId,operationId:b.operationId,expectedRecordRevision:b.expectedRecordRevision});
  invalidate(m.schoolId);return result;
 }
 if(action==='managed/disaster/readback'){
  if(m.schoolId!=='vs-db8afb01a3be46a983c8284714d06e5d')fail(403,'Disaster readback is isolated TEST only');
  if(!/^[a-f0-9]{64}$/.test(b.operationId||'')||!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||''))fail(400,'Invalid disaster readback');
  const result=await signed(m,{action:'managed_disaster_readback',operationId:b.operationId,fileId:b.fileId});
  const bounded=(key,max)=>Number.isSafeInteger(result[key])&&result[key]>=0&&result[key]<=max;
  if(result.readbackVersion!==1||result.operationId!==b.operationId||result.readOnly!==true||result.activeStorageChanged!==false||
     result.scope!=='completed_rehearsal_rows_and_bytes'||!['records','binaries','verified'].includes(result.phase)||
     typeof result.complete!=='boolean'||typeof result.verified!=='boolean'||
     !['recordCount','rowCount','checkedRows'].every(key=>bounded(key,1000000))||
     !['binaryCount','checkedBinaries'].every(key=>bounded(key,1000))||result.recordCount>result.rowCount||
     result.checkedRows>result.rowCount||result.checkedBinaries>result.binaryCount||
     !['startedAt','observedAt','verifiedAt'].every(key=>bounded(key,now()+300000))||result.startedAt<=0||result.observedAt<result.startedAt||
     result.verified!==result.complete||result.complete!==(result.phase==='verified')||result.complete&&(result.checkedRows!==result.rowCount||
       result.checkedBinaries!==result.binaryCount||result.verifiedAt<result.startedAt||result.verifiedAt>result.observedAt)||
     !result.complete&&result.verifiedAt!==0)fail(502,'Unverified disaster readback','SCRIPT_RESPONSE_INVALID');
  return result;
 }
 if(action==='managed/disaster'){
  if(m.schoolId!=='vs-db8afb01a3be46a983c8284714d06e5d')fail(403,'Disaster rehearsal is isolated TEST only');
  if(!['backup','rehearse'].includes(b.operation)||!/^[a-f0-9]{64}$/.test(b.operationId||'')||
     b.operation==='rehearse'&&!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||'')||b.operation==='backup'&&b.fileId!==undefined)fail(400,'Invalid disaster operation');
  return signed(m,{action:'managed_disaster',operation:b.operation,operationId:b.operationId,...(b.operation==='rehearse'?{fileId:b.fileId}:{})});
 }
 if(action==='managed/backup/snapshot')return signed(m,{action:'managed_backup_snapshot',schoolId:m.schoolId});
 if(action==='managed/backup')return signed(m,{action:'managed_backup'});
 if(action==='managed/restore'){if(!/^[A-Za-z0-9_-]{1,200}$/.test(b.fileId||''))fail(400,'Invalid backup file ID');return signed(m,{action:'managed_restore',fileId:b.fileId});}
 fail(400,'Unknown managed school operation');
 };
 handler.syncReadMetrics=()=>({hits:viewHits,misses:viewMisses,entries:readViews.size,bytes:readBytes,ttlMillis:5000});
 handler.drainAttendance=queue.drain;handler.attendanceMetrics=queue.metrics;handler.setAttendanceWake=wake=>{attendanceWake=wake;};
 const firebasePressure=createProviderPressure({now,isQuotaError:error=>error?.code==='FIREBASE_QUOTA_EXCEEDED'});
 const firebaseWork=work=>firebasePressure.run(projectId,'FIREBASE_QUOTA_EXCEEDED',async()=>{
  try{return await work();}catch(error){if(firebaseQuota(error))throw quotaError('FIREBASE_QUOTA_EXCEEDED',900000);throw error;}
 });
 const wrapped=async req=>firebaseWork(()=>handler(req));
 Object.assign(wrapped,handler);
 wrapped.drainAttendance=()=>firebaseWork(()=>queue.drain());
 return wrapped;
}
module.exports={createManagedSchools,scriptUrl,protect,unprotect,clean,COLLECTIONS};
