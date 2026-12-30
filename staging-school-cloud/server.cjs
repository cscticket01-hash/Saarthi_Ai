'use strict';
const {createSchoolCloud,LEGACY_SUPPORT_ACTIONS} = require('../functions/school-cloud-core');
const {randomUUID,createHash}=require('node:crypto');
const ACTIONS=new Set(['onboard','status','migration/import','drive/link','profile/initialize','school/bind','license/activate','school/heartbeat','installation/status','school/notice','setup/diagnostic',...require('../functions/managed-support').SUPPORT_ACTIONS.map(a=>a.replace('managed/','')),...LEGACY_SUPPORT_ACTIONS]);
const PROJECT = 'saarthi-ai-df12b';
const ID_LIBRARY_STAGING_PROJECT = 'saarthi-ai-staging';
const ID_LIBRARY_STAGING_BUCKET = 'saarthi-id-library-staging';
function isolatedTestSchool(env) {
  if(env.SAARTHI_ISOLATED_TEST_MODE===undefined||env.SAARTHI_ISOLATED_TEST_MODE==='false')return null;
  if(env.SAARTHI_ISOLATED_TEST_MODE!=='true'||!/^vs-[a-f0-9]{32}$/.test(env.SAARTHI_ISOLATED_TEST_SCHOOL_ID||''))throw Error('Isolated TEST school configuration required');
  return env.SAARTHI_ISOLATED_TEST_SCHOOL_ID;
}
// This optional speed canary is school-scoped. No existing school can enter
// three-way provider delivery through a malformed or broad environment flag.
function edgeRecordParallelismForSchool(env,school){
 const level=env.SAARTHI_EDGE_RECORD_PARALLELISM;
 if(level==='2')return 2; // Preserve existing bounded rollout semantics.
 if(level!=='3')return 1;
 const raw=env.SAARTHI_EDGE_RECORD_PARALLEL_SCHOOLS;
 if(typeof raw!=='string'||!raw.trim())return 1;
 const allowed=raw.split(',').map(value=>value.trim());
 return allowed.every(value=>/^vs-[a-f0-9]{32}$/.test(value))&&
   allowed.includes(school)?3:1;
}
function createHandler({handle,health,projectId=PROJECT,allowedOrigins=[],testSchoolId=null,runtimeCommit=null,adminCredentialFingerprint=null,wrappingPublicKey=null,wrappingKeyFingerprint=null,logger=entry=>console.info(JSON.stringify(entry))}) {
  if(testSchoolId!==null&&!/^vs-[a-f0-9]{32}$/.test(testSchoolId))throw Error('Invalid isolated TEST school');
  let windowStart=Date.now(), requests=0,anonymousRequests=0;
  let healthCache;
  return async (req,res) => {
    res.setHeader('Cache-Control','no-store');
    res.setHeader('X-Content-Type-Options','nosniff');
    const requestId=randomUUID();
    let action='UNKNOWN',operation;
    const send=(status,body)=>{
      if(req.url==='/school-cloud' && req.method==='POST') logger({event:'central_request',endpoint:'/school-cloud',action,status,requestId});
      res.setHeader('X-Saarthi-Request-Id',requestId);
      body={...body,requestId:body?.requestId||requestId};
      res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(body));};
    const origin=req.headers.origin;
    if(origin && !allowedOrigins.includes(origin)) return send(403,{success:false,message:'Origin is not allowed'});
    if(origin){res.setHeader('Access-Control-Allow-Origin',origin);res.setHeader('Vary','Origin');}
    if(req.method==='OPTIONS' && req.url==='/school-cloud'){
      res.setHeader('Access-Control-Allow-Methods','POST');res.setHeader('Access-Control-Allow-Headers','Authorization,Content-Type,X-Vidya-Device-Id,X-Vidya-Device-Credential');res.writeHead(204);return res.end();
    }
    if(Date.now()-windowStart>=60000){windowStart=Date.now();requests=0;anonymousRequests=0;}
    if(++requests>6000 || !req.headers.authorization&&++anonymousRequests>1200) return send(429,{success:false,message:'Retry school setup shortly'});
    if(req.method==='GET' && req.url==='/school-cloud/healthz'){
      try{
        if(!healthCache || Date.now()-healthCache.at>30000){await health();healthCache={at:Date.now()};}
        return send(200,{service:'vidya-saarthi-central-staging',projectId,architecture:'central-v2',ready:true,
          ...(testSchoolId&&/^[a-f0-9]{40}$/.test(runtimeCommit||'')?{runtimeCommit}: {}),
          ...(testSchoolId&&/^[a-f0-9]{64}$/.test(adminCredentialFingerprint||'')?{adminCredentialFingerprint}: {}),
           ...(testSchoolId&&typeof wrappingPublicKey==='string'&&/^[A-Za-z0-9+/]+={0,2}$/.test(wrappingPublicKey)&&/^[a-f0-9]{64}$/.test(wrappingKeyFingerprint||'')?{wrappingPublicKey,wrappingKeyFingerprint}: {})});
      }catch{return send(503,{service:'vidya-saarthi-central-staging',ready:false});}
    }
    if(req.method!=='POST' || req.url!=='/school-cloud') return send(405,{success:false,message:'POST required'});
    if(!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type'] || '')) return send(400,{success:false,message:'JSON request required'});
    try{
      let bytes=0;const chunks=[];
      for await(const chunk of req){bytes+=chunk.length;if(bytes>28*1024*1024 || bytes>256*1024&&!req.headers.authorization)return send(413,{success:false,message:'Request is too large'});chunks.push(chunk);}
      let body;
      try{body=JSON.parse(Buffer.concat(chunks).toString('utf8'));}catch{return send(bytes>256*1024?413:400,{success:false,message:bytes>256*1024?'Request is too large':'Invalid JSON'});}
      operation=/^(managed\/|developer\/managed\/)[a-zA-Z0-9_/-]{1,80}$/.test(body?.action||'')?body.action:undefined;
      action=ACTIONS.has(body?.action)?body.action:/^(managed\/|developer\/managed\/)/.test(body?.action||'')?'MANAGED':'UNKNOWN';
      // Native parts carry up to 512 KiB binary as <=700000 base64 bytes.
      // Keep ordinary JSON at 256 KiB and the existing full-upload cap unchanged.
      const nativePart=['managed/file/upload/resumable','managed/document/stage/resumable','managed/record/media/stage/resumable'].includes(body?.action)&&body.operation==='part';
      const globalIdUpload=['developer/managed/id-library/preflight','developer/managed/id-library/upload','developer/managed/id-library/publish','developer/managed/id-library/review-clean-pdf'].includes(body?.action);
      const bodyLimit=globalIdUpload?12*1024*1024:['managed/file/upload','managed/document/stage'].includes(body?.action)?28*1024*1024:nativePart?(body.action==='managed/record/media/stage/resumable'?900000:body.action==='managed/document/stage/resumable'?700000+32768:700000+4096):256*1024;
      if(bytes>bodyLimit||nativePart&&(typeof body.base64!=='string'||body.base64.length>700000))
        return send(413,{success:false,code:'REQUEST_TOO_LARGE',message:'Request is too large'});
      // First Windows login has no saved school ID yet. Bind its authenticated
      // session lookup to the configured TEST school; membership must still match.
      if(testSchoolId&&['managed/session','managed/device/register'].includes(body?.action)&&body.schoolId==null)
        body={...body,schoolId:testSchoolId};
      // Additional TEST fence only; the existing authenticated handler still
      // verifies membership, licence, school identity and signed storage access.
      if(testSchoolId && (body?.schoolId!==testSchoolId ||
        !(body?.action?.startsWith('managed/')||body?.action==='developer/managed/view')))
        return send(403,{success:false,code:'ISOLATED_TEST_SCOPE_REQUIRED',message:'This service accepts only its configured isolated TEST school.'});
      return send(200,await handle({method:'POST',headers:req.headers,body}));
    }catch(e){
      const code=typeof e.code==='string'&&/^[a-zA-Z0-9_/-]{1,100}$/.test(e.code)?e.code:'UNKNOWN';
      const authErrors={
        'auth/email-already-exists':'This email already has a Firebase login. No new school was created. Use another email or ask the developer to inspect its existing account mapping.',
        'auth/invalid-email':'Enter a valid school login email.',
        'auth/invalid-password':'Use a valid initial password of 12–128 characters.',
        'auth/insufficient-permission':'School creation is blocked by backend Firebase Auth permissions. The developer must grant the existing backend account permission to manage Firebase users.'
      };
      const status=code==='auth/email-already-exists'?409:[400,401,403,404,405,409,412,413,422,429,502,503,504].includes(e.status)?e.status:503;
      // Log every failure without exception text, request payloads or credentials.
      // Upstream Script failures must not masquerade as a central-service outage.
      const context=e.syncDiagnostic;
      const eligibleDiagnostic=(status===409&&['RECORD_REVISION_CONFLICT','OPERATION_ID_CONFLICT','SCHOOL_STORAGE_NOT_CONNECTED'].includes(code))||([503,504].includes(status)&&['SCRIPT_TRANSPORT_ERROR','SCRIPT_RESPONSE_READ_FAILED','SCRIPT_TIMEOUT'].includes(code));
      const diagnostic=eligibleDiagnostic
        &&context&&/^vs-[a-f0-9]{32}$/.test(context.schoolId)&&[1,2].includes(context.syncProtocol)
        ?{schoolId:context.schoolId,syncProtocol:context.syncProtocol,
          ...(typeof context.operationId==='string'&&/^[A-Za-z0-9_-]{16,100}$/.test(context.operationId)?{operationId:context.operationId}:{}),
          ...(['SCRIPT_TRANSPORT_ERROR','SCRIPT_RESPONSE_READ_FAILED','SCRIPT_TIMEOUT'].includes(code)&&
            ['request','redirect','response'].includes(context.scriptStage)&&['timeout','socket','dns','connection','other'].includes(context.transportKind)
            ?{scriptStage:context.scriptStage,transportKind:context.transportKind}:{})}:{};
      // Exact upstream failure classification without leaking service-account
      // credentials, Google error messages, school IDs or record contents.
      const grpc=e?.code;
      const failureClass=code==='UNKNOWN'&&status===503
        ? ({4:'UPSTREAM_DEADLINE',7:'UPSTREAM_PERMISSION',8:'UPSTREAM_QUOTA',
            13:'UPSTREAM_INTERNAL',14:'UPSTREAM_UNAVAILABLE',
            16:'UPSTREAM_AUTH'}[grpc]
          || ({TypeError:'RUNTIME_TYPE',RangeError:'RUNTIME_RANGE',
              SyntaxError:'RUNTIME_SYNTAX',AbortError:'UPSTREAM_ABORT'}[e?.name])
          || ''):'';
      logger({event:'central_failure',action,...(operation?{operation}:{}),status,code,requestId,
        ...(failureClass?{failureClass}:{}),...diagnostic});
      const retryAfterMs=status===429&&Number.isFinite(e.retryAfterMs)?Math.max(1000,Math.min(86400000,Math.ceil(e.retryAfterMs))):0;
      if(retryAfterMs)res.setHeader('Retry-After',String(Math.ceil(retryAfterMs/1000)));
      return send(status,{success:false,code,...diagnostic,...(retryAfterMs?{retryAfterMs}:{}),message:authErrors[code]||(e.publicMessage===true?e.message:'School cloud is unavailable. Retry the same school.')});
    }
  };
}
function managedFeatureOptions(env,testSchoolId) {
 const flag=name=>{const value=env[name];if(value===undefined||value==='false')return false;
  if(value!=='true')throw Error('Invalid managed feature configuration');
  if(!testSchoolId)throw Error('Managed feature rollout requires isolated TEST scope');return true;};
 const enrollmentFlag=env.SAARTHI_DEVICE_ENROLLMENT_ENABLED;
 if(enrollmentFlag!==undefined&&!['true','false'].includes(enrollmentFlag))throw Error('Invalid managed feature configuration');
 const deviceEnrollmentEnabled=enrollmentFlag==='true';
 const managementFlag=env.SAARTHI_DEVICE_MANAGEMENT_ENABLED;
 if(managementFlag!==undefined&&!['true','false'].includes(managementFlag))throw Error('Invalid managed feature configuration');
 const deviceManagementEnabled=managementFlag==='true';
 const deviceAccessEnforced=flag('SAARTHI_TEST_DEVICE_ACCESS_ENFORCED');
 const studentImportEnabled=flag('SAARTHI_TEST_STUDENT_IMPORT_ENABLED');
 // A 24-hour signed device lease is TEST-only until all offline/read-only
 // physical acceptance tests pass. Default remains 15 minutes.
 const dailyDeviceLease=flag('SAARTHI_TEST_DAILY_ONLINE_WINDOW');
 if(dailyDeviceLease&&!deviceAccessEnforced)
  throw Error('Daily device window requires isolated enforced PC device proof');
 if(deviceAccessEnforced&&!env.SAARTHI_TEST_DEVICE_OFFLINE_PRIVATE_KEY)throw Error('TEST offline signing key required');
 return {deviceAccessEnforced,studentImportEnabled,...(deviceEnrollmentEnabled?{deviceEnrollmentEnabled:true}:{}),...(deviceManagementEnabled?{deviceManagementEnabled:true}:{}),
  ...(deviceAccessEnforced?{deviceOfflinePrivateKey:env.SAARTHI_TEST_DEVICE_OFFLINE_PRIVATE_KEY}:{}),
  ...(dailyDeviceLease?{deviceOfflineWindowMs:86400000}:{})};
}
function fromEnvironment(env) {
  const testSchoolId=isolatedTestSchool(env);
  const staging=env.SAARTHI_ID_LIBRARY_STAGING==='true';
  const projectId=staging?ID_LIBRARY_STAGING_PROJECT:PROJECT;
  if(staging&&(testSchoolId||env.SAARTHI_TEST_FIREBASE_ADMIN_ENVELOPE||
    env.SAARTHI_GLOBAL_ID_CARD_BUCKET||
    (env.SAARTHI_GLOBAL_ID_R2_BUCKET&&env.SAARTHI_GLOBAL_ID_R2_BUCKET!==ID_LIBRARY_STAGING_BUCKET)||
    env.SAARTHI_CF_SYNC_URL))
    throw Error('ID library staging requires its dedicated project and bucket');
  if(!staging&&env.SAARTHI_GLOBAL_ID_R2_BUCKET===ID_LIBRARY_STAGING_BUCKET)
    throw Error('ID library staging bucket requires the staging project');
  const managedFeatures=managedFeatureOptions(env,testSchoolId);
  const runtimeRequire=require('node:module').createRequire(require.resolve('../oauth-broker/package.json'));
  const {initializeApp,getApps,cert}=runtimeRequire('firebase-admin/app');
  const {getAuth}=runtimeRequire('firebase-admin/auth');
  const {getFirestore}=runtimeRequire('firebase-admin/firestore');
  const {getMessaging}=runtimeRequire('firebase-admin/messaging');
  const {getStorage}=runtimeRequire('firebase-admin/storage');
  const oldCredential=JSON.parse(env.SAARTHI_FIREBASE_ADMIN_JSON || '{}');
  const {validCredential,publicWrappingKey,unwrapCredential}=require('./test-firebase-credential-envelope.cjs');
  if(!validCredential(oldCredential,projectId))throw Error('Invalid central staging credential configuration');
  if(env.SAARTHI_TEST_FIREBASE_ADMIN_ENVELOPE&&!testSchoolId)
    throw Error('Encrypted credential override requires isolated TEST school');
  const wrapping=testSchoolId?publicWrappingKey(oldCredential):null;
  const key=testSchoolId&&env.SAARTHI_TEST_FIREBASE_ADMIN_ENVELOPE
    ?unwrapCredential(oldCredential,JSON.parse(env.SAARTHI_TEST_FIREBASE_ADMIN_ENVELOPE))
    :oldCredential;
  const adminCredentialFingerprint=createHash('sha256').update(String(key.client_email||'')).digest('hex');
  if(!validCredential(key,projectId))throw Error('Invalid effective TEST Firebase credential configuration');
  const app=initializeApp({credential:cert(key),projectId},'central-render-staging');
  const auth=getAuth(app),firestoreDb=getFirestore(app);
  firestoreDb.settings({ignoreUndefinedProperties:true});
  const cfD1Url=String(env.SAARTHI_CF_D1_URL||env.SAARTHI_CF_SYNC_URL||'').trim();
  const cfD1Key=String(env.SAARTHI_CF_D1_KEY||env.SAARTHI_CF_SYNC_KEY||'').trim();
  const useCloudflareD1=env.SAARTHI_CF_D1_PRIMARY!=='false'&&cfD1Url.startsWith('https://')&&cfD1Key.length>=32;
  const db=useCloudflareD1
    ?require('../functions/cloudflare-d1-firestore').createCloudflareD1Firestore({
      url:cfD1Url,key:cfD1Key,legacyDb:firestoreDb,hydrateFromLegacy:env.SAARTHI_CF_D1_HYDRATE!=='false',
    })
    :firestoreDb;
  const clientIds=(env.SAARTHI_GOOGLE_OAUTH_CLIENT_IDS || env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID || '').split(',').filter(Boolean);
  if(!clientIds.length) throw new Error('Missing central OAuth audience configuration');
  const legacyHandle=staging?null:createSchoolCloud({auth,db,projectId,clientIds,allowNewSchools:env.SAARTHI_MANAGED_ONLY!=='true',diagnostics:entry=>console.info(JSON.stringify(entry)),verifyLegacy:async(projectId,token)=>{
    const name='legacy-proof-'+projectId;
    const legacy=getApps().find(a=>a.name===name) || initializeApp({projectId},name);
    return getAuth(legacy).verifyIdToken(String(token || '')); 
  }});
  const providerPressureJournal=env.SAARTHI_SHARED_QUOTA_ENABLED==='true'
    ?require('../functions/provider-pressure-journal').createProviderPressureJournal({db,projectId}):null;
  const cloudflareSync=require('../functions/cloudflare-sync').createCloudflareSync({providerPressureJournal,url:env.SAARTHI_CF_SYNC_URL,key:env.SAARTHI_CF_SYNC_KEY,schools:(env.SAARTHI_CF_SYNC_SCHOOLS||'').split(',').filter(Boolean)});
  // Explicit opt-in bucket in the existing Firebase project; never infer a public bucket.
  const globalIdCardBucketName=env.SAARTHI_GLOBAL_ID_CARD_BUCKET;
  if(globalIdCardBucketName && ![projectId+'.appspot.com',projectId+'.firebasestorage.app'].includes(globalIdCardBucketName))throw Error('Invalid global ID library Firebase bucket');
  const r2BucketName=env.SAARTHI_GLOBAL_ID_R2_BUCKET;
  if(r2BucketName&&globalIdCardBucketName)throw Error('Configure one Global ID Card storage provider');
  let globalIdCardBucket=globalIdCardBucketName&&!testSchoolId?getStorage(app).bucket(globalIdCardBucketName):null;
  if(r2BucketName&&!testSchoolId){
    const {SAARTHI_GLOBAL_ID_R2_ACCESS_KEY_ID:accessKeyId,SAARTHI_GLOBAL_ID_R2_SECRET_ACCESS_KEY:secretAccessKey,
      SAARTHI_GLOBAL_ID_R2_ACCOUNT_ID:accountId}=env;
    if(!accessKeyId||!secretAccessKey)throw Error('Global ID Card R2 credentials are incomplete');
    const {AwsClient}=runtimeRequire('aws4fetch');
    const client=new AwsClient({accessKeyId,secretAccessKey,service:'s3',region:'auto',retries:0});
    globalIdCardBucket=require('../functions/global-id-card-r2').createGlobalIdCardR2({
      db,accountId,bucketName:r2BucketName,request:client.fetch.bind(client),
    });
  }
  const managed=require('../functions/managed-schools').createManagedSchools({
   mobileLoginOtpConfig:env.SAARTHI_MOBILE_OTP_SECRET&&env.SAARTHI_BREVO_API_KEY&&env.SAARTHI_BREVO_LOGIN_SENDER?{
    secret:env.SAARTHI_MOBILE_OTP_SECRET,apiKey:env.SAARTHI_BREVO_API_KEY,sender:env.SAARTHI_BREVO_LOGIN_SENDER}:null,
   globalIdCardBucket,...managedFeatures,firebaseCredentialFingerprint:adminCredentialFingerprint,liveSyncSchools:require('../functions/live-sync-rollout').liveSyncSchools(env),atomicBundleTestSchools:testSchoolId&&env.SAARTHI_ATOMIC_BUNDLE_TEST_ENABLED==='true'?[testSchoolId]:[],edgeRecordParallelism:school=>edgeRecordParallelismForSchool(env,school),repairKnowledgeOptions:{enabled:env.SAARTHI_REPAIR_KNOWLEDGE_ENABLED==='true',privateKey:env.SAARTHI_REPAIR_KNOWLEDGE_PRIVATE_KEY,keyId:env.SAARTHI_REPAIR_KNOWLEDGE_KEY_ID||'repair-v1',reportSalt:env.SAARTHI_REPAIR_KNOWLEDGE_REPORT_SALT},cloudflareAllDataEnabled:env.SAARTHI_CF_ALL_DATA_ENABLED==='true',cloudflareAtomicSmallFiles:env.SAARTHI_CF_ATOMIC_SMALL_FILES==='true'&&env.SAARTHI_CF_ALL_DATA_ENABLED==='true',providerPressureJournal,googleQuotaScopes:JSON.parse(env.SAARTHI_GOOGLE_QUOTA_SCOPES||'{}'),googleOAuth:{clientId:env.SAARTHI_GOOGLE_DESKTOP_CLIENT_ID||'',clientSecret:env.SAARTHI_GOOGLE_DESKTOP_CLIENT_SECRET||''},cloudflareSync,changeFeedIdleGraceMillis:30000,auth,db,legacyDb:firestoreDb,messaging:getMessaging(app),projectId,encryptionKey:env.SAARTHI_MANAGED_STORAGE_KEY,
    ...(testSchoolId?{attendanceCollection:'attendance_test_outbox',attendanceStore:require('../functions/attendance-queue').firestoreAttendanceStore(db,{schoolId:testSchoolId,collectionName:'attendance_test_outbox'})}:{}),
    monitor:require('../functions/managed-monitor').createMonitor({credential:app.options.credential,projectId}),
    cloudflareMonitor:require('../functions/cloudflare-monitor').createCloudflareMonitor({
      accountId:env.SAARTHI_CF_ACCOUNT_ID,
      analyticsToken:env.SAARTHI_CF_ANALYTICS_TOKEN,
      workerName:env.SAARTHI_CF_WORKER_NAME,
      databaseId:env.SAARTHI_CF_D1_DATABASE_ID,
    })});
  if(env.SAARTHI_ATTENDANCE_QUEUE_ENABLED!=='false'){
    const worker=require('../functions/attendance-queue').createAttendanceWorker({drain:async()=>{await verifyTest();return managed.drainAttendance();},onError:error=>console.info(JSON.stringify({event:'attendance_retry_pending',code:Number.isInteger(error?.code)&&error.code>=0&&error.code<=16?error.code:'UNAVAILABLE'}))});
    managed.setAttendanceWake(worker.wake);
  }
  const verifyTest=async()=>{if(testSchoolId){const school=await db.doc('schools/'+testSchoolId).get();if(!school.exists||!/^TEST\b/i.test(school.data().schoolName||''))throw Object.assign(Error('Verified TEST school required'),{status:403,code:'ISOLATED_TEST_SCOPE_REQUIRED'});}};
  let complaintSweepRunning=false;
  const sweepComplaints=async()=>{
    if(complaintSweepRunning)return;complaintSweepRunning=true;
    try{await verifyTest();await require('../functions/complaint-retention').cleanupComplaints({db,...(testSchoolId?{schoolId:testSchoolId}:{})});}
    catch(_){console.info(JSON.stringify({event:'complaint_retention_retry_pending'}));}
    finally{complaintSweepRunning=false;}
  };
  const complaintTimer=setInterval(sweepComplaints,6*60*60*1000);complaintTimer.unref();
  setImmediate(sweepComplaints);
  if(useCloudflareD1&&typeof db.seedDocs==='function'){
    let d1MigrationRunning=false;
    const migrateD1=async()=>{
      if(d1MigrationRunning)return;d1MigrationRunning=true;
      try{
        const marker=await db.doc('_d1_migration/v1').get();
        if(marker.exists&&marker.data()?.complete===true){clearInterval(d1Timer);return;}
        const cols=['school_memberships','schools','platform_schools','school_entitlements','school_storage_private','managed_pc_registries','platform_licenses','platform_license_status','platform_licence_receipts','platform_school_trials','platform_device_trials','platform_school_blocks','platform_school_summaries','platform_configuration','platform_feature_controls','school_theme_state','school_admin_security','school_registration_profiles','platform_complaints','global_id_card_library','global_id_card_families','global_id_card_entitlements','global_id_card_storage','managed_notification_devices'];
        let totalSeeded=0;
        for(const col of cols){
          const snap=await firestoreDb.collection(col).get();
          const docs=snap.docs.map(d=>({path:col+'/'+d.id,data:d.data()||{}}));
          const r=await db.seedDocs(docs);
          totalSeeded+=Number(r.seeded||0);
        }
        await db.doc('_d1_migration/v1').set({complete:true,migratedAt:Date.now(),totalSeeded},{merge:true});
        db.clearCache?.();
        clearInterval(d1Timer);
        console.info(JSON.stringify({event:'d1_migration_complete',totalSeeded}));
      }catch(e){
        console.info(JSON.stringify({event:'d1_migration_waiting_firestore_quota',code:Number.isInteger(e?.code)?e.code:'UNAVAILABLE'}));
      }finally{d1MigrationRunning=false;}
    };
    const d1Timer=setInterval(migrateD1,10*60*1000);d1Timer.unref();
    setTimeout(migrateD1,5000).unref();
  }
  const handle=async req => {
    await verifyTest();
    if(/^(managed\/|developer\/managed\/)/.test(req.body?.action || ''))return managed(req);
    if(staging)throw Object.assign(Error('Legacy school operations are disabled in ID library staging'),{status:404});
    return legacyHandle(req);
  };
  return createHandler({handle,projectId,testSchoolId,runtimeCommit:env.RENDER_GIT_COMMIT,adminCredentialFingerprint,...(wrapping||{}),allowedOrigins:[...new Set([...(env.SAARTHI_SCHOOL_WEB_ORIGINS || '').split(',').filter(Boolean),'https://vidyasaarthi.pages.dev','https://vidya-saarthi-shield.vidya-saarthi-cscticket01.workers.dev','http://localhost:8787','http://127.0.0.1:8787'])],health:async()=>{
    await verifyTest();
    await db.doc('_central_staging_health/runtime').get();
    try{await auth.getUser('__saarthi_staging_health__');}catch(e){if(e.code!=='auth/user-not-found')throw e;}
  }});
}
module.exports={createHandler,fromEnvironment,isolatedTestSchool,managedFeatureOptions,edgeRecordParallelismForSchool};
