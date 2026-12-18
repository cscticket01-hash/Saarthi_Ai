'use strict';
const {createHash,randomUUID}=require('node:crypto');
const {canGcRecord,scrubDomainReceipt,hydrateDomainReceipt}=require('./live-domain-delivery');
const digest=v=>createHash('sha256').update(v).digest('hex');
const FILE=/^file-[a-f0-9]{64}$/;
const OP=/^[A-Za-z0-9_-]{16,100}$/;
const REV=/^[A-Za-z0-9_-]{1,200}$/;
const fail=(status,code)=>{throw Object.assign(Error('Cloud delivery pending; original work retained.'),{status,code,publicMessage:true});};
const terminal=new Set(['DOCUMENT_OWNER_CONFLICT','SCRIPT_STUDENT_SCAN_LIMIT','SCRIPT_STUDENT_SCAN_REVIEW','DELETE_EVERYWHERE_FIREBASE_PERMISSION_DENIED','RECORD_REVISION_CONFLICT','OPERATION_ID_CONFLICT','SCRIPT_RECORD_REVISION_CONFLICT','SCRIPT_OPERATION_ID_CONFLICT','SCRIPT_DOCUMENT_REVISION_CONFLICT','SCRIPT_PERMISSION_DENIED','SCRIPT_INVALID_SYNC_OPERATION','SCRIPT_BLANK_SCHOOL_PROFILE','SCRIPT_EMPTY_PROFILE_OVERWRITE','SCRIPT_STUDENT_GENERATION_DELETED','SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED','SCRIPT_STUDENT_SLOT_CONFLICT','STUDENT_SLOT_CONFLICT','SCRIPT_WORKBOOK_IDENTITY_MISMATCH','SCRIPT_RECORD_VERIFY_FAILED']);
// The original school record and its optimized photo bytes have one
// immutable Cloudflare file owner; a stage receipt is NEVER a Drive fileId.
function validatedPhotoRecord(school,record,sha256){
 const r=record,d=r?.data;
 if(r?.version!==1||r.schoolId!==school||
    !['students_directory','teachers_directory'].includes(r.collection)||
    r.operation!=='write'||!REV.test(r.id||'')||!OP.test(r.operationId||'')||
    typeof r.expectedRecordRevision!=='string'||r.expectedRecordRevision.length>100||
    r.mediaPrefix!=='photo'||!/^[a-f0-9]{64}$/.test(r.sourceHash||'')||
    !d||typeof d!=='object'||Array.isArray(d)||d.schoolId!==school||
    d.photoSourceHash!==r.sourceHash||
    d.photoUrl!==undefined||d.photoFileId!==undefined||
    Object.keys(d).some(k=>/base64|localpath|password|private_key|secret/i.test(k))||
    JSON.stringify(r).length>190000||typeof sha256!=='string'||
    !/^[a-f0-9]{64}$/.test(sha256))fail(400,'INVALID_PHOTO_RECORD_STAGE');
 return structuredClone(r);
}
function createCloudflareDelivery({edge,now=Date.now,recordParallelism=1,payloadGcEnabled=false,atomicSmallFilesEnabled=false,diagnostics=entry=>console.info(JSON.stringify(entry))}){
 const gcEnabled=school=>typeof payloadGcEnabled==='function'?payloadGcEnabled(school)===true:payloadGcEnabled===true;
 const identity=request=>({action:request.action,collection:request.collection,id:request.id,operation:request.operation,syncProtocol:2,operationId:request.operationId,expectedRecordRevision:request.expectedRecordRevision});
 async function hydrate(school,result,readDrive){
  if(result.recordSource)return hydrateDomainReceipt(school,result,readDrive);
  if(Array.isArray(result.acknowledgements)){
   const acknowledgements=[];
   for(const ack of result.acknowledgements)acknowledgements.push(ack.recordSource?await hydrateDomainReceipt(school,ack,readDrive):ack);
   return {...result,acknowledgements};
  }
  return result;
 }
 async function scrub(school,result,request,deliver){
  let proof=result;
  if(!proof.record){
   const readback=await deliver({action:'managed_records',operation:'read',collection:request.collection,id:request.id,syncProtocol:2});
   if(readback?.success!==true||readback.schoolId!==school||readback.syncProtocol!==2||readback.pointRead!==true||!readback.records?.[request.id])fail(502,'DOMAIN_CANONICAL_UNVERIFIED');
   proof={...result,record:readback.records[request.id]};
  }
  return scrubDomainReceipt(school,proof,request);
 }
 const pending=(school,lane,id)=>({success:true,schoolId:school,edgeDeliveryVersion:1,cloudflareAccepted:true,driveState:'pending',delivery:{lane,id}});
 async function status(school,lane,id,readDrive){
  if(!(lane==='records'||FILE.test(lane))||!/^[a-f0-9]{64}$/.test(id)||FILE.test(lane)&&lane!=='file-'+id)fail(400,'INVALID_EDGE_RECEIPT');
  const row=await edge.rpc(school,lane,{command:'status',id});
  return statusFromRow(school,lane,id,row,readDrive);
 }
 async function statusFromRow(school,lane,id,row,readDrive){
  const timing=row.response?.timing;
  const measured=timing&&timing.version===1&&['deliveryMillis','observedAt'].every(k=>Number.isSafeInteger(timing[k])&&timing[k]>=0)?{deliveryTiming:{version:1,deliveryMillis:timing.deliveryMillis,observedAt:timing.observedAt,...(Number.isSafeInteger(timing.queueWaitMillis)&&timing.queueWaitMillis>=0?{queueWaitMillis:timing.queueWaitMillis}:{})}}:{};
  // Google itself acknowledged this offset (Script's resumable 308 Range).
  // Cloudflare's manifest.received is NOT Google Drive progress.
  const source=row.response?.driveProgress, total=row.manifest?.sizeBytes;
  const driveProgress=FILE.test(lane)&&Number.isSafeInteger(total)&&total>0&&
   source?.version===1&&source.totalBytes===total&&Number.isSafeInteger(source.acknowledgedBytes)&&
   source.acknowledgedBytes>=0&&source.acknowledgedBytes<total
    ?{driveProgress:{version:1,acknowledgedBytes:source.acknowledgedBytes,totalBytes:total}}:{};
  const verifiedDuration=FILE.test(lane)&&Number.isSafeInteger(timing?.totalElapsedMillis)&&
   timing.totalElapsedMillis>=0?{driveDurationMillis:timing.totalElapsedMillis}:{};
  // Only a fully successful, immutable Google ACK can say Drive verified.
  // Historical completed batch receipts may include a rejected operation;
  // never turn those into a green Drive result (or clear a client's outbox).
  if(row.state==='completed'&&row.response?.result){
   const result=row.response.result;
   // A historical malformed batch response with no acknowledgements
   // cannot satisfy the durable Drive proof contract either.
   if(result.recordWriteBatchVersion===1&&
    (!Array.isArray(result.acknowledgements)||result.acknowledgements.length===0))
    fail(502,'ACK_UNVERIFIED');
   if(Array.isArray(result.acknowledgements)&&result.acknowledgements.some(ack=>
    !ack||typeof ack.success!=='boolean'))fail(502,'ACK_UNVERIFIED');
   const rejected=Array.isArray(result.acknowledgements)
    ?result.acknowledgements.find(ack=>ack?.success!==true):null;
   if(rejected)fail(409,terminal.has(rejected.code)?rejected.code:'EDGE_DELIVERY_REVIEW_REQUIRED');
   return {...await hydrate(school,result,readDrive),cloudflareAccepted:true,driveState:'verified',...measured,...verifiedDuration};
  }
  if(row.state==='needsAttention'||row.state==='superseded'){
   const code=row.response?.failureCode||'EDGE_DELIVERY_REVIEW_REQUIRED';
   const rawStatus=row.response?.failureStatus;
   const status=terminal.has(code)&&(!Number.isInteger(rawStatus)||rawStatus>=500)?422:(rawStatus||409);
   fail(status,code);
  }
  if(row.response?.failureStatus===429)throw Object.assign(Error('Provider quota reached; staged work retained.'),{status:429,code:row.response.failureCode||'SCRIPT_QUOTA_EXCEEDED',retryAfterMs:Math.max(1000,row.due-now()),publicMessage:true});
  return {...pending(school,lane,id),...measured,...driveProgress,deliveryStatus:{state:row.state,
   ...(row.state==='retry'&&Number.isSafeInteger(row.due)?{retryAtMillis:row.due}:{}),
   ...(/^[A-Z_]{1,80}$/.test(row.response?.failureCode||'')?{failureCode:row.response.failureCode}:{})}};
 }
 async function record(school,request,readDrive){
  const identity=request.action==='managed_records_batch'?request.operations.map(op=>[op.collection,op.id,op.operationId]):[request.collection,request.id,request.operationId];
  const id=digest(JSON.stringify([school,request.action,identity]));
  const durable=await edge.rpc(school,'records',{command:'enqueue',id,request});
  // The school-bound Durable Object's committed enqueue receipt is already a
  // sufficient Cloudflare ACK. Do not waste a second network hop polling it.
  // Completed replays, retries, unexpected receipts and legacy Workers still
  // go through the signed status/Drive-proof verification owner.
  if(durable?.id===id&&durable.state==='pending'&&durable.response==null)
   return pending(school,'records',id);
  return status(school,'records',id,readDrive);
 }
 function fileIdentity(school,uploadKey){const id=digest(JSON.stringify([school,uploadKey]));return {id,lane:'file-'+id};}
 async function file(school,request){
  const {id,lane}=fileIdentity(school,request.uploadKey);
  const manifest={uploadKey:request.uploadKey,sha256:request.sha256,sizeBytes:request.sizeBytes,name:request.name,mime:request.mime};
  if(request.document!==undefined){
   const d=request.document;
   if(d?.version!==1||d.schoolId!==school||!REV.test(d.id||'')||
      !OP.test(d.operationId||'')||d.data?.schoolId!==school||
      d.data?.documentId!==d.id||d.data?.documentRevision!==d.operationId||
      d.data?.contentHash!==manifest.sha256||
      (d.expectedRevision!==undefined &&
       (typeof d.expectedRevision!=='string'||d.expectedRevision.length>100||
        d.expectedRevision.length>0&&!d.expectedRecordRevision))||
      (d.expectedUploadedAt!==undefined &&
       (!Number.isFinite(d.expectedUploadedAt)||d.expectedUploadedAt<0)))
    fail(400,'INVALID_DOCUMENT_STAGE');
   manifest.document=structuredClone(d);
  }
  if(request.record!==undefined){
   if(request.document!==undefined)fail(400,'MULTIPLE_FILE_OWNERS');
   manifest.record=validatedPhotoRecord(school,request.record,manifest.sha256);
  }
  const row=await edge.rpc(school,lane,{command:'begin',id,manifest});
  if(request.operation==='part'){
   const bytes=Buffer.from(request.base64,'base64');
   for(let pos=0;pos<bytes.length;pos+=512*1024){const chunk=bytes.subarray(pos,pos+512*1024);await edge.rpc(school,lane,{command:'part',id,offset:request.offset+pos,base64:chunk.toString('base64'),chunkSha256:digest(chunk)});}
  }
  const current=request.operation==='part'||request.operation==='status'?await edge.rpc(school,lane,{command:'status',id}):row;
  if(current.manifest.received===manifest.sizeBytes)return statusFromRow(school,lane,id,current);
  return {success:true,schoolId:school,uploadResumableVersion:1,uploadKey:manifest.uploadKey,sha256:manifest.sha256,sizeBytes:manifest.sizeBytes,offset:current.manifest.received,committed:false,cloudflareAccepted:true,driveState:'receiving'};
 }
 async function wholeFile(school,request){
  if(!request.uploadKey)fail(400,'EDGE_UPLOAD_KEY_REQUIRED');
  if(typeof request.base64!=='string'||! /^[A-Za-z0-9+/]*={0,2}$/.test(request.base64))fail(400,'INVALID_EDGE_FILE');
  const bytes=Buffer.from(request.base64,'base64');if(bytes.toString('base64')!==request.base64||!bytes.length||bytes.length>20*1024*1024)fail(400,'INVALID_EDGE_FILE');
  const m={uploadKey:request.uploadKey,sha256:digest(bytes),sizeBytes:bytes.length,name:request.name,mime:request.mime};
  // Opt-in document sidecar: immutable Cloudflare ownership includes the
  // metadata operation, not only the bytes. Never invent a Drive fileId.
  if(request.document!==undefined){
   const d=request.document,meta=d?.data;
   if(d?.version!==1||d.schoolId!==school||!REV.test(d.id||'')||
      !OP.test(d.operationId||'')||typeof d.expectedRecordRevision!=='string'||
      d.expectedRecordRevision.length>100||!meta||typeof meta!=='object'||Array.isArray(meta)||
      meta.schoolId!==school||meta.documentId!==d.id||
      meta.documentRevision!==d.operationId||meta.contentHash!==m.sha256||
      typeof meta.studentId!=='string'||!meta.studentId||
      Object.keys(meta).some(k=>/base64|localpath|password|private_key|secret/i.test(k)||
       ['fileId','fileUrl','_syncRevision','_syncOperationId'].includes(k))||
      JSON.stringify(d).length>24000||
      (d.expectedRevision!==undefined &&
       (typeof d.expectedRevision!=='string'||d.expectedRevision.length>100||
        d.expectedRevision.length>0&&!d.expectedRecordRevision))||
      (d.expectedUploadedAt!==undefined &&
       (!Number.isFinite(d.expectedUploadedAt)||d.expectedUploadedAt<0)))fail(400,'INVALID_DOCUMENT_STAGE');
   m.document=structuredClone(d);
  }
  if(request.record!==undefined){
   if(request.document!==undefined)fail(400,'MULTIPLE_FILE_OWNERS');
   m.record=validatedPhotoRecord(school,request.record,m.sha256);
  }
  const {id,lane}=fileIdentity(school,m.uploadKey);
  if(atomicSmallFilesEnabled&&bytes.length<=256*1024){
   // One verified durable Cloudflare put, then an immediate pending ACK.
   // The broker delivery owner alone can later produce a real Drive file ID.
   const row=await edge.rpc(school,lane,{command:'putSmall',id,manifest:m,base64:bytes.toString('base64')});
   if(row.id!==id||row.manifest?.sha256!==m.sha256||row.manifest?.received!==m.sizeBytes)fail(502,'EDGE_SMALL_FILE_ACK_UNVERIFIED');
   if(row.state==='completed'||row.state==='needsAttention')return status(school,lane,id);
   if(!['pending','retry','processing'].includes(row.state))fail(502,'EDGE_SMALL_FILE_ACK_UNVERIFIED');
   return pending(school,lane,id);
  }
  const row=await edge.rpc(school,lane,{command:'begin',id,manifest:m});
  if(row.state==='completed')return status(school,lane,id);
  for(let offset=row.manifest.received;offset<bytes.length;offset+=512*1024){const chunk=bytes.subarray(offset,offset+512*1024);await edge.rpc(school,lane,{command:'part',id,offset,base64:chunk.toString('base64'),chunkSha256:digest(chunk)});}
  return status(school,lane,id);
 }
 function verifiedRecord(result,school,request){
  if(result?.success!==true||result.schoolId!==school||result.syncProtocol!==2||
    typeof result.recordRevision!=='string'||!result.recordRevision||/^(live-|cf-)/.test(result.recordRevision))return false;
  const record=result.record;
  if(request?.operation==='delete'&&request.deleteEverywhereVersion===1){
   // Never let an edge receipt say "Drive verified" when Google cleaned only
   // its Sheet tombstone and Firebase still contains the original record.
   if(result.deleteEverywhereVersion!==1||result.driveDeletionComplete!==true||
      result.firebaseDeletionComplete!==true||record?._syncDeleted!==true||
      record._syncErasePlan?.complete!==true||record._syncRevision!==result.recordRevision)
    return false;
  }
  if(!record)return true;
  if(record.schoolId!==school||record._syncRevision!==undefined&&record._syncRevision!==result.recordRevision)return false;
  if(!request)return true;
  // Script may fulfil a second delete by returning the existing tombstone.
  // Its original operation ID must stay immutable. Accept only the exact
  // deleted revision the caller already named, never a live/newer occupant.
  if(request.collection==='students_directory'&&request.operation==='delete'&&
    record._syncDeleted===true&&record._syncRevision===result.recordRevision&&
    typeof request.expectedRecordRevision==='string'&&request.expectedRecordRevision.length>0&&
    request.expectedRecordRevision===result.recordRevision&&
    (record.id===undefined||record.id===request.id))return true;
  // Sheet lifecycle ACKs return saved.data, which may omit the wrapper ID.
  // The original immutable operation ID supplies that binding; a present ID
  // must still match. Never weaken foreign-school/operation/revision checks.
  return (record.id===undefined?record._syncOperationId===request.operationId:record.id===request.id)&&
    (record._syncOperationId===undefined||record._syncOperationId===request.operationId);
 }

 async function drainOne(school,lane,deliver,job){
  const claim=randomUUID();if(!await edge.rpc(school,lane,{command:'claim',id:job.id,claim,expires:now()+120000}))return {processed:0};
  const started=now(),original=JSON.parse(job.payload);
  const finish=values=>edge.rpc(school,lane,{command:'finish',id:job.id,claim,values:{...values,timing:{version:1,deliveryMillis:Math.max(0,now()-started),observedAt:now(),...(Number.isSafeInteger(job.created)&&job.created>0?{queueWaitMillis:Math.max(0,started-job.created),totalElapsedMillis:Math.max(0,now()-job.created)}:{})}}});
  let phase='deliver',partial=job.response?JSON.parse(job.response).partial||{}:{};
  try{
   let result;
   if(lane==='records'){
    if(original.action==='managed_records_batch'){
     const remaining=original.operations.filter(op=>!partial[op.operationId]);
     const reply=await deliver({...original,operations:remaining});
     phase='verify';
     if(reply.success!==true||reply.schoolId!==school||reply.syncProtocol!==2||reply.recordWriteBatchVersion!==1||!Array.isArray(reply.acknowledgements))fail(502,'ACK_UNVERIFIED');
     const seen=new Set();for(const ack of reply.acknowledgements){
      if(!remaining.some(op=>op.operationId===ack.operationId)||seen.has(ack.operationId)||typeof ack.success!=='boolean'||ack.success&&!verifiedRecord({...ack,success:true,schoolId:school,syncProtocol:2},school,remaining.find(op=>op.operationId===ack.operationId)))fail(502,'ACK_UNVERIFIED');seen.add(ack.operationId);
     }
     for(const ack of reply.acknowledgements)if(ack.success||terminal.has(ack.code))partial[ack.operationId]=ack;
     if(original.operations.some(op=>!partial[op.operationId])){
      // A partial batch is still retained at Cloudflare. Report the actual
      // allowlisted Script failure instead of replacing timeout/provider errors
      // with an indistinguishable EDGE_DELIVERY_PENDING 503.
      const refusal=reply.acknowledgements.find(ack=>!ack.success&&!terminal.has(ack.code));
      const providerStatuses={
       SCRIPT_QUOTA_EXCEEDED:429,SCRIPT_TIMEOUT:504,SCRIPT_OPERATION_FAILED:502,
       SCRIPT_TRANSPORT_ERROR:503,SCRIPT_RESPONSE_READ_FAILED:503,
       SCRIPT_SHEET_RECOVERY_REQUIRED:503,SCRIPT_STUDENT_PARENT_PENDING:503,
       SCRIPT_STORAGE_NOT_PREPARED:502,SCRIPT_MIGRATION_PENDING:503,
      };
      if(refusal&&Object.hasOwn(providerStatuses,refusal.code))fail(providerStatuses[refusal.code],refusal.code);
      fail(503,'EDGE_DELIVERY_PENDING');
     }
     // Terminal rejection is not an authoritative *batch* Drive ACK.
     // Mark the original Cloudflare operation for owner review, retaining its
     // partial successful receipts and original request for safe reconciliation.
     // Without this guard a permission/conflict refusal looked 'completed'.
     const terminalRefusal=original.operations.map(op=>partial[op.operationId]).find(ack=>ack?.success!==true);
     if(terminalRefusal)fail(409,terminal.has(terminalRefusal.code)?terminalRefusal.code:'EDGE_DELIVERY_REVIEW_REQUIRED');
     result={success:true,schoolId:school,syncProtocol:2,recordWriteBatchVersion:1,acknowledgements:original.operations.map(op=>partial[op.operationId])};
    }else {result=await deliver(original);phase='verify';if(!verifiedRecord(result,school,original))fail(502,'ACK_UNVERIFIED');}
   }else {
    if(!FILE.test(lane))fail(400,'INVALID_EDGE_RECEIPT');
    const request={action:'managed_upload_resumable',uploadKey:original.uploadKey,sha256:original.sha256,sizeBytes:original.sizeBytes,name:original.name,mime:original.mime};
    let progress=await deliver({...request,operation:'begin'});
    const valid=p=>p?.success===true&&p.schoolId===school&&p.uploadResumableVersion===1&&p.uploadKey===original.uploadKey&&p.sha256===original.sha256&&p.sizeBytes===original.sizeBytes&&Number.isSafeInteger(p.offset)&&p.offset>=0&&p.offset<=original.sizeBytes&&typeof p.committed==='boolean'&&(p.committed||p.offset<original.sizeBytes)&&(!p.committed||p.offset===original.sizeBytes&&/^[A-Za-z0-9_-]{1,200}$/.test(p.fileId||''));
    if(!valid(progress))fail(502,'UPLOAD_ACK_UNVERIFIED');
    if(!progress.committed){
     const chunk=await edge.rpc(school,lane,{command:'readPart',id:job.id,offset:progress.offset});
     const bytes=Buffer.from(chunk.base64,'base64');if(chunk.offset!==progress.offset||bytes.length!==chunk.sizeBytes||digest(bytes)!==chunk.sha256)fail(502,'EDGE_FILE_HASH_MISMATCH');
     progress=await deliver({...request,operation:'part',offset:progress.offset,base64:chunk.base64,chunkSha256:chunk.sha256});if(!valid(progress))fail(502,'UPLOAD_ACK_UNVERIFIED');
    }
    if(!progress.committed){
     // A real Google 308 Range acknowledgement is durable before reporting a
     // measured percentage. A pending final readback is never called 100%.
     await finish({state:'retry',nextAttemptAt:now()+250,
      driveProgress:{version:1,acknowledgedBytes:progress.offset,totalBytes:original.sizeBytes}});
     return {processed:0};
    }
    result={...progress,fileUrl:'https://drive.google.com/file/d/'+progress.fileId+'/view'};
    if(original.document){
     // The client can exit after Cloudflare staging. The broker alone
     // publishes the document metadata AFTER a verified Google fileId.
     // Failed metadata CAS retains the SAME original file operation for retry.
     phase='publishDocument';
     const document=original.document;
     let alreadyCommitted=null;
     if(typeof document.expectedRevision==='string' && document.expectedRevision.length>0) {
      phase='verifyOriginalDocumentOwner';
      const owned=await deliver({action:'managed_records',operation:'read',collection:'documents',id:document.id,syncProtocol:2});
      if(owned?.success!==true||owned.schoolId!==school||owned.syncProtocol!==2||owned.pointRead!==true||!owned.records||typeof owned.records!=='object')
       fail(502,'DOCUMENT_OWNER_READ_UNVERIFIED');
      const old=owned.records[document.id];
      if(old?.schoolId===school&&old.id===document.id&&old.studentId===document.data.studentId&&
         old._syncDeleted!==true&&old.documentRevision===document.operationId&&old.contentHash===original.sha256&&
         old.fileId===progress.fileId&&old._syncOperationId===document.operationId&&
         typeof old._syncRevision==='string'&&old._syncRevision.length>0&&!/^(live-|cf-)/.test(old._syncRevision)) {
        alreadyCommitted={success:true,schoolId:school,syncProtocol:2,recordRevision:old._syncRevision,record:old};
      } else if(!old||old.schoolId!==school||old.studentId!==document.data.studentId||old._syncDeleted===true||
        old.documentRevision!==document.expectedRevision||old._syncRevision!==document.expectedRecordRevision||
        (document.expectedUploadedAt!==undefined&&old.uploadedAt!==document.expectedUploadedAt))
        fail(409,'DOCUMENT_OWNER_CONFLICT');
     }
     phase='publishDocument';
     const write={action:'managed_records',collection:'documents',operation:'write',
      syncProtocol:2,id:document.id,operationId:document.operationId,
      expectedRecordRevision:document.expectedRecordRevision,
      ...(document.expectedRevision!==undefined?{expectedRevision:document.expectedRevision}:{}),
      ...(document.expectedUploadedAt!==undefined?{expectedUploadedAt:document.expectedUploadedAt}:{}),
      data:{...document.data,fileId:progress.fileId,fileUrl:result.fileUrl}};
     const ack=alreadyCommitted||await deliver(write);
     phase='verifyDocument';
     if(!verifiedRecord(ack,school,write))fail(502,'DOCUMENT_ACK_UNVERIFIED');
     let record=ack.record;
     if(!record || record.fileId!==progress.fileId||
        record._syncRevision!==ack.recordRevision){
      const read=await deliver({action:'managed_records',collection:'documents',
       operation:'read',id:document.id,syncProtocol:2});
      if(read?.success!==true||read.schoolId!==school||read.syncProtocol!==2)
       fail(502,'DOCUMENT_ACK_UNVERIFIED');
      record=read.records?.[document.id];
     }
     if(!record||record.schoolId!==school||
       record.id!==document.id||record.fileId!==progress.fileId||
       record.documentRevision!==document.operationId||
       record.contentHash!==original.sha256||
       record._syncOperationId!==document.operationId||
       record._syncRevision!==ack.recordRevision)
      fail(502,'DOCUMENT_ACK_UNVERIFIED');
     result.documentRecord={id:document.id,operationId:document.operationId,
      recordRevision:ack.recordRevision,fileId:progress.fileId,
      contentHash:original.sha256};
    }
    if(original.record){
     phase='publishPhotoRecord';
     const record=original.record;
     const write={action:'managed_records',operation:'write',syncProtocol:2,
       collection:record.collection,id:record.id,
       operationId:record.operationId,
       expectedRecordRevision:record.expectedRecordRevision,
       data:{...record.data,photoUrl:result.fileUrl,
         photoFileId:progress.fileId,photoSourceHash:record.sourceHash}};
     const ack=await deliver(write);
     phase='verifyPhotoRecord';
     if(!verifiedRecord(ack,school,write))fail(502,'PHOTO_RECORD_ACK_UNVERIFIED');
     let saved=ack.record;
     if(!saved||saved.photoFileId!==progress.fileId||
         saved._syncRevision!==ack.recordRevision){
      const read=await deliver({action:'managed_records',operation:'read',
        collection:record.collection,id:record.id,syncProtocol:2});
      if(read?.success!==true||read.schoolId!==school||read.syncProtocol!==2)
        fail(502,'PHOTO_RECORD_ACK_UNVERIFIED');
      saved=read.records?.[record.id];
     }
     if(!saved||saved.schoolId!==school||
        (saved.id!==undefined&&saved.id!==record.id)||
        saved.photoFileId!==progress.fileId||
        saved.photoSourceHash!==record.sourceHash||
        saved._syncOperationId!==record.operationId||
        saved._syncRevision!==ack.recordRevision)
      fail(502,'PHOTO_RECORD_ACK_UNVERIFIED');
     result.mediaRecord={collection:record.collection,id:record.id,
       operationId:record.operationId,recordRevision:ack.recordRevision,
       fileId:progress.fileId,sourceHash:record.sourceHash,
       fileSha256:original.sha256};
    }
   }
   phase='commit';
   let cleanup={};
   if(lane==='records'&&gcEnabled(school)){
    if(original.action==='managed_records_batch'){
     // Keep a failed/review batch intact. Never clear half of its request or
     // hide only selected partial receipts behind a purged payload marker.
     if(original.operations.every(canGcRecord)&&result.acknowledgements.every(ack=>ack.success===true)){
      const acknowledgements=[];
      for(const op of original.operations){const ack=result.acknowledgements.find(item=>item.operationId===op.operationId);acknowledgements.push(await scrub(school,{...ack,success:true,schoolId:school,syncProtocol:2},op,deliver));}
      result={...result,acknowledgements};cleanup={payloadPurged:true,identity:{action:'managed_records_batch',operations:original.operations.map(identity)}};
     }
    }else if(canGcRecord(original)){
     result=await scrub(school,result,original,deliver);cleanup={payloadPurged:true,identity:identity(original)};
    }
   }
   const stored=await finish({state:'completed',nextAttemptAt:Number.MAX_SAFE_INTEGER,result,completedAt:now(),...cleanup});return {processed:stored===true?1:0};
  }catch(error){
   // Fixed categories only: no school/person/operation IDs, payloads or errors.
   const known=new Set([...terminal,'ACK_UNVERIFIED','UPLOAD_ACK_UNVERIFIED','DOCUMENT_ACK_UNVERIFIED','DOCUMENT_OWNER_READ_UNVERIFIED','PHOTO_RECORD_ACK_UNVERIFIED','EDGE_DELIVERY_PENDING','SCRIPT_TIMEOUT','SCRIPT_TRANSPORT_ERROR','SCRIPT_RESPONSE_READ_FAILED','SCRIPT_HTTP_ERROR','SCRIPT_OPERATION_FAILED','SCRIPT_TYPE_ERROR','SCRIPT_PARSE_ERROR','SCRIPT_IDENTITY_MISMATCH','SCRIPT_SIGNED_RESPONSE_UNVERIFIED','SCRIPT_QUOTA_EXCEEDED','SCRIPT_SHEET_RECOVERY_REQUIRED','SCRIPT_STUDENT_PARENT_PENDING','SCRIPT_DELETE_EVERYWHERE_PENDING','DELETE_EVERYWHERE_FIREBASE_PERMISSION_DENIED','SCRIPT_STORAGE_NOT_PREPARED','SCRIPT_MIGRATION_PENDING','CLOUDFLARE_SYNC_UNAVAILABLE']);
   try{diagnostics({event:'edge_delivery_failure',lane:lane==='records'?'records':'file',phase,code:known.has(error.code)?error.code:'EDGE_DELIVERY_PENDING',status:Number.isInteger(error.status)&&error.status>=400&&error.status<=599?error.status:503});}catch(_){}
   const review=terminal.has(error.code)||[400,401,403,409,422].includes(error.status);
   // Cloudflare preserves the operation, including partial verified receipts.
   // Avoid hammering the same school Apps Script every five seconds during
   // lock contention, quota pressure or a repeated transient provider error.
   // Retry count lives with the durable Cloudflare receipt (not process memory).
   const prior=job.response?JSON.parse(job.response):{};
   const attempts=Number.isSafeInteger(prior.retryCount)&&prior.retryCount>=0&&prior.retryCount<=20?prior.retryCount:0;
   // An authenticated bounded delete owner deliberately yields between archive
   // batches. Continue that SAME durable operation without treating each yield
   // as another provider outage. Never accelerate unrelated 503s or quotas.
   const cleanupPending=error.status===503&&error.code==='SCRIPT_DELETE_EVERYWHERE_PENDING'&&
    lane==='records'&&original.action==='managed_records'&&original.operation==='delete'&&
    original.syncProtocol===2&&original.deleteEverywhereVersion===1;
   const priorCleanup=Number.isSafeInteger(prior.cleanupContinuationCount)&&prior.cleanupContinuationCount>=0?
    Math.min(prior.cleanupContinuationCount,32):0;
   // The old Script uses this category for both bounded progress and some
   // verification delays. Limit fast continuations durably; an unresolved
   // owner eventually returns to normal outage backoff without losing work.
   const cleanupContinuation=cleanupPending&&priorCleanup<32;
   const cleanupContinuationCount=cleanupPending?Math.min(priorCleanup+1,32):priorCleanup;
   const retryCount=cleanupContinuation?attempts:Math.min(attempts+1,10);
   const providerDelay=Number.isSafeInteger(error.retryAfterMs)&&error.retryAfterMs>0?
    Math.min(86400000,error.retryAfterMs):0;
   const floor=error.status===429?60000:5000;
   const backoff=cleanupContinuation?5000:Math.min(300000,floor*2**(retryCount-1));
   await finish({state:review?'needsAttention':'retry',
    nextAttemptAt:review?Number.MAX_SAFE_INTEGER:now()+Math.max(backoff,providerDelay),
    ...(lane!=='records'&&prior.driveProgress?.version===1&&
     prior.driveProgress.totalBytes===original.sizeBytes&&
     Number.isSafeInteger(prior.driveProgress.acknowledgedBytes)&&
     prior.driveProgress.acknowledgedBytes>=0&&
     prior.driveProgress.acknowledgedBytes<original.sizeBytes
      ?{driveProgress:prior.driveProgress}:{}),
    ...(!review?{retryCount}:{}),...(cleanupContinuationCount?{cleanupContinuationCount}:{}),partial,
    failureStatus:Number.isInteger(error.status)&&error.status>=400&&error.status<=599?error.status:503,failureCode:typeof error.code==='string'&&/^[A-Z_]{1,80}$/.test(error.code)?error.code:'EDGE_DELIVERY_PENDING'});
   return {processed:0};
  }
 }
 async function drain(school,lane,deliver){
  // Default remains serial. A school rollout can opt in to two or three
  // concurrent jobs ONLY when the existing Worker advertises its durable
  // resource scheduler; that owner excludes same-record, dependent person,
  // fee, document, delete, and other globally barred jobs from the window.
  // The broker never supplies its own unsafe concurrency classification.
  let limit=1;
  const configured=typeof recordParallelism==='function'
   ?recordParallelism(school):recordParallelism;
  if(lane==='records'&&(configured===2||configured===3)){
   const capability=await edge.rpc(school,lane,{command:'capabilities'});
   // Version-1 Workers can safely schedule two but may reject a 3-job
   // request. Never assume their existing capability implies a new limit.
   if(capability?.recordSchedulingVersion===1 &&
      (configured===2 || capability.recordMaxParallelism===3))limit=configured;
  }
  const jobs=await edge.rpc(school,lane,{command:'pending',limit});
  if(!Array.isArray(jobs)||jobs.length>limit)fail(502,'EDGE_SCHEDULER_UNVERIFIED');
  const results=await Promise.all(jobs.map(job=>drainOne(school,lane,deliver,job)));
  return {processed:results.reduce((n,r)=>n+r.processed,0)};
 }
 return {record,file,wholeFile,status,drain};
}
module.exports={createCloudflareDelivery};
