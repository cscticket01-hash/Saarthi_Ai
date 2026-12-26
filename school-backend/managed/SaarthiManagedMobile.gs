/** Managed mobile bridge. Only called AFTER central server verification and
 * the adapter's HMAC/replay verification. Legacy per-project code is untouched. */
function VS_managedMobile(request,lease,delivery) {
 const lock=LockService.getScriptLock();lock.waitLock(30000);
 try{return VS_managedMobileUnlocked(request,lease,delivery===true);}finally{lock.releaseLock();}
}
function VS_managedMobileUnlocked(request,lease,delivery) {
 const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
 if(!lease||lease.schoolId!==school||lease.expiresAt<=Date.now())throw new Error('School licence is inactive');
 function VS_project(){return school;}
 function VS_requireLicense(){if(lease.expiresAt<=Date.now())throw new Error('School licence expired');}
 const recordCache={},storeCache={},readContext={};
 function VS_store(col){return storeCache[col]||(storeCache[col]=VS_managedSheet(col,readContext));}
 function VS_records(col){if(recordCache[col])return recordCache[col];const all=VS_sheetRecords(VS_store(col)),rows=Object.create(null);Object.keys(all).forEach(id=>{if(!all[id]._syncDeleted)rows[id]=all[id];});return recordCache[col]=rows;}
 function VS_get(col,id){const item=VS_sheetItem(VS_store(col),String(id));if(!item||item.data._syncDeleted)return null;return Object.assign({},item.data,{id:String(id)});}
 function VS_query(col,field,value){const records=VS_records(col);return Object.keys(records).filter(id=>!field||records[id][field]===value).map(id=>Object.assign({},records[id],{id:id}));}
 function VS_set(col,id,data){const request={operation:'write',collection:col,id:id,data:Object.assign({},data,{schoolId:school})};if(col==='attendance_records'){request.syncProtocol=2;request.operationId=Utilities.getUuid();request.expectedRecordRevision=data._syncRevision||'';}VS_managedRecordUnlocked(request);delete recordCache[col];return Object.assign({},data,{id:id});}
 function VS_firestore(method,path){if(method!=='DELETE'||path.indexOf('mobile_sessions/')!==0)throw new Error('Unsupported mobile operation');VS_managedRecordUnlocked({operation:'delete',collection:'mobile_sessions',id:path.slice(16)});}
 function VS_touchPresence(){} // Windows presence is central and cannot be renewed by mobile.
 function VS_messagingOptions(){return null;} // No per-school Firebase project is required.
 function VS_mobileSchoolProfile(){const p=VS_get('school_config','school_profile_cache')||{};const out={};['schoolName','principalName','schoolContactNo','address','schoolAddress','schoolEmail','email','logoUrl','coverUrl','schoolCoverUrl'].forEach(k=>{if(p[k]!==undefined)out[k]=p[k];});return out;}
 function VS_queueComplaint(b,role,app,personId){const text=String(b.message||b.description||'').slice(0,3000);if(!text)throw new Error('Describe the problem');VS_set('mobile_complaints',VS_secret(),{message:text,role:role,personId:personId,createdAt:Date.now()});return {message:'Problem reported to school'};}
 function VS_mobileAsset(b,session){const profile=VS_get('school_config','school_profile_cache')||{};let url;if(b.kind==='photo')url=session.person.photoUrl;else if(b.kind==='logo')url=profile.logoUrl;else if(b.kind==='signature')url=profile.principalSignatureUrl;else if(b.kind==='seal')url=profile.sealUrl;else if(b.kind==='cover')url=profile.coverUrl||profile.schoolCoverUrl;else throw new Error('Invalid asset');const match=String(url||'').match(/\/file\/d\/([A-Za-z0-9_-]+)/);if(!match)return {available:false};const blob=VS_managedFile(match[1]).getBlob();if(blob.getBytes().length>5*1024*1024)throw new Error('Asset too large');return {available:true,base64:Utilities.base64Encode(blob.getBytes()),mime:blob.getContentType()};}
function VS_hash(s) {return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,String(s)).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');}
function VS_secret() {return Utilities.getUuid().replace(/-/g,'')+Utilities.getUuid().replace(/-/g,'');}
function VS_dob(raw){if(raw instanceof Date&&!isNaN(raw.getTime()))return Utilities.formatDate(raw,'Asia/Kolkata','yyyy-MM-dd');const s=String(raw||'').trim();const m=s.match(/^(\d{1,2})[\/\-](\d{1,2})[\/\-](\d{4})$/);if(m)return m[3]+'-'+('0'+m[2]).slice(-2)+'-'+('0'+m[1]).slice(-2);const iso=s.match(/^(\d{4})-(\d{2})-(\d{2})/);if(iso)return iso[0];return s.toLowerCase();}
function VS_day(){return Utilities.formatDate(new Date(),'Asia/Kolkata','yyyy-MM-dd');}
function VS_isOpen(day){const d=VS_get('school_calendar',day);if(d&&typeof d.isOpen==='boolean')return d.isOpen;const config=VS_get('school_settings','calendar')||{};const closed=config.closedWeekdays||[0];return closed.indexOf(new Date(day+'T12:00:00+05:30').getUTCDay())<0;}
function VS_staffCategory(role){
 if(role==='Office staff')return 'office_staff';
 if(['Other staff','Driver','Guard','Support staff','Other'].indexOf(String(role||''))>=0)return 'other_staff';
 return '';
}
function VS_staffRecord(stable,token,recordId,role){
 const directory=VS_get('school_settings','staff_payroll_directory')||{},rows=Array.isArray(directory.staff)?directory.staff:[];
 const matches=rows.filter(p=>p&&p.mobileStableId===stable&&(!recordId||p.id===recordId)&&
  p.mobileLinkToken===token&&p.active!==false&&p.deleted!==true&&p._syncDeleted!==true&&VS_staffCategory(p.role)===role);
 if(matches.length!==1)throw new Error('This staff QR is not active or its school record changed');
 return Object.assign({},matches[0],{id:matches[0].id,schoolId:school});
}
function VS_person(b){
 const type=b.role||b.type,token=String(b.linkToken||''),personId=String(b.personId||'');
 if(token.length<20||personId.length<1||personId.length>200||personId.indexOf('/')>=0)throw new Error('Invalid school QR identity');
 if(type==='office_staff'||type==='other_staff')return {person:VS_staffRecord(personId,token,null,type),role:type};
 if(type!=='student'&&type!=='teacher')throw new Error('Invalid QR role');
 const col=type==='teacher'?'teachers_directory':'students_directory';
 let p=VS_get(col,personId);if(!p||p.mobileLinkToken!==token){
  const found=VS_query(col,'mobileLinkToken',token);p=found.length===1?found[0]:null;
 }
 if(!p||p.active===false||p.inactive===true||p.deleted===true||p._syncDeleted===true||p.mobileLinkToken!==token)throw new Error('This QR does not belong to the active school');
 // Legacy document IDs still require the exact active row and token.
 if(personId!==p.id&&personId!==p.mobileStableId)throw new Error('School person identity changed; scan the new ID');
 return {person:p,role:type};
}
function VS_session(b){
 const token=String(b.sessionToken||'');if(token.length<40)throw new Error('School login required');
 const doc=VS_get('mobile_sessions',VS_hash(token));
 if(!doc||(b.action!=='mobile_refresh'&&doc.expiresAt<=Date.now()))throw new Error('School session expired');
 let person;
 if(doc.role==='office_staff'||doc.role==='other_staff'){
  person=VS_staffRecord(doc.personId,doc.linkToken,doc.documentId,doc.role);
 }else{
  const col=doc.role==='teacher'?'teachers_directory':'students_directory';
  person=VS_get(col,doc.documentId);
  if(!person||person.mobileLinkToken!==doc.linkToken){
   const found=VS_query(col,'mobileLinkToken',doc.linkToken);person=found.length===1?found[0]:null;
  }
  if(!person||person.active===false||person.inactive===true||person.deleted===true||person._syncDeleted===true||person.mobileLinkToken!==doc.linkToken||
    person.mobileStableId&&person.mobileStableId!==doc.personId)throw new Error('School record or ID card was changed; scan again');
 }
 return {doc:doc,person:person,role:doc.role,personId:person.mobileStableId||doc.personId};
}
function VS_own(col,session){
 const records=VS_query(col,'personId',session.personId).concat(VS_query(col,'studentId',session.person.id));
 const seen=Object.create(null);
 return records.filter(d=>{
  if(d.personId){if(d.personId!==session.personId)return false;}
  else{const name=String(d.studentName||d.name||'').trim().toLowerCase(),owner=String(session.person.name||'').trim().toLowerCase();
   if(!name||name!==owner)return false;
   if((d.dob||d.dateOfBirth)&&VS_dob(d.dob||d.dateOfBirth)!==VS_dob(session.person.dob||session.person.dateOfBirth))return false;}
  if(seen[d.id])return false;seen[d.id]=true;return true;
 });
}
function VS_safePerson(p){
 const allowed=['id','name','class','rollNo','dob','dateOfBirth','parentName','fatherName','parentContact','contact','mobile','phone','photoUrl',
  'studentUid','teacherId','designation','role','subject','idCardUrl','streetAddress','address','district','state','country','pinCode','pincode','bloodGroup','mobileNumber','employeeId','staffId','mobileStableId'];
 const out={};allowed.forEach(k=>{if(p[k]!==undefined)out[k]=p[k];});return out;
}
function VS_distance(a,b,c,d){const rad=x=>x*Math.PI/180;const h=Math.sin(rad(c-a)/2)**2+Math.cos(rad(a))*Math.cos(rad(c))*Math.sin(rad(d-b)/2)**2;return 6371000*2*Math.atan2(Math.sqrt(h),Math.sqrt(1-h));}
function VS_roleAttendanceSchedule(role){const ids={student:'attendance_schedule',teacher:'teacher_attendance_schedule',office_staff:'office_staff_attendance_schedule',other_staff:'other_staff_attendance_schedule'};const id=ids[role];return id?VS_get('school_settings',id):null;}
// Thresholds are opt-in. Store the policy used when the school confirms
// the entry, never recompute old records from a new policy.
function VS_attendanceClassificationConfig(config){
 const out={};if(!config)return out;
 if(Number.isInteger(config.lateMinute)&&config.lateMinute>=0&&config.lateMinute<1440)out.lateMinute=config.lateMinute;
 if(Number.isInteger(config.minimumFullDayMinutes)&&config.minimumFullDayMinutes>0&&config.minimumFullDayMinutes<1440)out.minimumFullDayMinutes=config.minimumFullDayMinutes;
 return out;
}
function VS_attendancePolicy(session){
 const loc=VS_get('school_settings','school_location')||{},day=VS_day();
 const config=VS_roleAttendanceSchedule(session.role);
 const record=VS_get('attendance_records',VS_hash(session.role+'/'+session.personId+'/'+day));
 return {role:session.role,personId:session.personId,documentId:session.person.id,
  qrHash:VS_hash(session.role+'/'+session.person.id+'/'+session.doc.linkToken),day:day,
  open:VS_isOpen(day),latitude:loc.latitude,longitude:loc.longitude,radiusMeters:loc.radiusMeters||200,
  scheduleVersion:1,scheduleRole:session.role,schedule:config?{enabled:config.enabled,startMinute:config.startMinute,endMinute:config.endMinute,checkoutEnabled:config.checkoutEnabled!==false,...VS_attendanceClassificationConfig(config)}:null,
  recorded:!!(record&&(record.checkIn||record.checkOut||record.verifiedAbsent===true)),verifiedAbsent:!!(record&&record.verifiedAbsent===true),checkedOut:!!(record&&record.checkOut)};
}
// Class-only attendance authorization is derived from the signed session and
// school_settings, never from a client-supplied teacher or class roster.
function VS_classNumber(value){
 const raw=String(value||'').trim().toUpperCase().replace(/^CLASS\s*/,'');
 const romans=['I','II','III','IV','V','VI','VII','VIII','IX','X','XI','XII'];
 if(romans.indexOf(raw)>=0)return String(romans.indexOf(raw)+1);
 return /^(?:[1-9]|1[0-2])$/.test(raw)?raw:'';
}
function VS_activeAttendancePerson(p){return !!p&&p.active!==false&&p.inactive!==true&&p.deleted!==true&&p._syncDeleted!==true&&!/^(inactive|retired|deleted)$/i.test(String(p.status||''));}
function VS_classAssignments(session,day){
 if(session.role!=='teacher'||!VS_activeAttendancePerson(session.person))return [];
 const permanent=VS_get('school_settings','attendance_class_teachers'),proxy=VS_get('school_settings','attendance_proxy_'+day);
 if(permanent&&permanent.version!==1||proxy&&(proxy.version!==1||proxy.day!==day))throw new Error('Class assignment needs school review');
 const out=[];
 for(let n=1;n<=12;n++){
  const cls=String(n),temporary=proxy&&proxy.assignments&&proxy.assignments[cls],normal=permanent&&permanent.assignments&&permanent.assignments[cls],selected=temporary||normal;
  if(selected&&selected.documentId===session.person.id&&selected.personId===session.personId)
   out.push({classId:cls,kind:temporary?'proxy':'permanent'});
 }
 return out;
}
function VS_classRoster(session,cls,day){
 const assignment=VS_classAssignments(session,day).find(a=>a.classId===cls);
 if(!assignment)return null;
 const roster=VS_query('students_directory').filter(p=>VS_activeAttendancePerson(p)&&VS_classNumber(p.class||p.studentClass)===cls)
  .map(p=>({documentId:p.id,personId:p.mobileStableId||p.id,name:String(p.name||p.studentName||p.id).slice(0,160),rollNo:String(p.rollNo||'').slice(0,40)}));
 if(roster.length>500||new Set(roster.map(p=>p.personId)).size!==roster.length||
    roster.some(p=>typeof p.documentId!=='string'||typeof p.personId!=='string'||!p.documentId||!p.personId||p.documentId.length>200||p.personId.length>200||p.documentId.indexOf('/')>=0||p.personId.indexOf('/')>=0))
  throw new Error('Class roster needs school review');
 roster.sort((a,b)=>a.documentId<b.documentId?-1:a.documentId>b.documentId?1:0);
 const rosterHash=VS_hash(JSON.stringify(roster.map(p=>[p.documentId,p.personId])));
 return {classId:cls,day:day,kind:assignment.kind,roster:roster,rosterHash:rosterHash};
}
function VS_classCaptureAllowed(session,b,day){
 if(!VS_isOpen(day))return false;
 const own=VS_get('attendance_records',VS_hash('teacher/'+session.personId+'/'+day));
 if(!own||!own.checkIn||own.checkOut||own.verifiedAbsent===true)return false;
 const loc=VS_get('school_settings','school_location')||{},lat=b.latitude,lng=b.longitude,accuracy=b.accuracy;
 const radius=Number(loc.radiusMeters||200);
 if(![lat,lng,accuracy,loc.latitude,loc.longitude].every(v=>typeof v==='number'&&Number.isFinite(v))||
  Math.abs(lat)>90||Math.abs(lng)>180||Math.abs(loc.latitude)>90||Math.abs(loc.longitude)>180||!Number.isFinite(radius)||radius<25||radius>200||
  accuracy<0||accuracy>radius||VS_distance(lat,lng,loc.latitude,loc.longitude)>radius)return false;
 const at=b.clientCapturedAt,now=Date.now();
 if(!Number.isSafeInteger(at)||at<=0||at>now+120000||Utilities.formatDate(new Date(at),'Asia/Kolkata','yyyy-MM-dd')!==day)return false;
 const schedule=VS_roleAttendanceSchedule('student');
 if(schedule&&schedule.enabled!==false){
  const time=new Date(at+19800000),minute=time.getUTCHours()*60+time.getUTCMinutes();
  if(schedule.enabled!==true||!Number.isInteger(schedule.startMinute)||!Number.isInteger(schedule.endMinute)||schedule.startMinute<0||schedule.endMinute>1440||schedule.startMinute>=schedule.endMinute||minute<schedule.startMinute||minute>=schedule.endMinute)return false;
 }
 return true;
}
function VS_classMarks(b,roster){
 if(!Array.isArray(b.marks)||b.marks.length!==roster.length||!roster.length||roster.length>500)return null;
 const byId=new Map();
 for(const mark of b.marks){
  if(!Array.isArray(mark)||mark.length!==3||typeof mark[0]!=='string'||typeof mark[1]!=='string'||['present','absent','leave'].indexOf(mark[2])<0||byId.has(mark[0]))return null;
  byId.set(mark[0],mark);
 }
 const sorted=[];
 for(const p of roster){
  const mark=byId.get(p.documentId);
  if(!mark||mark[1]!==p.personId)return null;
  sorted.push(mark);
 }
 return sorted;
}
function VS_classAdmission(session,b){
 const day=VS_day(),cls=VS_classNumber(b.classId);
 if(session.role!=='teacher'||!cls||b.day!==day||!VS_classCaptureAllowed(session,b,day))
  return {classAdmissionDenied:true};
 const info=VS_classRoster(session,cls,day);
 if(!info||b.rosterHash!==info.rosterHash)return {classAdmissionDenied:true};
 const marks=VS_classMarks(b,info.roster);
 if(!marks)return {classAdmissionDenied:true};
 // Reject conflicting prior records before any immutable class is admitted.
 // Re-check each original row at delivery to fence concurrent changes.
 const priorOp=VS_hash(JSON.stringify([school,'teacher','class:'+cls,day,'class']));
 // Existing record identity is checked again on bounded delivery; do not
 // scan all historical records at admission.
 const manifestOwner=VS_get('school_settings','attendance_class_receipt_'+priorOp);
 if(manifestOwner&&manifestOwner.actorPersonId!==session.personId)return {classAdmissionDenied:true};
 const operationId=VS_hash(JSON.stringify([school,'teacher','class:'+cls,day,'class']));
 // A committed legacy student scan must not silently become a class mark.
 const manifest=VS_get('school_settings','attendance_class_receipt_'+operationId);
 if(manifest&&manifest.submissionHash!==VS_hash(JSON.stringify(marks)))return {classAdmissionDenied:true};
 return {classAdmission:{version:1,schoolId:school,day:day,classId:cls,kind:info.kind,
  actorPersonId:session.personId,actorDocumentId:session.person.id,actorName:String(session.person.name||session.person.teacherName||session.person.id).slice(0,160),rosterHash:info.rosterHash,
  submissionHash:VS_hash(JSON.stringify(marks)),roster:info.roster,marks:marks,
  capturedAt:b.clientCapturedAt,approvedAt:Date.now(),operationId:operationId}};
}
// Only the signed broker delivery adapter can enter this path. A class is
// one durable queue operation; its existing attendance_records rows use
// deterministic per-student operation IDs and the existing CAS/backup writer.
// A durable progress receipt permits bounded retries after a partial batch.
function VS_commitClassAttendance(b){
 const a=b.classAdmission,op=b.operationId;
 if(!delivery||b.role!=='teacher'||!a||a.version!==1||a.schoolId!==school||
    a.actorPersonId!==b.personId||a.actorDocumentId!==b.documentId||
    typeof a.actorPersonId!=='string'||!a.actorPersonId||a.actorPersonId.length>200||a.actorPersonId.indexOf('/')>=0||
    typeof a.actorDocumentId!=='string'||!a.actorDocumentId||a.actorDocumentId.length>200||a.actorDocumentId.indexOf('/')>=0||
    !/^(?:[1-9]|1[0-2])$/.test(a.classId||'')||!/^(\d{4})-(\d{2})-(\d{2})$/.test(a.day||'')||
    !['proxy','permanent'].includes(a.kind)||!Number.isSafeInteger(a.approvedAt)||
    !Number.isSafeInteger(b.submittedAt)||a.approvedAt>b.submittedAt+120000||b.submittedAt-a.approvedAt>120000||
    a.operationId!==op||op!==VS_hash(JSON.stringify([school,'teacher','class:'+a.classId,a.day,'class']))||
    !Array.isArray(a.roster)||a.roster.length<1||a.roster.length>500||
    VS_hash(JSON.stringify(a.roster.map(p=>[p.documentId,p.personId])))!==a.rosterHash)
  throw new Error('Class attendance identity needs school review');
 const marks=VS_classMarks({marks:a.marks},a.roster);
 if(!marks||VS_hash(JSON.stringify(marks))!==a.submissionHash||
    !Number.isSafeInteger(a.capturedAt)||Utilities.formatDate(new Date(a.capturedAt),'Asia/Kolkata','yyyy-MM-dd')!==a.day)
  throw new Error('Class attendance identity needs school review');
 const receiptId='attendance_class_receipt_'+op,prior=VS_get('school_settings',receiptId);
 if(prior&&(prior.submissionHash!==a.submissionHash||prior.actorPersonId!==a.actorPersonId||prior.rosterHash!==a.rosterHash||
    prior.classId!==a.classId||prior.day!==a.day||!Number.isInteger(prior.completedCount)||prior.completedCount<0||prior.completedCount>marks.length))
  throw new Error('Class attendance receipt conflict; school review required');
 function persistReceipt(count){
  const receipt={schoolId:school,kind:'attendance_class_receipt',classId:a.classId,day:a.day,actorPersonId:a.actorPersonId,
   actorDocumentId:a.actorDocumentId,assignmentKind:a.kind,submissionHash:a.submissionHash,rosterHash:a.rosterHash,
   completedCount:count,totalCount:marks.length,operationId:op,approvedAt:a.approvedAt};
  const saved=VS_managedRecordUnlocked({operation:'write',collection:'school_settings',id:receiptId,data:receipt,
   syncProtocol:2,operationId:VS_hash(op+'/receipt/'+count),expectedRecordRevision:prior&&prior._syncRevision||''},readContext);
  if(!saved||saved.syncProtocol!==2||typeof saved.recordRevision!=='string'||!saved.recordRevision)
   throw new Error('Class attendance receipt verification pending');
 }
 let offset=prior?prior.completedCount:0;
 // Replay the original progress receipt through the existing verified writer.
 // A crash between the Sheet commit and backup cannot fabricate completion.
 if(prior)persistReceipt(offset);
 if(prior&&offset===marks.length)return {classComplete:true,verifiedCount:offset,submissionHash:a.submissionHash};
 // Preflight the uncommitted student generation and conflicts before a write.
 // A retired/deleted person is never recreated by an old queued class list.
 const end=Math.min(offset+20,marks.length),started=Date.now(),rows=[];
 for(let i=offset;i<end;i++){
  const p=a.roster[i],student=VS_get('students_directory',p.documentId);
  if(!VS_activeAttendancePerson(student)||(student.mobileStableId||student.id)!==p.personId)
   throw new Error('Class attendance student identity changed; school review required');
  const id=VS_hash('student/'+p.personId+'/'+a.day),previous=VS_get('attendance_records',id);
  if(previous&&(previous.classOperationId!==op||previous.classSubmissionHash!==a.submissionHash||previous.attendanceStatus!==marks[i][2]))
   throw new Error('Class attendance record conflict; school review required');
  rows.push({id:id,p:p,status:marks[i][2],index:i});
 }
 for(const item of rows){
  if(offset>(prior?prior.completedCount:0)&&Date.now()-started>20000)break;
  const p=item.p,status=item.status;
  const data={schoolId:school,personId:p.personId,documentId:p.documentId,studentId:p.documentId,role:'student',ownerRole:'student',
   name:p.name,studentClass:'Class '+a.classId,rollNo:p.rollNo,date:a.day,source:'CLASS_TEACHER',
   attendanceStatus:status,verifiedAbsent:status==='absent',markedByPersonId:a.actorPersonId,markedByDocumentId:a.actorDocumentId,
   markedByKind:a.kind,markedByName:a.actorName,classOperationId:op,classSubmissionHash:a.submissionHash,markedAt:a.capturedAt,updatedAt:a.approvedAt};
  const ack=VS_managedRecordUnlocked({operation:'write',collection:'attendance_records',id:item.id,data:data,
    syncProtocol:2,operationId:VS_hash(op+'/'+p.personId),expectedRecordRevision:''},readContext);
  if(!ack||ack.syncProtocol!==2||typeof ack.recordRevision!=='string'||!ack.recordRevision)
   throw new Error('Class attendance row verification pending');
  offset=item.index+1;
 }
 // Receipt is written only after every preceding original row has a verified
 // existing storage/backup ACK. Replaying a lost response preserves the same
 // deterministic record write; no replacement record or fake check-in.
 persistReceipt(offset);
 return {classComplete:offset===marks.length,verifiedCount:offset,submissionHash:a.submissionHash};
}

function VS_mobileAction(b){
 const action=b.action;
 if(action==='mobile_project_info')return {projectId:VS_project(),windowsAdminProtection:!!PropertiesService.getScriptProperties().getProperty('VS_FIREBASE_API_KEY'),mobileProtocol:3,mobileLoginOtpVersion:1};
 if(action==='mobile_verify_login_identity'){
  if(request.projectId!==school)throw new Error('School identity mismatch');
  const verified=VS_person(b),person=verified.person;
  const enteredDob=VS_dob(b.dob),savedDob=VS_dob(person.dob||person.dateOfBirth);
  if(!enteredDob||!savedDob||enteredDob!==savedDob)throw new Error('Date of birth is incorrect');
  VS_requireLicense();
  return {personId:person.mobileStableId||person.id,role:verified.role,name:String(person.name||person.fullName||''),
   schoolLocation:VS_get('school_settings','school_location'),
   loginEmail:String(verified.role==='student'?(person.guardianEmail||person.parentEmail||''):(person.email||''))};
 }
 if(action==='mobile_login'){
  const expected=VS_project();if(b.projectId!==expected)throw new Error('The QR Firebase project and this school backend do not match');
  const verified=VS_person(b);const p=verified.person;
  if(verified.role==='student'){
   const enteredDob=VS_dob(b.dob),savedDob=VS_dob(p.dob||p.dateOfBirth);
   if(!enteredDob||!savedDob||enteredDob!==savedDob)throw new Error('Date of birth is incorrect');
  }
  VS_requireLicense();
  const token=VS_secret();const expires=Date.now()+30*86400000;const stable=p.mobileStableId||p.id;
  VS_set('mobile_sessions',VS_hash(token),{personId:stable,documentId:p.id,role:verified.role,ownerRole:verified.role,linkToken:p.mobileLinkToken,expiresAt:expires,createdAt:Date.now()});
  VS_set('mobile_users',VS_hash(verified.role+'/'+stable),{role:verified.role,ownerRole:verified.role,personId:stable});
  return {sessionToken:token,personId:stable,role:verified.role,expiresAt:expires,person:VS_safePerson(p),messaging:VS_messagingOptions(),schoolName:VS_mobileSchoolProfile().schoolName||'School'};
 }
 if(b.projectId && b.projectId!==VS_project())throw new Error('School identity mismatch');
 // This branch is reachable only through the signed broker's durable
 // delivery adapter. The original approval, not an expired mobile session,
 // authorizes replay of the exact admitted class submission.
 if(action==='mobile_class_commit'){
  if(!delivery)throw new Error('Class attendance delivery authorization required');
  VS_requireLicense();
  return VS_commitClassAttendance(b);
 }
 const session=VS_session(b);
 if(action!=='mobile_session_verify'&&action!=='mobile_logout')VS_requireLicense();
 if(action==='mobile_refresh'){VS_requireLicense();const expires=Date.now()+30*86400000;VS_set('mobile_sessions',VS_hash(b.sessionToken),Object.assign({},session.doc,{expiresAt:expires}));return {personId:session.personId,role:session.role,expiresAt:expires,attendancePolicy:VS_attendancePolicy(session)};}
 if(action==='mobile_class_roster'){
  const cls=VS_classNumber(b.classId),info=cls&&VS_classRoster(session,cls,VS_day());
  if(!info)return {classAttendanceDenied:true};
  return {classAttendance:info};
 }
 if(action==='mobile_class_validate')return VS_classAdmission(session,b);
 if(action==='mobile_session_verify'){
  const result={personId:session.personId,role:session.role,expiresAt:session.doc.expiresAt};
  if(b.includeIdCardUid===true&&session.role==='student'&&/^p-[a-f0-9]{32,64}$/.test(session.personId)){
   const activation=VS_get('school_config','universal_uid_v1_activation');
   const assignment=VS_get('school_config','universal_uid_v1_'+session.personId);
   if(activation&&assignment&&!activation.deleted&&!assignment.deleted&&activation.schoolId===school&&assignment.schoolId===school&&
      activation.uidProtocol===1&&assignment.uidProtocol===1&&assignment.personId===session.personId&&
      assignment.sourceCollection==='students_directory'&&assignment.family==='STU'&&assignment.category==='student'&&
      typeof activation.schoolCode==='string'&&Number.isInteger(assignment.serial)&&assignment.serial>=1&&assignment.serial<=999999&&
      assignment.universalUid==='STU-'+activation.schoolCode+'-'+String(assignment.serial).padStart(6,'0'))
    result.verifiedStudentUid=assignment.universalUid;
  }
  return result;
 }
 if(action==='mobile_logout'){VS_firestore('DELETE','mobile_sessions/'+VS_hash(b.sessionToken));return {loggedOut:true};}
 if(action==='mobile_heartbeat'){VS_touchPresence(session,b.version);return {allowed:true};}
 if(action==='mobile_messaging_config')return {messaging:VS_messagingOptions()};
 if(action==='mobile_complaint')return VS_queueComplaint(b,session.role,'android',session.personId);
 if(action==='mobile_notice'){const notice=VS_get('school_notices',String(b.noticeId||''));if(!notice)throw new Error('School notice unavailable');return {notice:notice};}
 if(action==='mobile_asset')return VS_mobileAsset(b,session);
 if(action==='mobile_dashboard'){
  VS_touchPresence(session,b.version);
  const props=PropertiesService.getScriptProperties(),known=b.knownRevisions||{};
  const policy=VS_attendancePolicy(session);
  const safePerson=VS_safePerson(session.person);
  const revisions={},result={person:safePerson,attendancePolicy:policy,sessionExpiresAt:session.doc.expiresAt};
  if(session.role==='teacher')result.classAttendanceAssignments={day:VS_day(),classes:VS_classAssignments(session,VS_day())};
  const groups={school:'school_config',templates:'school_settings',notices:'school_notices',calendar:'school_calendar',documents:'documents',examinations:'exams',mobileNotices:'school_settings'};
  if(session.role==='student')Object.assign(groups,{reportCards:'exam_results',fees:'fee_ledger',payments:'fee_payments',feeStructures:'fee_settings'});
  else if(session.role==='teacher')groups.salary='teacher_salary';
  else {groups.salary='teacher_salary';delete groups.documents;delete groups.examinations;}
  const checkpoints=b.knownGroupRecordRevisions||{};
  if(b.mobileRecordDeltaVersion===1){
   if(!checkpoints||typeof checkpoints!=='object'||Array.isArray(checkpoints)||JSON.stringify(checkpoints).length>200000)throw new Error('Invalid mobile record checkpoint');
   let count=0;Object.keys(checkpoints).forEach(key=>{
    const values=checkpoints[key];
    if(!values||typeof values!=='object'||Array.isArray(values))throw new Error('Invalid mobile group checkpoint');
    if(!Object.prototype.hasOwnProperty.call(groups,key)){
     // Older mobile clients turn cached metadata lists (e.g. noticeIds)
     // into empty checkpoints. Ignore only empty hints; never read a new group.
     if(Object.keys(values).length===0)return;
     throw new Error('Invalid mobile group checkpoint');
    }
    Object.keys(values).forEach(id=>{if(++count>1000||!id||id.length>200||typeof values[id]!=='string'||!/^[a-f0-9]{64}$/.test(values[id]))throw new Error('Invalid mobile record checkpoint');});
   });
  }
  Object.keys(groups).forEach(key=>{
   const col=groups[key];if(props.getProperty('VS_SHEET_MIGRATED_'+col)!=='1')VS_managedSheet(col);
   if(key==='reportCards'&&props.getProperty('VS_SHEET_MIGRATED_exam_center_results')!=='1')VS_managedSheet('exam_center_results');
   let revision=key==='reportCards'
    ? JSON.stringify([props.getProperty('VS_RECORD_REV_exam_results')||'legacy',props.getProperty('VS_RECORD_REV_exam_center_results')||'legacy'])
    : props.getProperty('VS_RECORD_REV_'+col)||'legacy';
   if(key==='examinations'&&session.role==='student')revision=VS_hash(JSON.stringify([revision,'class-exams-v1',VS_classNumber(session.person.class)]));
   if(key==='mobileNotices'&&session.role==='teacher')revision=VS_hash(JSON.stringify([revision,result.classAttendanceAssignments.classes]));
   if(b.mobileRecordDeltaVersion===1)revision=VS_hash(JSON.stringify([revision,session.role,session.personId,safePerson]));
   revisions[key]=revision;
   // Object groups keep their original revision contract. For list groups,
   // an omitted bounded record baseline cannot prove cached membership.
   const listGroup=key!=='school'&&key!=='templates';
   if(known[key]===revision&&(!listGroup||b.mobileRecordDeltaVersion!==1||
      Object.prototype.hasOwnProperty.call(checkpoints,key)))return;
   if(key==='school')result.school=VS_mobileSchoolProfile();
   else if(key==='templates'){result.templates=VS_get('school_settings','document_templates')||{};result.calendarSettings=VS_get('school_settings','calendar')||{closedWeekdays:[0]};}
   else if(key==='notices'){
    const notices=VS_query(col).sort((a,c)=>(c.timestamp||c.createdAt||0)-(a.timestamp||a.createdAt||0)).slice(0,100).map(n=>Object.assign({},n,{_noticeRevision:n._syncRevision||VS_hash(JSON.stringify(n))}));
    const prior=b.knownNoticeRevisions&&typeof b.knownNoticeRevisions==='object'?b.knownNoticeRevisions:{};
    result.noticeIds=notices.map(n=>n.id);result.noticesDelta=true;
    result.notices=b.mobileRecordDeltaVersion===1?notices:notices.filter(n=>prior[n.id]!==n._noticeRevision);
   }
   else if(key==='feeStructures'){const normalize=value=>String(value||'').toLowerCase().replace(/[ _]/g,'').replace(/^class/,'');const assigned=normalize(session.person.class);result.feeStructures=VS_query(col).filter(row=>assigned&&normalize(row.className||row.class||String(row.id).split('__')[0])===assigned);}
   else if(key==='calendar')result.calendar=VS_query(col);
   else if(key==='examinations'){
    const classId=VS_classNumber(session.person.class);
    result.examinations=VS_query(col).filter(row=>!row.deleted&&!row._syncDeleted&&
     (session.role!=='student'||(classId&&VS_classNumber(row.studentClass||row.class)===classId)));
   }
   else if(key==='mobileNotices'){
    const classIds=session.role==='student'?[VS_classNumber(session.person.class)].filter(Boolean):
     session.role==='teacher'?VS_classAssignments(session,VS_day()).map(a=>VS_classNumber(a.classId)).filter(Boolean):[];
    result.mobileNotices=VS_query('school_settings').filter(row=>row.kind==='mobile_notice'&&row.status!=='deleted'&&
     (row.audience==='school'||(row.audience==='class'&&classIds.includes(VS_classNumber(row.classId)))))
     .sort((a,b)=>Number(b.timestamp||0)-Number(a.timestamp||0)).slice(0,100);
   }
   else if(key==='salary'){
    const ownerField=session.role==='teacher'?'teacherId':'staffId';
    const ownerId=session.role==='teacher'?(session.person.teacherId||session.person.id):session.person.id;
    result.salary=VS_query(col,ownerField,ownerId).filter(row=>row[ownerField]===ownerId);
   }
   else if(key==='documents'){
    const docs=VS_own(col,session).filter(d=>!d.deleted&&!d._syncDeleted);
    result.documents=docs.filter(d=>d.documentKind!=='idCard').map(d=>({documentId:d.id,documentName:d.documentName,mimeType:d.mimeType,sizeBytes:d.sizeBytes,documentRevision:d.documentRevision,contentHash:d.contentHash}));
    const card=docs.find(d=>d.documentKind==='idCard'&&d.ownerRole===session.role);
    result.idCardPackage=card?{documentId:card.id,documentRevision:card.documentRevision,contentHash:card.contentHash,sizeBytes:card.sizeBytes}:null;
   } else if(key==='reportCards') {
    // Both existing writers remain authoritative. A tombstone in either store
    // suppresses its duplicate; do not revive results through the other writer.
    const canonical=VS_sheetRecords(VS_store('exam_results'));
    const centre=VS_sheetRecords(VS_store('exam_center_results'));
    const rows=Object.create(null),removed=Object.create(null);
    [canonical,centre].forEach(records=>Object.keys(records).forEach(id=>{if(records[id]._syncDeleted||records[id].deleted)removed[id]=true;}));
    recordCache.exam_results={};recordCache.exam_center_results={};
    [[canonical,'exam_results'],[centre,'exam_center_results']].forEach(pair=>Object.keys(pair[0]).forEach(id=>{if(!removed[id])recordCache[pair[1]][id]=pair[0][id];}));
    ['exam_center_results','exam_results'].forEach(source=>VS_own(source,session).forEach(row=>{
     if(removed[row.id])return;
     const old=rows[row.id];
     if(!old||Number(row.timestamp||row.updatedAt||0)>=Number(old.timestamp||old.updatedAt||0))rows[row.id]=row;
    }));
    result.reportCards=Object.keys(rows).map(id=>rows[id]);
   } else result[key]=VS_own(col,session);
  });
  // Permission-filtered list deltas. IDs acknowledge removals; hashes describe
  // only visible records, never another pupil's inventory.
  if(b.mobileRecordDeltaVersion===1){
   result.mobileRecordDeltaVersion=1;result.groupRecordDeltas={};
   Object.keys(groups).forEach(key=>{
    if(!Array.isArray(result[key]))return;
    const prior=checkpoints[key]||{};
    if(typeof prior!=='object'||Array.isArray(prior))throw new Error('Invalid mobile group checkpoint');
    const rows=result[key];
    const ids=[],seen=Object.create(null),changed=[];
    rows.forEach(row=>{
     const payload=Object.assign({},row);delete payload._mobileRecordId;delete payload._mobileRecordRevision;
     const id=String(row.id||row.documentId||row.reportCardId||VS_hash(JSON.stringify(payload)));
     if(seen[id])throw new Error('Duplicate mobile record identity');seen[id]=true;ids.push(id);
     const revision=VS_hash(JSON.stringify(payload));
     if(prior[id]!==revision)changed.push(Object.assign({},payload,{_mobileRecordId:id,_mobileRecordRevision:revision}));
    });
    result[key]=changed;result.groupRecordDeltas[key]={ids:ids};
   });
   delete result.noticesDelta;delete result.noticeIds;
  }
  if(session.role==='student'){
   result.leaveRequests=VS_query('school_settings','personId',session.personId)
    .filter(row=>row.requestType==='student_leave'&&row._syncDeleted!==true)
    .sort((a,b)=>Number(b.submittedAt||0)-Number(a.submittedAt||0)).slice(0,100)
    .map(row=>({id:row.id,startDate:row.startDate,endDate:row.endDate,reason:row.reason,status:row.status,submittedAt:row.submittedAt,reviewReason:row.reviewReason||''}));
  }
  result.revisions=revisions;
  result.revision=VS_hash(JSON.stringify([revisions,session.person._syncRevision||'',safePerson]));
  if(b.knownRevision===result.revision&&!Object.keys(groups).some(key=>Object.prototype.hasOwnProperty.call(result,key)))return {unchanged:true,revision:result.revision,revisions:revisions,attendancePolicy:policy,sessionExpiresAt:session.doc.expiresAt,...(result.classAttendanceAssignments?{classAttendanceAssignments:result.classAttendanceAssignments}:{}),...(b.mobileRecordDeltaVersion===1?{mobileRecordDeltaVersion:1}:{})};

  return result;
 }
 if(action==='mobile_document'){
  const document=VS_get('documents',String(b.documentId||''));
  if(!document||document.deleted||document._syncDeleted||
   !((document.personId===session.personId)||(document.studentId===session.person.id&&(!document.ownerRole||document.ownerRole===session.role))))throw new Error('School document is not accessible');
  if(b.knownRevision===document.documentRevision)return {unchanged:true,documentRevision:document.documentRevision};
  const blob=VS_managedFile(document.fileId).getBlob(),bytes=blob.getBytes();
  if(bytes.length>20*1024*1024)throw new Error('File limit exceeded');
  return {base64:Utilities.base64Encode(bytes),mime:blob.getContentType(),documentRevision:document.documentRevision,contentHash:document.contentHash};
 }
 if(action==='mobile_leave_request'){
  if(session.role!=='student')throw new Error('Only students can submit student leave requests');
  const start=String(b.startDate||''),end=String(b.endDate||''),reason=String(b.reason||'').trim(),requestId=String(b.requestId||'');
  const validDay=value=>/^\d{4}-\d{2}-\d{2}$/.test(value)&&Utilities.formatDate(new Date(value+'T12:00:00+05:30'),'Asia/Kolkata','yyyy-MM-dd')===value;
  if(!validDay(start)||!validDay(end)||end<start||!validDay(VS_day()))throw new Error('Select a valid leave date range');
  const days=Math.round((new Date(end+'T12:00:00+05:30')-new Date(start+'T12:00:00+05:30'))/86400000)+1;
  if(reason.length<5||reason.length>500||!/^[-A-Za-z0-9_]{16,100}$/.test(requestId))throw new Error('Enter a reason and retry the leave request');
  const id='student_leave_'+VS_hash(JSON.stringify([school,session.personId,requestId]));
  const prior=VS_get('school_settings',id);
  if(prior){
   if(prior.personId!==session.personId||prior.requestId!==requestId||prior.startDate!==start||prior.endDate!==end||prior.reason!==reason)throw new Error('Leave request identity conflict');
   return {success:true,leaveRequest:prior,duplicate:true};
  }
  if(start<VS_day()||start>Utilities.formatDate(new Date(Date.now()+90*86400000),'Asia/Kolkata','yyyy-MM-dd')||days<1||days>31)throw new Error('Student leave requests must be 1–31 days and within the next 90 days');
  const existing=VS_query('school_settings','personId',session.personId).filter(row=>row.requestType==='student_leave'&&['pending','approved'].includes(row.status));
  if(existing.some(row=>row.startDate<=end&&row.endDate>=start))throw new Error('A pending or approved leave already overlaps these dates');
  const row={schoolId:school,id:id,requestType:'student_leave',role:'student',ownerRole:'student',
   personId:session.personId,documentId:session.person.id,studentId:session.person.id,
   studentName:session.person.name||'',studentClass:session.person.class||'',rollNo:session.person.rollNo||'',
   startDate:start,endDate:end,reason:reason,status:'pending',requestId:requestId,
   submittedAt:Date.now(),updatedAt:Date.now(),auditHistory:[{action:'submitted',by:'student',at:Date.now(),status:'pending'}]};
  VS_set('school_settings',id,row);
  return {success:true,leaveRequest:row,duplicate:false};
 }
 if(action==='mobile_notice_create'){
  if(session.role!=='teacher')throw new Error('Only teachers can publish mobile notices');
  const title=String(b.title||'').trim(),description=String(b.description||'').trim();
  if(title.length<3||title.length>100||description.length<5||description.length>1200)throw new Error('Notice title or message is invalid');
  const classId=VS_classNumber(b.classId),audience=String(b.audience||'');
  if(!classId||!['class','school'].includes(audience))throw new Error('Select a valid assigned class and audience');
  const assignment=VS_classRoster(session,classId,VS_day());
  if(!assignment)throw new Error('This class is not assigned to you today');
  if(audience==='school'&&assignment.kind!=='permanent')throw new Error('Proxy teachers can publish only to their assigned class');
  const clientId=String(b.clientNoticeId||'');
  if(!/^[A-Za-z0-9_-]{16,100}$/.test(clientId))throw new Error('Invalid notice request identity');
  const id='mobile_notice_'+VS_hash(JSON.stringify([VS_project(),session.personId,clientId]));
  const existing=VS_get('school_settings',id);
  if(existing){
   if(existing.createdByPersonId!==session.personId)throw new Error('Notice request identity is already in use');
   return {success:true,notice:existing,recipientPersonIds:audience==='class'?assignment.roster.map(p=>p.personId):[]};
  }
  const timestamp=Date.now();
  const notice={id:id,schoolId:VS_project(),kind:'mobile_notice',status:'published',audience:audience,
   classId:audience==='class'?classId:'',title:title,description:description,
   createdByPersonId:session.personId,createdByName:String(session.person.name||'Teacher'),
   authorRole:'teacher',assignmentKind:assignment.kind,timestamp:timestamp,createdAt:timestamp,updatedAt:timestamp};
  const operationId=VS_hash('mobile-notice-create:'+VS_project()+':'+clientId);
  const ack=VS_managedRecordUnlocked({operation:'write',collection:'school_settings',id:id,data:notice,
   syncProtocol:2,operationId:operationId,expectedRecordRevision:''},readContext);
  if(!ack||ack.syncProtocol!==2||typeof ack.recordRevision!=='string'||!ack.recordRevision)
   throw new Error('School did not return a verified notice acknowledgement');
  return {success:true,notice:notice,recipientPersonIds:audience==='class'?assignment.roster.map(p=>p.personId):[]};
 }
 if(action==='mobile_profile_update'){
  if(session.role!=='student')throw new Error('Only student profiles can update the parent mobile number');
  const phone=String(b.mobileNumber||'').replace(/\D/g,'');
  if(!/^[6-9]\d{9}$/.test(phone))throw new Error('Enter a valid 10-digit Indian mobile number');
  const current=VS_get('students_directory',session.person.id);
  if(!current||current.mobileLinkToken!==session.doc.linkToken||(current.mobileStableId||current.id)!==session.personId)
   throw new Error('Student identity changed; sign in again');
  if(String(current.parentContact||'').replace(/\D/g,'')===phone)
   return {success:true,parentContact:phone,unchanged:true};
  const next=Object.assign({},current,{parentContact:phone,updatedAt:Date.now()});
  const operationId=VS_hash(JSON.stringify([VS_project(),session.personId,'mobile_profile_update',current._syncRevision||'',phone]));
  const ack=VS_managedRecordUnlocked({
   operation:'write',collection:'students_directory',id:current.id,data:next,
   syncProtocol:2,operationId:operationId,expectedRecordRevision:current._syncRevision||''
  },readContext);
  if(!ack||ack.syncProtocol!==2||typeof ack.recordRevision!=='string'||!ack.recordRevision)
   throw new Error('School did not return a verified profile update acknowledgement');
  return {success:true,parentContact:phone,recordRevision:ack.recordRevision};
 }
 if(action==='mobile_attendance_summary'){
  const today=VS_day(),rows=VS_query('attendance_records','personId',session.personId).filter(row=>row.role===session.role);
  const byDay=Object.create(null);
  rows.forEach(row=>{
   const day=String(row.date||'');if(!/^\d{4}-\d{2}-\d{2}$/.test(day)||day>today)return;
   let status=String(row.attendanceStatus||row.status||'').toLowerCase();
   if(!['present','absent','leave'].includes(status)){
    if(row.verifiedAbsent===true)status='absent';
    else if(Number.isFinite(Number(row.checkIn))&&Number(row.checkIn)>0)status='present';
    else return;
   }
   const at=Number(row.updatedAt||row.markedAt||0);
   if(!byDay[day]||at>=byDay[day].at)byDay[day]={status,at};
  });
  const summary={present:0,absent:0,leave:0,total:0};
  Object.values(byDay).forEach(row=>summary[row.status]++);
  summary.total=summary.present+summary.absent+summary.leave;
  return {attendanceSummaryVersion:1,asOf:today,summary:summary};
 }
 if(action==='mobile_attendance_list'){
  const month=String(b.month||'');if(!/^\d{4}-\d{2}$/.test(month))throw new Error('Select a month');
  return {attendance:VS_query('attendance_records','personId',session.personId).filter(d=>d.role===session.role&&String(d.date||'').startsWith(month+'-')),calendar:VS_query('school_calendar').filter(d=>d.id.startsWith(month)),calendarSettings:VS_get('school_settings','calendar')||{closedWeekdays:[0]}};
 }
 if(action==='mobile_mark_attendance'){
  // Previously admitted signed queue work remains deliverable; new student captures do not.
  if(session.role==='student'&&!delivery)throw new Error('Student self-attendance is disabled');
  const day=b.submittedAt?Utilities.formatDate(new Date(b.submittedAt),'Asia/Kolkata','yyyy-MM-dd'):VS_day();if(!VS_isOpen(day))throw new Error('School is closed today. Attendance is disabled for everyone');
  const loc=VS_get('school_settings','school_location')||{};const lat=Number(b.latitude),lng=Number(b.longitude);
  if(!Number.isFinite(lat)||!Number.isFinite(lng)||Math.abs(lat)>90||Math.abs(lng)>180)throw new Error('Enable your device location');
  if(loc.latitude===undefined||loc.longitude===undefined)throw new Error('School location is not configured');
  const distance=VS_distance(lat,lng,Number(loc.latitude),Number(loc.longitude));const radius=Number(loc.radiusMeters||200),accuracy=Number(b.accuracy);if(radius<25||radius>200||!Number.isFinite(radius)||!Number.isFinite(accuracy)||accuracy<0||accuracy>radius)throw new Error('Accurate school location required');if(distance>radius)throw new Error('Attendance can be marked only within the school location');
  // A scan at attendance time must be the same person as the verified session.
  const qr=VS_person(b);if(qr.role!==session.role||qr.person.mobileLinkToken!==session.person.mobileLinkToken)throw new Error('Scan your own school ID card');
  const id=VS_hash(session.role+'/'+session.personId+'/'+day);
  {
   const current=VS_get('attendance_records',id)||{};const mode=b.mode==='exit'?'exit':'entry';
   if(current.verifiedAbsent===true)throw new Error('Attendance has been verified absent by the school. Contact the administrator for correction.');
   const operationField=mode==='entry'?'entryOperationId':'exitOperationId';
   if(!(b.personId===session.personId&&(b.documentId===undefined||b.documentId===session.person.id)||b.documentId===undefined&&b.personId===session.person.id))throw new Error('Attendance identity changed; scan the current school ID again');
   if(b.operationId&&current[operationField]===b.operationId)return {message:'Attendance already recorded',record:current};
   if(mode==='entry'&&(current.checkIn||current.checkOut))throw new Error('Today’s attendance is already recorded');
   // Replays return above before a changed schedule can reject a committed ACK.
   // Use original capture time for delayed queue delivery; never the delivery clock.
   if(mode==='entry'){
    const schedule=VS_roleAttendanceSchedule(session.role);
    const at=Number.isSafeInteger(b.clientCapturedAt)?b.clientCapturedAt:(b.submittedAt||Date.now());
    const submitted=b.submittedAt||Date.now();
    if(at<=0||at>submitted+120000||Utilities.formatDate(new Date(at),'Asia/Kolkata','yyyy-MM-dd')!==day)throw new Error('Attendance capture date needs school review');
    if(schedule&&schedule.enabled!==false){
     const d=new Date(at+19800000),minute=d.getUTCHours()*60+d.getUTCMinutes();
     if(schedule.enabled!==true||!Number.isInteger(schedule.startMinute)||!Number.isInteger(schedule.endMinute)||schedule.startMinute<0||schedule.endMinute>1440||schedule.startMinute>=schedule.endMinute||minute<schedule.startMinute||minute>=schedule.endMinute)throw new Error((session.role==='student'?'Student':session.role==='teacher'?'Teacher':session.role==='office_staff'?'Office Staff':'Other Staff')+' attendance is outside the school schedule');
    }
   }
   if(mode==='exit'){
    const settings=VS_roleAttendanceSchedule(session.role);
    if(settings&&settings.checkoutEnabled===false)throw new Error((session.role==='student'?'Student':session.role==='teacher'?'Teacher':session.role==='office_staff'?'Office Staff':'Other Staff')+' check-out is disabled by this school');
   }
   if(mode==='exit'&&!current.checkIn)throw new Error('Check in before checking out');
   if(mode==='exit'&&current.checkOut)throw new Error('Today’s check-out is already recorded');
   const doc=Object.assign({},current,{personId:session.personId,documentId:session.person.id,role:session.role,ownerRole:session.role,name:session.person.name||'',studentClass:session.person.class||'',section:session.person.section||'',rollNo:session.person.rollNo||'',employeeId:session.person.employeeId||'',designation:session.person.designation||'',staffCategory:session.role==='office_staff'?'Office staff':session.role==='other_staff'?'Other staff':'',displayId:(session.role==='student'?session.person.studentUid:session.role==='teacher'?session.person.teacherId:session.person.employeeId)||session.person.id,date:day,source:'ANDROID_QR',updatedAt:Date.now()});delete doc.id;
   // Client capture is explicitly device-reported metadata, never a licence/session clock.
   if(Number.isSafeInteger(b.clientCapturedAt)&&b.clientCapturedAt>0&&b.clientCapturedAt<=Date.now()+120000){
    doc[mode==='entry'?'entryCapturedAt':'exitCapturedAt']=b.clientCapturedAt;
    doc.captureTimeSource='DEVICE_REPORTED';
   }
   doc[mode==='entry'?'checkIn':'checkOut']=b.submittedAt||Date.now();
   if(mode==='entry'){
    const applied=VS_attendanceClassificationConfig(VS_roleAttendanceSchedule(session.role));
    doc.classificationPolicy=applied;
    if(Number.isInteger(applied.lateMinute)&&Number.isSafeInteger(doc.entryCapturedAt)&&
      Utilities.formatDate(new Date(doc.entryCapturedAt),'Asia/Kolkata','yyyy-MM-dd')===day){
      const d=new Date(doc.entryCapturedAt+19800000),minute=d.getUTCHours()*60+d.getUTCMinutes();
      doc.lateArrival=minute>=applied.lateMinute;
    }
   }else{
    const applied=doc.classificationPolicy||{},start=doc.entryCapturedAt,end=doc.exitCapturedAt;
    if(Number.isInteger(applied.minimumFullDayMinutes)&&Number.isSafeInteger(start)&&Number.isSafeInteger(end)&&
      end>=start&&end-start<86400000&&
      Utilities.formatDate(new Date(start),'Asia/Kolkata','yyyy-MM-dd')===day&&
      Utilities.formatDate(new Date(end),'Asia/Kolkata','yyyy-MM-dd')===day){
      doc.shortScanInterval=(end-start)<applied.minimumFullDayMinutes*60000;
    }
   }
   if(b.operationId)doc[operationField]=b.operationId;VS_set('attendance_records',id,doc);
   return {message:mode==='entry'?'Check-in recorded':'Check-out recorded',record:doc};
  }
 }
 throw new Error('Unknown school mobile action');
}

return Object.assign({projectId:school},VS_mobileAction(Object.assign({},request,{projectId:school})));
}
function VS_managedSummary(){
 const root=VS_managedRoot();let bytes=0,files=0,folders=0,partial=false;const until=Date.now()+15000;
 function visit(folder){if(++folders>1000||Date.now()>until){partial=true;return;}const it=folder.getFiles();while(it.hasNext()){if(++files>10000||Date.now()>until){partial=true;return;}bytes+=it.next().getSize();}const children=folder.getFolders();while(children.hasNext()){if(Date.now()>until){partial=true;return;}visit(children.next());}}
 visit(root);return {studentCount:Object.keys(VS_managedRecord({collection:'students_directory',operation:'read'}).records).length,driveBytes:bytes,partial:partial};
}
