'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto');
const {storage,A,B}=require('./helpers/managed-storage');
function fixture(){
 const f=storage();let clock=Date.parse('2026-10-19T05:30:00Z'); // 11 IST, after window.
 f.context.Date=class extends Date {constructor(...args){super(...(args.length?args:[clock]));}};
 f.context.Utilities.formatDate=d=>new Date(+d+19800000).toISOString().slice(0,10);
 const write=(collection,id,data)=>{const r=f.call({action:'managed_records',operation:'write',collection,id,data:{...data,schoolId:A}});assert.equal(r.success,true,JSON.stringify(r));};
 const mobile=request=>f.call({action:'managed_mobile',lease:{schoolId:A,expiresAt:Date.now()+86400000},request});
 write('school_settings','school_location',{latitude:24,longitude:92,radiusMeters:200});
 write('school_settings','attendance_schedule',{enabled:true,startMinute:480,endMinute:600});
 write('school_calendar','2026-10-19',{isOpen:true});
 write('students_directory','pupil',{name:'Pupil',class:'1',rollNo:'1',dob:'2015-01-01',mobileLinkToken:'x'.repeat(48)});
 write('teachers_directory','teacher',{name:'Teacher',mobileLinkToken:'t'.repeat(48)});
 function login(role,id,token){return mobile({action:'mobile_login',projectId:A,role,personId:id,linkToken:token,dob:'2015-01-01'}).sessionToken;}
 const sessionToken=login('student','pupil','x'.repeat(48));assert.ok(sessionToken);
 const request={action:'mobile_mark_attendance',sessionToken,role:'student',personId:'pupil',linkToken:'x'.repeat(48),latitude:24,longitude:92,accuracy:3,mode:'entry',submittedAt:clock};
 const teacherRequest=()=>({...request,sessionToken:login('teacher','teacher','t'.repeat(48)),role:'teacher',personId:'teacher',linkToken:'t'.repeat(48)});
 return {...f,write,mobile,request,teacherRequest,login,setClock:at=>{clock=at;}};
}
test('Script enforces opening/closing minute, accepts delayed in-window capture, and preserves exact retry ACK',()=>{
 const f=fixture(),teacherRequest=f.teacherRequest(),capture=iso=>Date.parse('2026-10-19T'+iso+'Z');
 f.write('school_settings','teacher_attendance_schedule',{enabled:true,startMinute:480,endMinute:600});
 for(const at of [capture('02:29:59'),capture('04:30:00')]){
  const r=f.mobile({...teacherRequest,clientCapturedAt:at});assert.equal(r.success,false);
  // The signed public adapter sanitizes internal schedule errors. Prove the
  // rejected capture did not create any attendance record before valid entry.
  assert.equal(r.message,'School storage request rejected');
  assert.equal(Object.keys(f.call({action:'managed_records',collection:'attendance_records',operation:'read'}).records).length,0);
 }
 const operationId=crypto.createHash('sha256').update('entry').digest('hex');
 const r=f.mobile({...teacherRequest,operationId,clientCapturedAt:capture('02:30:00')});assert.equal(r.success,true,JSON.stringify(r));
 const stored=r.record;assert.equal(stored.entryCapturedAt,capture('02:30:00'));
 assert.equal(f.mobile({action:'mobile_refresh',sessionToken:teacherRequest.sessionToken}).attendancePolicy.recorded,true);
 // Committed receipt survives schedule changes. New submissions cannot replace it.
 f.write('school_settings','teacher_attendance_schedule',{enabled:true,startMinute:700,endMinute:800});
 assert.equal(f.mobile({...teacherRequest,operationId,clientCapturedAt:capture('02:30:00')}).success,true);
 assert.equal(f.mobile({...teacherRequest,operationId:'b'.repeat(64),clientCapturedAt:capture('02:30:00')}).success,false);
 const rows=f.call({action:'managed_records',collection:'attendance_records',operation:'read'}).records;
 assert.equal(Object.keys(rows).length,1);assert.equal(Object.values(rows)[0].entryCapturedAt,stored.entryCapturedAt);
});
test('teacher has one daily entry without student schedule; foreign school and malformed windows cannot grant attendance',()=>{
 const f=fixture(),token=f.login('teacher','teacher','t'.repeat(48));
 const request={...f.request,sessionToken:token,role:'teacher',personId:'teacher',linkToken:'t'.repeat(48)};
 assert.equal(f.mobile(request).success,true);assert.equal(f.mobile(request).success,false);
 f.write('school_settings','attendance_schedule',{enabled:true,startMinute:600,endMinute:480});
 assert.equal(f.mobile({...f.request,clientCapturedAt:Date.parse('2026-10-19T03:30:00Z')}).success,false);
 const foreign=f.call({action:'managed_mobile',lease:{schoolId:B,expiresAt:Date.now()+60000},request:f.request});assert.equal(foreign.success,false);
 const policy=f.mobile({action:'mobile_refresh',sessionToken:f.request.sessionToken}).attendancePolicy;
 assert.equal(policy.recorded,false);assert.equal(policy.schedule.startMinute,600);
});

test('school can hide check-out; unchanged schools remain compatible and old ACKs survive',()=>{
 const f=fixture(),teacherRequest=f.teacherRequest();
 f.write('school_settings','teacher_attendance_schedule',{enabled:false,checkoutEnabled:false});
 const before=f.mobile({action:'mobile_refresh',sessionToken:teacherRequest.sessionToken}).attendancePolicy;
 assert.equal(before.schedule.checkoutEnabled,false);
 const entry=f.mobile({...teacherRequest,operationId:'e'.repeat(64)});
 assert.equal(entry.success,true,JSON.stringify(entry));
 const denied=f.mobile({...teacherRequest,mode:'exit',operationId:'f'.repeat(64)});
 assert.equal(denied.success,false);
 assert.equal(denied.success,false,'School-owned server rejects disabled teacher checkout');
 // Public signed adapters intentionally sanitize school Script error details.
 const stored=f.call({action:'managed_records',collection:'attendance_records',operation:'read'}).records;
 assert.equal(Object.keys(stored).length,1);
 assert.equal(Object.values(stored)[0].checkOut,undefined);
 f.write('school_settings','teacher_attendance_schedule',{enabled:false,checkoutEnabled:true});
 assert.equal(f.mobile({...teacherRequest,mode:'exit',operationId:'f'.repeat(64)}).success,true);
 const old=f.mobile({...teacherRequest,mode:'exit',operationId:'f'.repeat(64)});
 assert.equal(old.success,true,'Same operation ID is idempotent');
});


test('enabled check-out after entry window exposes committed exit in school policy',()=>{
 const f=fixture(),teacherRequest=f.teacherRequest();
 f.write('school_settings','teacher_attendance_schedule',{enabled:true,startMinute:480,endMinute:600});
 const entry=f.mobile({...teacherRequest,operationId:'a'.repeat(64),clientCapturedAt:Date.parse('2026-10-19T02:30:00Z')});
 assert.equal(entry.success,true,JSON.stringify(entry));
 const exit=f.mobile({...teacherRequest,mode:'exit',operationId:'b'.repeat(64),clientCapturedAt:Date.parse('2026-10-19T05:30:00Z')});
 assert.equal(exit.success,true,JSON.stringify(exit));
 assert.equal(f.mobile({action:'mobile_refresh',sessionToken:teacherRequest.sessionToken}).attendancePolicy.checkedOut,true);
});


test('teacher schedule is independent from student schedule and retains checkout toggle',()=>{
 const f=fixture(),token=f.login('teacher','teacher','t'.repeat(48));
 const request={...f.request,sessionToken:token,role:'teacher',personId:'teacher',linkToken:'t'.repeat(48)};
 f.write('school_settings','teacher_attendance_schedule',{enabled:true,startMinute:480,endMinute:600,checkoutEnabled:false});
 const policy=f.mobile({action:'mobile_refresh',sessionToken:token}).attendancePolicy;
 assert.equal(policy.scheduleRole,'teacher');assert.equal(policy.schedule.checkoutEnabled,false);
 assert.equal(f.mobile(request).success,false);
 const at=Date.parse('2026-10-19T03:00:00Z');
 assert.equal(f.mobile({...request,clientCapturedAt:at}).success,true);
 assert.equal(f.mobile({...request,mode:'exit'}).success,false);
});


test('classification uses recorded entry policy and does not infer short day without exit',()=>{
 const f=fixture(),teacherRequest=f.teacherRequest();
 f.write('school_settings','teacher_attendance_schedule',{enabled:true,startMinute:480,endMinute:600,checkoutEnabled:true,lateMinute:510,minimumFullDayMinutes:240});
 const entry=f.mobile({...teacherRequest,operationId:'c'.repeat(64),clientCapturedAt:Date.parse('2026-10-19T03:00:00Z')});
 assert.equal(entry.success,true,JSON.stringify(entry));
 assert.equal(entry.record.lateArrival,true);assert.equal(entry.record.shortScanInterval,undefined);
 f.write('school_settings','teacher_attendance_schedule',{enabled:false,checkoutEnabled:true,minimumFullDayMinutes:60});
 const exit=f.mobile({...teacherRequest,mode:'exit',operationId:'d'.repeat(64),clientCapturedAt:Date.parse('2026-10-19T05:30:00Z')});
 assert.equal(exit.success,true,JSON.stringify(exit));
 assert.equal(exit.record.classificationPolicy.minimumFullDayMinutes,240);
 assert.equal(exit.record.shortScanInterval,true);
});

test('Office Staff and Other Staff authenticate from active payroll rows and use separate attendance windows',()=>{
 const f=fixture(),officeId='p-'+ '1'.repeat(64),otherId='p-'+'2'.repeat(64);
 const officeToken='o'.repeat(48),otherToken='u'.repeat(48);
 f.write('school_settings','staff_payroll_directory',{staff:[
  {id:'staff:office-1',mobileStableId:officeId,mobileLinkToken:officeToken,role:'Office staff',employeeId:'OFF-01',name:'Office User',active:true},
  {id:'staff:other-1',mobileStableId:otherId,mobileLinkToken:otherToken,role:'Driver',employeeId:'OTH-01',name:'Other User',active:true},
 ]});
 f.write('school_settings','office_staff_attendance_schedule',{enabled:true,startMinute:480,endMinute:600,checkoutEnabled:false});
 f.write('school_settings','other_staff_attendance_schedule',{enabled:true,startMinute:600,endMinute:720,checkoutEnabled:true});
 const office=f.login('office_staff',officeId,officeToken),other=f.login('other_staff',otherId,otherToken);
 assert.ok(office);assert.ok(other);
 const officePolicy=f.mobile({action:'mobile_refresh',sessionToken:office}).attendancePolicy;
 const otherPolicy=f.mobile({action:'mobile_refresh',sessionToken:other}).attendancePolicy;
 assert.equal(officePolicy.scheduleRole,'office_staff');assert.equal(officePolicy.schedule.startMinute,480);
 assert.equal(otherPolicy.scheduleRole,'other_staff');assert.equal(otherPolicy.schedule.startMinute,600);
 const request=(role,personId,linkToken,sessionToken,mode='entry')=>({...f.request,role,personId,linkToken,sessionToken,mode});
 const at=Date.parse('2026-10-19T03:00:00Z');
 assert.equal(f.mobile({...request('office_staff',officeId,officeToken,office),clientCapturedAt:at}).success,true);
 assert.equal(f.mobile({...request('office_staff',officeId,officeToken,office,'exit')}).success,false);
 assert.equal(f.mobile({...request('other_staff',otherId,otherToken,other),clientCapturedAt:at}).success,false);
 const otherAt=Date.parse('2026-10-19T04:30:00Z'); // 10:00 IST, opening minute
 assert.equal(f.mobile({...request('other_staff',otherId,otherToken,other),clientCapturedAt:otherAt}).success,true);
 const rows=f.call({action:'managed_records',collection:'attendance_records',operation:'read'}).records;
 assert.equal(Object.values(rows).filter(row=>row.role==='office_staff').length,1);
 assert.equal(Object.values(rows).filter(row=>row.role==='other_staff').length,1);
});

test('student login accepts QR plus DOB without class or roll and rejects a wrong DOB',()=>{\n const f=fixture();\n const valid=f.mobile({action:'mobile_login',projectId:A,role:'student',personId:'pupil',linkToken:'x'.repeat(48),dob:'2015-01-01'});\n assert.equal(valid.success,true,JSON.stringify(valid));\n const invalid=f.mobile({action:'mobile_login',projectId:A,role:'student',personId:'pupil',linkToken:'x'.repeat(48),dob:'2015-01-02'});\n assert.equal(invalid.success,false);\n});\n\ntest('student self capture denied; a normal teacher gets no class roster until assigned',()=>{
 const f=fixture();
 assert.equal(f.mobile(f.request).success,false);
 const teacher=f.teacherRequest();
 const result=f.mobile({action:'mobile_class_roster',sessionToken:teacher.sessionToken,classId:'1'});
 assert.equal(result.classAttendanceDenied,true);
 assert.equal(f.mobile({action:'mobile_class_roster',sessionToken:f.request.sessionToken,classId:'1'}).classAttendanceDenied,true);
});
test('proxy assignment overrides permanent teacher for the current IST date only; accepted class survives logout and expiry',()=>{
 const f=fixture(),teacher=f.teacherRequest(),day='2026-10-19';
 f.write('teachers_directory','proxy',{name:'Proxy',mobileLinkToken:'p'.repeat(48)});
 const token=f.login('teacher','proxy','p'.repeat(48));
 const proxy={...teacher,sessionToken:token,personId:'proxy',linkToken:'p'.repeat(48)};
 const capture=Date.parse(day+'T03:00:00Z');
 f.write('school_settings','attendance_class_teachers',{version:1,assignments:{'1':{personId:'teacher',documentId:'teacher'}}});
 f.write('school_settings','attendance_proxy_'+day,{version:1,day,assignments:{'1':{personId:'proxy',documentId:'proxy'}}});
 assert.equal(f.mobile({action:'mobile_class_roster',sessionToken:teacher.sessionToken,classId:'1'}).classAttendanceDenied,true);
 const result=f.mobile({action:'mobile_class_roster',sessionToken:token,classId:'1'}).classAttendance;
 assert.equal(result.kind,'proxy');assert.equal(result.roster.length,1);
 assert.equal(f.mobile({...proxy,clientCapturedAt:capture}).success,true);
 const marks=result.roster.map(p=>[p.documentId,p.personId,'present']);
 const request={action:'mobile_class_validate',sessionToken:token,classId:'1',day,rosterHash:result.rosterHash,marks,latitude:24,longitude:92,accuracy:3,clientCapturedAt:capture};
 assert.equal(f.mobile({...request,latitude:28}).classAdmissionDenied,true);
 assert.equal(f.mobile({...request,marks:[['foreign','foreign','present']]}).classAdmissionDenied,true);
 const approval=f.mobile(request).classAdmission;assert.ok(approval);
 const delivery={action:'mobile_class_commit',role:'teacher',personId:'proxy',documentId:'proxy',classAdmission:approval,submittedAt:approval.approvedAt,operationId:approval.operationId};
 assert.equal(f.mobile({...delivery,sessionToken:token}).success,false,'public mobile action cannot deliver an admission');
 f.mobile({action:'mobile_logout',sessionToken:token});
 f.setClock(Date.parse('2026-10-20T03:00:00Z'));
 assert.equal(f.mobile({action:'mobile_class_roster',sessionToken:teacher.sessionToken,classId:'1'}).classAttendance.kind,'permanent');
 const batch={action:'managed_attendance_batch',lease:{schoolId:A,expiresAt:Date.now()+86400000},operations:[{operationId:approval.operationId,request:delivery}]};
 const ack=f.call(batch);assert.equal(ack.acknowledgements[0].success,true,JSON.stringify(ack));
 const replay=f.call(batch);assert.equal(replay.acknowledgements[0].success,true,JSON.stringify(replay));
 const rows=f.call({action:'managed_records',collection:'attendance_records',operation:'read'}).records;
 const students=Object.values(rows).filter(r=>r.role==='student');
 assert.equal(students.length,1);assert.equal(students[0].attendanceStatus,'present');assert.equal(students[0].checkIn,undefined);
 assert.equal(students[0].markedByKind,'proxy');\n const summary=f.mobile({action:'mobile_attendance_summary',sessionToken:f.request.sessionToken});\n assert.equal(summary.attendanceSummaryVersion,1);\n assert.deepEqual(summary.summary,{present:1,absent:0,leave:0,total:1});
});
