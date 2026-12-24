/** Managed Windows storage adapter. Deploy as the SCHOOL account, not developer.
 * No Firebase project/key/password required. Run VS_setupManagedSchool once.
 * Existing legacy sheets/files remain untouched; do not rebind existing roots.
 */
// Operator configuration: set only for a NEW school deployment.
// Existing deployments keep their stored School ID, root and secret.
const VS_SETUP_SCHOOL_ID = '';
const VS_SETUP_CREATE_NEW_STORAGE = false;
const VS_MANAGED_CENTRAL_DEFAULT = 'https://saarthi-oauth-staging.onrender.com/school-cloud';
// Cleared at every signed request / top-level record batch. Never persisted.
let VS_BACKUP_READ_CACHE = null;

/** Select this no-argument function in the Apps Script editor and Run once.
 * Returns no connection secret. Windows pairs using only the deployed /exec URL.
 */
function VS_prepareSchoolStorage() {
  const p = PropertiesService.getScriptProperties();
  const existing = p.getProperty('VS_MANAGED_SCHOOL_ID');
  const propertySchool = p.getProperty('VS_SETUP_SCHOOL_ID');
  const configured = (propertySchool == null ? VS_SETUP_SCHOOL_ID : propertySchool).trim();
  const schoolId = configured || existing;
  if (!schoolId) throw new Error('Set VS_SETUP_SCHOOL_ID to the School ID from the developer website');
  if (existing && configured && existing !== configured) throw new Error('School rebinding is blocked');
  if (existing && !p.getProperty('VS_MANAGED_ROOT_ID')) throw new Error('Existing school root is missing; developer recovery required');
  const storageConsent = p.getProperty('VS_SETUP_CREATE_NEW_STORAGE');
  if (storageConsent != null && !['true','false'].includes(storageConsent)) throw new Error('Invalid new-storage consent');
  VS_setupManagedSchool(schoolId, {startEmpty: !existing && (storageConsent == null ? VS_SETUP_CREATE_NEW_STORAGE === true : storageConsent === 'true')});
  VS_managedRoot();
  return {success: true, schoolId: schoolId, storageReady: true};
}

function VS_setupManagedSchool(schoolId, options) {
  options = options || {};
  if (!/^vs-[a-f0-9]{32}$/.test(schoolId)) throw new Error('Use School ID from developer website');
  const p = PropertiesService.getScriptProperties(), old = p.getProperty('VS_MANAGED_SCHOOL_ID');
  if (old && old !== schoolId) throw new Error('School rebinding is blocked');
  let rootId = p.getProperty('VS_MANAGED_ROOT_ID');
  if (!rootId) {
    if (options.rootFolderId) {
      const root = DriveApp.getFolderById(options.rootFolderId);
      if (root.getDescription() !== 'VIDYA_MANAGED_SCHOOL:' + schoolId) throw new Error('Existing root must already be verified for this school; no automatic migration');
      rootId = root.getId();
    } else {
      if (options.startEmpty !== true) throw new Error('Use startEmpty:true only for a NEW storage connection. Existing data migration requires review.');
      const root = DriveApp.createFolder('Vidya Saarthi ' + schoolId);
      root.setDescription('VIDYA_MANAGED_SCHOOL:' + schoolId); rootId = root.getId();
    }
  }
  p.setProperty('VS_MANAGED_SCHOOL_ID', schoolId); p.setProperty('VS_MANAGED_ROOT_ID', rootId);
  let secret = p.getProperty('VS_MANAGED_SECRET');
  if (!secret) { secret = Utilities.getUuid().replace(/-/g,'') + Utilities.getUuid().replace(/-/g,''); p.setProperty('VS_MANAGED_SECRET', secret); }
  return {schoolId: schoolId, rootFolderId: rootId, connectionSecret: secret};
}
function VS_managedRoot() {
  const p = PropertiesService.getScriptProperties(), school = p.getProperty('VS_MANAGED_SCHOOL_ID');
  const root = DriveApp.getFolderById(p.getProperty('VS_MANAGED_ROOT_ID'));
  if (!school || root.getDescription() !== 'VIDYA_MANAGED_SCHOOL:' + school) throw new Error('School Drive root mismatch');
  return root;
}
/**
 * Read only metadata from the ALREADY authorized school Drive owner.
 * No Google login, extra OAuth scopes, public email lookup, or Drive writes.
 * The Windows client must additionally match the returned owner email to its
 * currently authenticated school admin before displaying the image.
 */
function VS_setDriveReadOnly(fileOrId, readOnly, reason) {
  try {
    const id = typeof fileOrId === 'string'
      ? fileOrId
      : (fileOrId && typeof fileOrId.getId === 'function' ? fileOrId.getId() : '');
    if (!id || typeof Drive === 'undefined' || !Drive.Files || typeof Drive.Files.update !== 'function') {
      return false;
    }
    Drive.Files.update({
      contentRestrictions: [{
        readOnly: readOnly === true,
        reason: reason || 'Managed by Vidya Saarthi'
      }]
    }, id);
    return true;
  } catch (_) {
    return false;
  }
}

function VS_trashManagedFile(file) {
  if (!file) return;
  VS_setDriveReadOnly(file, false, 'Deleted from Vidya Saarthi');
  file.setTrashed(true);
}

function VS_managedOwnerProfilePhoto(root) {
  try {
    if (!root || typeof root.getOwner !== 'function') return {};
    const owner = root.getOwner();
    if (!owner || typeof owner.getEmail !== 'function' || typeof owner.getPhotoUrl !== 'function') return {};
    const email = String(owner.getEmail() || '').trim().toLowerCase();
    var url = String(owner.getPhotoUrl() || '').trim();
    if (url.indexOf('//') === 0) url = 'https:' + url;
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return {};
    if (!/^https:\/\/(?:[a-z0-9-]+\.)*googleusercontent\.com\//i.test(url)) return {};
    return {profilePhotoEmail:email, profilePhotoUrl:url};
  } catch (_) {
    // Missing Drive photo permission/owner never affects signed storage health.
    return {};
  }
}
/** Owner-editor inventory only. Never routed through the signed web API.
 * Reads existing IDs/metadata without creating folders, backfilling Sheets,
 * reading record contents, returning connection secrets or moving files.
 * A partial inventory must not be used to approve a migration.
 */
function VS_inventoryManagedStorage() {
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
  const root=VS_managedRoot(),pending=[{folder:root,path:[]}],files=[],folders=[],seen={};
  let partial=false;
  while(pending.length) {
    if(files.length+folders.length>=5000){partial=true;break;}
    const item=pending.shift(),id=item.folder.getId();
    if(seen[id]){partial=true;continue;}seen[id]=true;
    folders.push({id:id,path:item.path});
    const children=item.folder.getFolders();
    while(children.hasNext()) {
      if(pending.length+files.length+folders.length>=5000){partial=true;break;}
      const child=children.next();pending.push({folder:child,path:item.path.concat(child.getName())});
    }
    const entries=item.folder.getFiles();
    while(entries.hasNext()) {
      if(files.length+folders.length>=5000){partial=true;break;}
      const file=entries.next();
      files.push({id:file.getId(),parentId:id,path:item.path,name:file.getName(),mimeType:file.getMimeType(),sizeBytes:file.getSize()});
    }
  }
  return {schoolId:school,rootFolderId:root.getId(),workbookId:p.getProperty('VS_MANAGED_SHEET_ID')||null,
    inventoryVersion:1,partial:partial,folders:folders,files:files};
}
function VS_managedVerify(e, onAuthenticated) {
  const b = JSON.parse(e.postData.contents), p = PropertiesService.getScriptProperties();
  const school = p.getProperty('VS_MANAGED_SCHOOL_ID'), secret = p.getProperty('VS_MANAGED_SECRET');
  if (!secret || b.schoolId !== school || !Number.isSafeInteger(b.timestamp) || Math.abs(Date.now()-b.timestamp)>120000 || !/^[a-f0-9]{48}$/.test(b.nonce||'') || typeof b.payload !== 'string' || b.payload.length > 28*1024*1024) throw new Error('Signed school request required');
  const expected = Utilities.computeHmacSha256Signature(school+'\n'+b.timestamp+'\n'+b.nonce+'\n'+b.payload, secret, Utilities.Charset.UTF_8).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');
  let difference = 0; if (!/^[a-f0-9]{64}$/.test(b.signature||'')) throw new Error('Invalid request signature');
  for(let n=0;n<64;n++) difference |= expected.charCodeAt(n)^b.signature.charCodeAt(n);
  if(difference) throw new Error('Invalid request signature');
  const payload=JSON.parse(b.payload);
  // Identity is proven before nonce admission can fail on a busy Script lock.
  // This callback never authorizes business dispatch or skips replay protection.
  if(typeof onAuthenticated==='function')onAuthenticated();
  const lock=LockService.getScriptLock();lock.waitLock(payload.action==='managed_delta'&&payload.headOnly===true?1000:30000);
  try {
    const key='VS_NONCE_'+b.nonce;
    if(p.getProperty(key)) throw new Error('Request already used');
    const all=p.getProperties();let count=0;
    Object.keys(all).filter(k=>k.indexOf('VS_NONCE_')===0).forEach(k=>{if(Number(all[k])<Date.now()-240000)p.deleteProperty(k);else count++;});
    if(count>=1000)throw new Error('Retry storage shortly');p.setProperty(key,String(b.timestamp));
  } finally {lock.releaseLock();}
  return payload; // HMAC-verified original payload, parsed once.
}
function VS_validateManagedCollection(name) {
  if (!['students_directory','teachers_directory','attendance_logs','teacher_attendance','attendance_records','teacher_schedules','school_notices','school_calendar','exam_results','teacher_salary','school_config','school_settings','fee_settings','fee_ledger','fee_payments','school_expenses','student_scan_index','scanner_devices','documents','backups','exams','exam_center_results','mobile_sessions','mobile_users','mobile_complaints'].includes(name)) throw new Error('Unknown collection');
}
function VS_managedCollection(name) {
  VS_validateManagedCollection(name);
  const root=VS_managedRoot(), folders=root.getFoldersByName('records_'+name);
  if(folders.hasNext()) {const folder=folders.next();if(folders.hasNext())throw new Error('Duplicate collection folders; operator review required');return folder;}
  return root.createFolder('records_'+name);
}
// Historical Sheet reader retained for migration and pre-cutover compatibility.
// The default authoritative store is immutable JSON category generations.
function VS_managedFolder(parent,name) {
  const matches=parent.getFoldersByName(name);
  if(matches.hasNext()){const folder=matches.next();if(matches.hasNext())throw new Error('Duplicate storage folder; operator review required');return folder;}
  return parent.createFolder(name);
}
function VS_legacySheet(collection,readContext) {
  VS_validateManagedCollection(collection);
  const p=PropertiesService.getScriptProperties();
  const school=p.getProperty('VS_MANAGED_SCHOOL_ID');let id=p.getProperty('VS_MANAGED_SHEET_ID'),book;
  // This context lives only inside one locked mobile request. Reuse the already
  // ancestry/marker-verified workbook, never a persistent cross-request cache.
  const verified=readContext&&readContext.legacyBook;
  const reuse=verified&&verified.school===school&&verified.id===id;
  // A completed migration no longer consumes the old JSON folder. Do not
  // list/create it on every Sheet request; workbook/root verification below
  // still runs, and incomplete migrations retain the original import path.
  const legacy=p.getProperty('VS_SHEET_MIGRATED_'+collection)==='1'?null:VS_managedCollection(collection);
  const pending=p.getProperty('VS_MANAGED_SHEET_PENDING');
  if(!id&&pending){const file=DriveApp.getFileById(pending);if(file.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('Pending workbook identity mismatch');file.moveTo(VS_managedFolder(VS_managedRoot(),'School Data'));p.setProperty('VS_MANAGED_SHEET_ID',pending);p.deleteProperty('VS_MANAGED_SHEET_PENDING');id=pending;}
  if(reuse)book=verified.book;
  else if(id){try{VS_restoreDeletedWorkbook(id,school);book=SpreadsheetApp.openById(id);}catch(error){if(!VS_sheetLifecycleEnabled()||!VS_syncStateSheet(false)||!/not found|No item with the given ID|does not exist/i.test(error.message||''))throw error;const pending=p.getProperty('VS_MANAGED_SHEET_RECOVERY_PENDING');if(pending){const f=DriveApp.getFileById(pending);if(f.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');f.moveTo(VS_managedFolder(VS_managedRoot(),'School Data'));VS_managedFile(pending);book=SpreadsheetApp.openById(pending);}else{book=SpreadsheetApp.create('Vidya Saarthi School Data');const f=DriveApp.getFileById(book.getId());f.setDescription('VIDYA_SCHOOL_DATA:'+school);p.setProperty('VS_MANAGED_SHEET_RECOVERY_PENDING',book.getId());f.moveTo(VS_managedFolder(VS_managedRoot(),'School Data'));}p.setProperty('VS_PREVIOUS_MANAGED_SHEET_ID',id);id=book.getId();p.setProperty('VS_MANAGED_SHEET_ID',id);p.deleteProperty('VS_MANAGED_SHEET_RECOVERY_PENDING');}}
  else {
    // Recover a create/move crash without creating a second school workbook.
    const target=VS_managedFolder(VS_managedRoot(),'School Data');
    const matches=target.getFilesByName('Vidya Saarthi School Data');
    if(matches.hasNext()){
      const file=matches.next();if(matches.hasNext()||file.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook requires operator review');
      id=file.getId();book=SpreadsheetApp.openById(id);
    }else{
      book=SpreadsheetApp.create('Vidya Saarthi School Data');id=book.getId();
      const file=DriveApp.getFileById(id);file.setDescription('VIDYA_SCHOOL_DATA:'+school);p.setProperty('VS_MANAGED_SHEET_PENDING',id);file.moveTo(target);
    }
    p.setProperty('VS_MANAGED_SHEET_ID',id);p.deleteProperty('VS_MANAGED_SHEET_PENDING');
  }
  if(readContext)readContext.legacyBook={school:school,id:id,book:book};
  let sheet=book.getSheetByName(collection);
  if(!sheet&&p.getProperty('VS_SHEET_MIGRATED_'+collection)==='1'&&!VS_sheetLifecycleEnabled())throw new Error('Verified school tab is missing; operator recovery required');
  if(!sheet){sheet=book.insertSheet(collection);if(sheet.getMaxColumns()<33)sheet.insertColumnsAfter(sheet.getMaxColumns(),33-sheet.getMaxColumns());sheet.getRange(1,1,1,33).setValues([['Record Key','School ID','Revision','Deleted','Operation ID','Display Name'].concat(Array.from({length:27},(_,n)=>'Data '+(n+1)))]);sheet.setFrozenRows(1);}
  const store={sheet:sheet,school:school,collection:collection};
  if(p.getProperty('VS_SHEET_MIGRATED_'+collection)!=='1'){
    const files=legacy.getFiles();let bytes=0,copied=0;const seen={};
    while(files.hasNext()){
      const raw=files.next().getBlob().getDataAsString();bytes+=raw.length;
      if(bytes>20*1024*1024)throw new Error('Collection migration exceeds safe limit');
      const item=JSON.parse(raw);
      if(!item||item.schoolId!==school||typeof item.id!=='string'||!item.data||item.data.schoolId!==school||seen[item.id])throw new Error('Invalid or duplicate legacy record; operator review required');
      seen[item.id]=true;
      const old=VS_sheetItem(store,item.id);
      if(old){if(JSON.stringify(old.data)!==JSON.stringify(item.data))throw new Error('Migration conflict; both versions retained');}
      else {VS_sheetPut(store,item);copied++;if(copied>=100&&files.hasNext())throw new Error('School data organization in progress; retry Sync. Pending data retained');}
    }
    p.setProperty('VS_RECORD_REV_'+collection,Utilities.getUuid());
    p.setProperty('VS_SHEET_MIGRATED_'+collection,'1');
  }
  return store;
}
function VS_refreshStudentReadable(store,item,row) {
  if(store.json)return;
  if(store.collection!=='students_directory')return;
  const p=PropertiesService.getScriptProperties();
  try{if(item)VS_studentReadable(store,item,row);else {const remaining=VS_studentReadableBackfill(store);
      p.setProperty('VS_STUDENT_READABLE_STATUS',remaining?'backfill pending: '+remaining+' rows':'available');return;}
    p.setProperty('VS_STUDENT_READABLE_STATUS','row updated; full projection not yet measured');
  }catch(_){
    // A derived display failure must never change canonical ACK/record ownership.
    p.setProperty('VS_STUDENT_READABLE_STATUS','blocked: readable columns require owner review; canonical records retained');
    if(item){const key='VS_STUDENT_VIEW_ROW_'+store.sheet.getName()+':'+(store.bookId||'legacy');p.setProperty(key,String(Math.min(row,Math.max(2,Number(p.getProperty(key)||2)))));}
  }
}
function VS_studentReadableBackfill(store) {
  if(store.collection!=='students_directory')return;
  const p=PropertiesService.getScriptProperties();let remaining=0;
  (store.partitions||[store]).forEach(part=>{
    const key='VS_STUDENT_VIEW_ROW_'+part.sheet.getName()+':'+(part.bookId||'legacy');
    const last=part.sheet.getLastRow(),start=Math.max(2,Number(p.getProperty(key)||2));
    const end=Math.min(last,start+99);
    if(last>=2)VS_studentReadableHeader(part.sheet);
    if(start<=end){
      const rows=part.sheet.getRange(start,1,end-start+1,33).getValues();
      const previous=part.sheet.getRange(start,34,rows.length,14).getValues();
      const values=rows.map((v,n)=>v[0]?VS_studentReadableValues(VS_sheetDecode(part,v)):previous[n]);
      part.sheet.getRange(start,34,values.length,14).setValues(values);SpreadsheetApp.flush();
      VS_verifyStudentReadable(values,part.sheet.getRange(start,34,values.length,14).getValues());
    }
    p.setProperty(key,String(end+1));remaining+=Math.max(0,last-end);
    if(end>=last&&last>=2&&part.sheet.hideColumns)part.sheet.hideColumns(1,33);
  });return remaining;
}
function VS_sheetItem(store,id) {
  const started=VS_TEST_SYNC_TIMING?Date.now():0;
  if(VS_TEST_SYNC_TIMING)VS_TEST_SYNC_TIMING.recordLookupCount++;
  try{return VS_sheetItemCore(store,id);}
  finally{if(started)VS_testSyncTimingAdd('sheetSearchMs',started);}
}
function VS_sheetItemCore(store,id) {
  if(store.json){const records=VS_jsonRead(store).records;return Object.prototype.hasOwnProperty.call(records,id)?{id:id,schoolId:store.school,data:records[id]}:null;}
  if(store.partitions)return VS_layoutItem(store,id);
  const key=Utilities.base64EncodeWebSafe(id),last=store.sheet.getLastRow();
  if(last<2)return null;
  const matches=store.sheet.getRange(2,1,last-1,1).createTextFinder(key).matchEntireCell(true).matchCase(true).findAll();
  if(matches.length>1)throw new Error('Duplicate Sheet record; operator review required');
  if(!matches.length)return null;
  const row=matches[0].getRow(),values=store.sheet.getRange(row,1,1,33).getValues()[0];
  const item=VS_sheetDecode(store,values);if(item.id!==id)throw new Error('Sheet identity mismatch');item.row=row;return item;
}
function VS_sheetDecode(store,values) {
  const item=JSON.parse(values.slice(6).filter(v=>v!=='').map(v=>JSON.parse(v)).join(''));
  if(!item||item.schoolId!==store.school||!item.data||item.data.schoolId!==store.school||Utilities.base64EncodeWebSafe(item.id)!==values[0]||values[1]!==store.school)throw new Error('Foreign school record');
  return item;
}
// Readable fields are derived from the same verified authoritative JSON row.
// They never feed edits back into Sync or create a second school database.
const VS_STUDENT_VIEW_HEADERS=['Name','Parent Name','Class','Roll No','Contact','Photo URL','Hostel Facility','Address','District','State','PIN Code','Joining Date','Date of Birth','Timestamp'];
function VS_studentReadableHeader(sheet) {
  const start=34,width=VS_STUDENT_VIEW_HEADERS.length;
  if(sheet.getMaxColumns()<start+width-1)sheet.insertColumnsAfter(sheet.getMaxColumns(),start+width-1-sheet.getMaxColumns());
  const headers=sheet.getRange(1,start,1,width).getValues()[0];
  if(headers.some((v,n)=>v!==''&&v!==VS_STUDENT_VIEW_HEADERS[n]))throw new Error('Student readable columns contain owner data; review required');
  if(headers.some(v=>v===''))sheet.getRange(1,start,1,width).setValues([VS_STUDENT_VIEW_HEADERS]);
}
function VS_studentReadableValues(item) {
  const d=item.data,field=(...keys)=>{for(const key of keys)if(d[key]!==undefined&&d[key]!==null)return d[key];return '';};
  const raw=item.layoutRedirect||d._syncDeleted?Array(14).fill(''):[field('name','studentName'),field('parentName','fatherName'),field('class','studentClass'),field('rollNo','roll'),field('parentContact','contact','contactNo','mobile'),field('photoUrl','photoURL'),field('hostelFacility','hostel'),field('address'),field('district'),field('state'),field('pinCode','pincode'),field('joiningDate'),field('dateOfBirth','dob'),field('timestamp','createdAt')];
  return raw.map(v=>{const text=v&&typeof v==='object'&&typeof v.__vsTimestamp==='string'?v.__vsTimestamp:typeof v==='object'?JSON.stringify(v):String(v);return /^[=+\-@]/.test(text)?"'"+text:text;});
}
function VS_verifyStudentReadable(expected,actual) {
  if(actual.some((row,n)=>row.some((v,k)=>String(v)!==expected[n][k]&&String(v)!==expected[n][k].replace(/^'/,''))))throw new Error('Student readable projection verification failed');
}
function VS_studentReadable(store,item,row) {
  if(store.collection!=='students_directory')return;
  VS_studentReadableHeader(store.sheet);
  const values=[VS_studentReadableValues(item)];
  store.sheet.getRange(row,34,1,14).setValues(values);SpreadsheetApp.flush();
  VS_verifyStudentReadable(values,store.sheet.getRange(row,34,1,14).getValues());
  const p=PropertiesService.getScriptProperties(),key='VS_STUDENT_VIEW_ROW_'+store.sheet.getName()+':'+(store.bookId||'legacy');
  const cursor=Math.max(2,Number(p.getProperty(key)||2));
  if(cursor>=row){p.setProperty(key,String(Math.max(cursor,row+1)));if(cursor>=store.sheet.getLastRow()&&store.sheet.hideColumns)store.sheet.hideColumns(1,33);}
}
function VS_sheetPut(store,item,lookup) {
  if(VS_TEST_SYNC_TIMING)VS_TEST_SYNC_TIMING.storageMode=store.json?'json':store.partitions?'partitioned_sheets':'sheets';
  if(store.json)return VS_jsonPut(store,item);
  if(store.partitions)return VS_layoutPut(store,item);
  const text=JSON.stringify({id:item.id,schoolId:item.schoolId,data:item.data,...(item.layoutRedirect?{layoutRedirect:item.layoutRedirect}:{}),...(item.layoutPrevious?{layoutPrevious:item.layoutPrevious}:{})});
  if(text.length>512*1024)throw new Error('Record too large; upload files separately');
  // Only the current locked operation may supply its own lookup. Never keep
  // this proof globally, across requests, or across partition/layout changes.
  const reuse=lookup&&lookup.store===store&&lookup.id===item.id;
  const old=reuse?lookup.item:VS_sheetItem(store,item.id),data=item.data;
  if(old&&(old.id!==item.id||old.schoolId!==store.school||!Number.isSafeInteger(old.row)||old.row<2))throw new Error('Sheet lookup identity mismatch');
  if(reuse&&old){
    // A human can edit Sheets without our script lock. Re-read the exact row
    // before overwriting it; the final full search still detects duplicates.
    const current=VS_sheetDecode(store,store.sheet.getRange(old.row,1,1,33).getValues()[0]);
    if(current.id!==old.id||VS_layoutHash(current)!==VS_layoutHash({id:old.id,schoolId:old.schoolId,data:old.data,...(old.layoutRedirect?{layoutRedirect:old.layoutRedirect}:{}),...(old.layoutPrevious?{layoutPrevious:old.layoutPrevious}:{})}))throw new Error('External Sheet edit requires review');
  }
  // Display cells are inert text; canonical JSON always begins with '{'.
  const label=String(data.name||data.studentName||data.title||data.documentName||'').slice(0,200);
  const values=[Utilities.base64EncodeWebSafe(item.id),store.school,data._syncRevision||'',data._syncDeleted===true?'YES':'NO',data._syncOperationId||'',label&&/^[=+\-@]/.test(label)?"'"+label:label];
  // Quoted fragments cannot be interpreted as Sheet formulas, even when a
  // continuation begins with '='. Rejoining preserves all Unicode code units.
  for(let n=0;n<27;n++){const part=text.slice(n*20000,(n+1)*20000);values.push(part?JSON.stringify(part):'');}
  const row=old?old.row:Math.max(2,store.sheet.getLastRow()+1);
  if(row>store.sheet.getMaxRows())store.sheet.insertRowsAfter(store.sheet.getMaxRows(),Math.max(100,row-store.sheet.getMaxRows()));
  const writeStarted=VS_TEST_SYNC_TIMING?Date.now():0;
  store.sheet.getRange(row,1,1,33).setValues([values]);SpreadsheetApp.flush();
  if(writeStarted)VS_testSyncTimingAdd('sheetWriteFlushMs',writeStarted);
  const verifyStarted=VS_TEST_SYNC_TIMING?Date.now():0;
  const saved=VS_sheetItem(store,item.id);
  if(!saved||JSON.stringify(saved.data)!==JSON.stringify(data))throw new Error('School record verification failed');
  if(verifyStarted)VS_testSyncTimingAdd('finalVerificationMs',verifyStarted);
  const afterVerify=VS_TEST_SYNC_TIMING?Date.now():0;
  VS_saveRecordHead(store,saved);
  VS_recordJsonBackup(store,saved);
  VS_refreshStudentReadable(store,item,row);
  VS_refreshRecordReadable(store,item,row);
  if(afterVerify)VS_testSyncTimingAdd('postVerificationMs',afterVerify);
}
function VS_sheetRecords(store) {
  if(store.json)return VS_jsonRead(store).records;
  if(store.partitions)return VS_layoutRecords(store);
  const last=store.sheet.getLastRow(),records=Object.create(null);let bytes=0;
  if(last<2)return records;
  const rows=store.sheet.getRange(2,1,last-1,33).getValues();
  rows.forEach(values=>{if(!values[0])return;bytes+=values.slice(6).join('').length;if(bytes>20*1024*1024)throw new Error('Collection export exceeds safe limit');const item=VS_sheetDecode(store,values);if(records[item.id])throw new Error('Duplicate Sheet record');records[item.id]=item.data;});
  return records;
}
// Delete only the immutable upload belonging to this exact document revision.
// Unkeyed legacy or shared files are retained; no broad Drive delete is possible.
function VS_managedDeletedFile(store,id,data) {
  if(data._syncRecycleUntil && Date.now()<data._syncRecycleUntil)return 'retained-recycle';
  if(!data._syncDeletedFileId)return 'none';
  if(data._syncFileCleanupComplete===true)return 'deleted';
  const file=VS_managedFile(data._syncDeletedFileId);
  const marker=String(file.getDescription()||'');
  const key=Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,id+':'+data.documentRevision).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');
  if(marker.indexOf('VIDYA_UPLOAD:'+store.school+':'+key+':')!==0)return 'retained-legacy';
  const records=VS_sheetRecords(store);
  if(Object.keys(records).some(other=>other!==id&&!records[other]._syncDeleted&&records[other].fileId===data._syncDeletedFileId))return 'retained-shared';
  VS_trashManagedFile(file);
  if(!file.isTrashed())throw new Error('Document file deletion not acknowledged');
  data._syncFileCleanupComplete=true;VS_sheetPut(store,{id:id,schoolId:store.school,data:data});
  return 'deleted';
}
// Optional reviewed capability. Existing schools keep their deployed behavior
// until their owner explicitly enables VS_RECYCLE_VERSION=1 in isolated testing.
function VS_recycleEnabled() {
  return PropertiesService.getScriptProperties().getProperty('VS_RECYCLE_VERSION')==='1';
}
function VS_recycleSnapshot(collection,id,existing,deletionRevision) {
  const root=VS_managedRoot(),folder=VS_managedFolder(root,'Recycle Bin');
  const deletedAt=Date.now();
  const snapshot={schemaVersion:1,schoolId:existing.schoolId,collection:collection,id:id,
    deletedRevision:deletionRevision,deletedAt:deletedAt,recoverUntil:deletedAt+86400000,
    data:existing.data};
  const text=JSON.stringify(snapshot);if(Utilities.base64Decode(Utilities.base64Encode(text)).length>600*1024)throw new Error('Recycle snapshot exceeds safe limit');
  const file=folder.createFile('Deleted_'+deletionRevision+'.json',text,'application/json');
  file.setDescription('VIDYA_RECYCLE:'+existing.schoolId+':'+deletionRevision+':'+VS_layoutHash(snapshot));
  VS_setDriveReadOnly(file,true,'Managed by Vidya Saarthi');
  const read=JSON.parse(file.getBlob().getDataAsString());
  if(JSON.stringify(read)!==text)throw new Error('Recycle snapshot verification failed');
  return {fileId:file.getId(),recoverUntil:snapshot.recoverUntil};
}
function VS_recycleRead(fileId) {
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  const file=VS_managedFile(fileId),blob=file.getBlob();
  if(blob.getBytes().length>600*1024)throw new Error('Recycle snapshot exceeds safe limit');
  const snapshot=JSON.parse(blob.getDataAsString());
  if(snapshot.schemaVersion!==1||snapshot.schoolId!==school||!snapshot.data||snapshot.data.schoolId!==school||
      file.getDescription()!=='VIDYA_RECYCLE:'+school+':'+snapshot.deletedRevision+':'+VS_layoutHash(snapshot)||
      typeof snapshot.recoverUntil!=='number'||typeof snapshot.deletedAt!=='number'||
      snapshot.recoverUntil-snapshot.deletedAt!==86400000)throw new Error('Invalid school recycle snapshot');
  VS_managedCollection(snapshot.collection);
  if(!/^[^/]{1,200}$/.test(snapshot.id||'')||snapshot.id==='.'||snapshot.id==='..')throw new Error('Invalid record ID');
  return {file:file,snapshot:snapshot};
}
function VS_managedRecycle(b) {
  if(!VS_recycleEnabled())throw new Error('Recycle capability not enabled');
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try {
    if(b.operation==='list') {
      VS_managedCollection(b.collection);
      if(typeof b.after!=='string'||b.after.length>200)throw new Error('Invalid record ID');
      const store=VS_managedSheet(b.collection),records=VS_sheetRecords(store),now=Date.now();
      // A missing tombstone is not evidence that an approved restore has no snapshot.
      if(VS_missingRecordHeads(store,records).length)throw new Error('Recycle inventory requires verified local Sheet recovery');
      const ids=Object.keys(records).filter(id=>id>b.after&&records[id]._syncDeleted===true&&records[id]._syncRecycleFileId).sort();
      const entries=ids.slice(0,25).map(id=>{
        const row=records[id],base={id:id,collection:b.collection,fileId:row._syncRecycleFileId,deletedRevision:row._syncRevision};
        try {
          const snap=VS_recycleRead(row._syncRecycleFileId).snapshot;
          if(snap.id!==id||snap.collection!==b.collection||snap.deletedRevision!==row._syncRevision)throw new Error('Record revision conflict');
          const name=snap.data.name||snap.data.documentName||snap.data.title||id;
          return Object.assign(base,{name:typeof name==='string'?name.slice(0,120):id,deletedAt:snap.deletedAt,recoverUntil:snap.recoverUntil,
            status:now>=snap.recoverUntil?'expired':'recoverable',auditRetained:true,deletedBy:'Not recorded'});
        } catch (_) {return Object.assign(base,{name:id,status:'needsReview',auditRetained:true,deletedBy:'Not recorded'});}
      });
      return {entries:entries,serverNow:now,partial:ids.length>25,nextAfter:ids.length>25?ids[24]:null,recycleVersion:1};
    }
    if(!['restore','purge'].includes(b.operation)||typeof b.expectedRecordRevision!=='string'||
        !/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId||''))throw new Error('Invalid sync operation');
    const item=VS_recycleRead(b.fileId),snap=item.snapshot,store=VS_managedSheet(snap.collection),current=VS_sheetItem(store,snap.id);
    if(!current||current.schoolId!==snap.schoolId)throw new Error('Record revision conflict');
    const data=current.data;
    if(b.operation==='restore'&&data._syncRecycleRestoreId===b.operationId&&data._syncRecycleSource===b.fileId&&data._syncRecycleRestoreRevision===b.expectedRecordRevision){
      if(data._syncDeleted===true||typeof data._syncRevision!=='string'||!data._syncRevision||
         data._syncRevision===snap.deletedRevision||/^(cf-|live-)/.test(data._syncRevision))
        throw new Error('Record revision conflict');
      return {recordRevision:data._syncRevision,syncProtocol:2,restored:true};
    }
    if(b.expectedRecordRevision!==data._syncRevision||data._syncRevision!==snap.deletedRevision||
        data._syncDeleted!==true||data._syncRecycleFileId!==b.fileId)throw new Error('Record revision conflict');
    if(b.operation==='restore') {
      if(Date.now()>=snap.recoverUntil||data._syncFileCleanupComplete===true)throw new Error('Recycle restore window expired');
      if(snap.collection==='documents'&&snap.data.fileId&&VS_managedFile(snap.data.fileId).isTrashed())throw new Error('Original document unavailable; retained snapshot requires review');
      const restored=Object.assign({},snap.data);Object.keys(restored).filter(k=>k.indexOf('_sync')===0).forEach(k=>delete restored[k]);
      if(snap.collection==='students_directory')VS_studentUnique(store,snap.id,restored,current);
      restored._syncRevision=Utilities.getUuid();restored._syncUpdatedAt=Date.now();restored._syncRecycleRestoreId=b.operationId;restored._syncRecycleSource=b.fileId;restored._syncRecycleRestoreRevision=b.expectedRecordRevision;
      PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+snap.collection,Utilities.getUuid());
      VS_sheetPut(store,{id:snap.id,schoolId:snap.schoolId,data:restored});
      return {recordRevision:restored._syncRevision,syncProtocol:2,restored:true};
    }
    if(Date.now()<snap.recoverUntil)throw new Error('Recycle retention window active');
    // Accounting audit snapshots are never purged by this generic mechanism.
    if(['fee_payments','fee_ledger','teacher_salary','school_expenses'].includes(snap.collection))return {purged:false,retainedAudit:true};
    const cleanup=VS_managedDeletedFile(store,snap.id,data);
    // Retain explicit tombstones and an audit snapshot. Only an eligible owned,
    // immutable, unshared document binary is purged; snapshots need a separately
    // reviewed school retention policy before permanent erasure.
    return {purged:cleanup==='deleted',fileCleanup:cleanup,retainedSnapshot:true};
  } finally {lock.releaseLock();}
}
/** Owner-only, isolated TEST opt-in. Never purges files, snapshots or accounting evidence. */
function VS_requireTestRecycleScheduler() {
  const p=PropertiesService.getScriptProperties();
  if(p.getProperty('VS_MANAGED_SCHOOL_ID')!=='vs-db8afb01a3be46a983c8284714d06e5d'||!VS_recycleEnabled())throw new Error('Isolated TEST recycle authorization required');
  return p;
}
/** Owner-editor opt-in for the one isolated TEST school. Never API-routed. */
function VS_enableTestRecycle() {
  const p=PropertiesService.getScriptProperties();
  if(p.getProperty('VS_MANAGED_SCHOOL_ID')!=='vs-db8afb01a3be46a983c8284714d06e5d')
    throw new Error('TEST recycle activation requires the isolated TEST school');
  VS_managedRoot(); // Verify existing school storage; never create or rebind it.
  p.setProperty('VS_RECYCLE_VERSION','1');
  const result={success:true,recycleVersion:1,existingStorageRetained:true,destructive:false};
  if(typeof console!=='undefined')console.log(JSON.stringify(result));
  return result;
}
function VS_installTestRecycleExpiryScheduler() {
  VS_requireTestRecycleScheduler();
  const existing=ScriptApp.getProjectTriggers().filter(t=>t.getHandlerFunction()==='VS_testRecycleExpiryTick');
  if(!existing.length)ScriptApp.newTrigger('VS_testRecycleExpiryTick').timeBased().everyHours(1).create();
  return {installed:true,intervalHours:1,destructive:false,scope:'isolated TEST only'};
}
function VS_testRecycleExpiryTick() {
  const p=VS_requireTestRecycleScheduler(),properties=p.getProperties();
  const collections=VS_LAYOUT_COLLECTIONS.filter(c=>properties['VS_RECORD_REV_'+c]).sort();
  if(!collections.length)return {checked:0,expired:0,partial:false,destructive:false};
  const old=Number(p.getProperty('VS_RECYCLE_SWEEP_COLLECTION')||0),index=Number.isSafeInteger(old)&&old>=0?old%collections.length:0;
  const collection=collections[index],cursor=p.getProperty('VS_RECYCLE_SWEEP_AFTER_'+collection)||'';
  const result=VS_managedRecycle({operation:'list',collection:collection,after:cursor});
  const summary={checkedAt:result.serverNow,checked:result.entries.length,expired:result.entries.filter(r=>r.status==='expired').length,
    needsReview:result.entries.filter(r=>r.status==='needsReview').length,partial:result.partial||collections.length>1,destructive:false};
  p.setProperty('VS_RECYCLE_SWEEP_AFTER_'+collection,result.nextAfter||'');
  p.setProperty('VS_RECYCLE_SWEEP_COLLECTION',String((index+1)%collections.length));
  p.setProperty('VS_RECYCLE_LAST_SWEEP',JSON.stringify(summary));
  if(typeof console!=='undefined')console.log(JSON.stringify(Object.assign({stage:'recycle_expiry_audit'},summary)));
  return summary;
}
/** One separately bound Import workbook; never reads internal managed tabs. */
function VS_importSheet(b) {
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try {
    const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),root=VS_managedRoot();
    const marker='VIDYA_STUDENT_IMPORT:v1:'+school,headers=['schoolId','studentId','name','class','section','rollNo','expectedRevision'];
    let id=p.getProperty('VS_STUDENT_IMPORT_SHEET_ID')||p.getProperty('VS_STUDENT_IMPORT_SHEET_PENDING');
    if(!id){
      if(b.action!=='managed_import_sheet_setup'||b.confirmCreate!==true)throw new Error('Explicit import Sheet creation confirmation required');
      const book=SpreadsheetApp.create('Vidya Saarthi Student Import '+school);id=book.getId();
      p.setProperty('VS_STUDENT_IMPORT_SHEET_PENDING',id);
      const file=DriveApp.getFileById(id);file.setDescription(marker);file.moveTo(root);
      const tab=book.insertSheet('Student Import v1');tab.getRange(1,1,1,7).setValues([headers]);tab.setFrozenRows(1);SpreadsheetApp.flush();
    }
    const file=DriveApp.getFileById(id),parents=file.getParents();
    if(file.getDescription()!==marker||!parents.hasNext()||parents.next().getId()!==root.getId()||parents.hasNext()||file.isTrashed())throw new Error('Import Sheet school binding requires review');
    const book=SpreadsheetApp.openById(id),tab=book.getSheetByName('Student Import v1');
    if(!tab||JSON.stringify(tab.getRange(1,1,1,7).getValues()[0])!==JSON.stringify(headers))throw new Error('Import Sheet header/version requires review');
    p.setProperty('VS_STUDENT_IMPORT_SHEET_ID',id);p.deleteProperty('VS_STUDENT_IMPORT_SHEET_PENDING');
    const last=tab.getLastRow();if(last>101)throw new Error('Import Sheet exceeds 100 row admission bound');
    const values=last>1?tab.getRange(2,1,last-1,7).getValues():[];
    const raw=values.map(row=>row.map(v=>typeof v==='string'?v:(typeof v==='number'&&Number.isFinite(v)?String(v):v===null?'':String(v))));
    const rows=raw.filter(row=>row.some(v=>v!=='')).map(row=>{const r={};headers.forEach((h,i)=>r[h]=row[i]);r.expectedRevision=r.expectedRevision===''?null:r.expectedRevision;return r;});
    return {sheetId:id,sheetUrl:'https://docs.google.com/spreadsheets/d/'+id+'/edit',headerVersion:1,maxRows:100,source:'designated-sheet',rows:rows,fingerprint:VS_layoutHash({schoolId:school,sheetId:id,headerVersion:1,headers:headers,raw:raw})};
  }finally{lock.releaseLock();}
}
function VS_studentSlot(data) {
  if(!data||data._syncDeleted)return null;
  const cls=data.studentClass===undefined?data.class:data.studentClass,section=data.section===undefined?'':data.section,roll=data.rollNo;
  if(typeof cls!=='string'||!cls.trim()||typeof section!=='string'||!(typeof roll==='string'||typeof roll==='number')||typeof roll==='number'&&(!Number.isSafeInteger(roll)||roll<0)||!String(roll).trim())return null;
  return JSON.stringify([cls.trim(),section.trim(),String(roll).trim()]);
}
/** Called while existing school ScriptLock is held, including normal app writes.
 * Legacy unmeasured slots are reported; never rewrite them merely for import.
 */
/**
 * A signed school record write that changes promotion state must be backed
 * by the existing authoritative Final Exam and its saved result. This guard
 * runs inside the same managed ScriptLock as the student slot/revision check.
 * A class transition cannot be simulated by deleting/recreating the pupil.
 */
function VS_guardFinalPromotion(b,existing,school){
  if(!b||b.collection!=='students_directory'||b.operation!=='write'||!b.data)return;
  const next=b.data,old=existing&&existing.data;
  const changed=old&&(next.promotionTransactionId!==old.promotionTransactionId||
    next.promotionExamId!==old.promotionExamId||next.classMovement!==old.classMovement||
    old.promotionExamId&&(next.class!==old.class||next.studentClass!==old.studentClass));
  if(!changed){
    if(!old&&(next.promotionTransactionId||next.promotionExamId||next.classMovement))
      throw new Error('New student cannot claim an approved promotion');
    return;
  }
  if(!old||old._syncDeleted||old.deleted||next.schoolId!==school||
      old.schoolId!==school||next.mobileStableId!==old.mobileStableId||
      next.rollNo!==old.rollNo||String(next.section||'')!==String(old.section||''))
    throw new Error('Promotion student identity must stay unchanged');
  const examId=String(next.promotionExamId||''),operation='promotion:'+examId+':'+b.id;
  if(!examId||next.promotionTransactionId!==operation)
    throw new Error('Promotion transaction identity mismatch');
  const examRow=VS_sheetItem(VS_managedSheet('exams'),examId),
    canonical=VS_sheetItem(VS_managedSheet('exam_center_results'),examId+'_'+b.id),
    legacy=canonical?null:VS_sheetItem(VS_managedSheet('exam_results'),examId+'_'+b.id),
    exam=examRow&&examRow.data,resultRow=canonical||legacy,result=resultRow&&resultRow.data;
  if(!exam||!result||exam._syncDeleted||result._syncDeleted||
      exam.schoolId!==school||result.schoolId!==school||exam.isFinal!==true||
      exam.completed===false||['draft','scheduled','in_progress'].includes(exam.status)||
      result.studentId!==b.id||result.examId!==undefined&&result.examId!==examId||
      !['PASS','FAIL'].includes(result.result)||result.result!==next.lastExamResult)
    throw new Error('Verified Final Exam result is required for promotion');
  const classOf=value=>{const match=/^Class ([1-9]|1[0-2])$/.exec(String(value||''));return match?Number(match[1]):0;};
  const before=classOf(old.class||old.studentClass),after=classOf(next.class||next.studentClass);
  if(!before||!after||classOf(exam.studentClass)!==before||
     result.studentClass&&classOf(result.studentClass)!==before||
     next.studentClass!==undefined&&next.studentClass!==next.class||
     String(exam.academicSession||'')!==String(result.academicSession||'')||
     next.previousClass&&next.previousClass!==old.class)
    throw new Error('Promotion class/session verification failed');
  if(result.personId!=null&&result.personId!==(old.mobileStableId||b.id))
    throw new Error('Final result belongs to another student generation');
  const subjects=exam.subjects;
  if(!Array.isArray(subjects)||!subjects.length||
     subjects.some(subject=>typeof subject!=='string'||!subject.trim())||
     new Set(subjects.map(subject=>subject.toLowerCase().trim())).size!==subjects.length||
     !result.marks||typeof result.marks!=='object'||Array.isArray(result.marks)||
     Object.keys(result.marks).length!==subjects.length||
     !Number.isFinite(Number(exam.fullMarks))||Number(exam.fullMarks)<=0||
     !Number.isFinite(Number(exam.passMarks))||Number(exam.passMarks)<0||
     Number(exam.passMarks)>Number(exam.fullMarks))
    throw new Error('Complete saved subject marks are required');
  const values=subjects.map(subject=>result.marks[subject]),full=Number(exam.fullMarks),pass=Number(exam.passMarks);
  if(values.some(value=>typeof value!=='number'||!Number.isFinite(value)||value<0||value>full)||
     (values.every(value=>value>=pass)?'PASS':'FAIL')!==result.result)
    throw new Error('Final marks and result disagree');
  const movement=next.classMovement,prior=old.classMovement;
  if(movement==='RETAINED'){
    if(after!==before||result.result!=='FAIL')throw new Error('Retention requires a failed exam');
  }else if(movement==='GRADUATED'){
    if(before!==12||after!==12||result.result!=='PASS')throw new Error('Graduation requires Class 12 pass');
  }else if(movement==='PROMOTED'){
    if(before>=12||after!==before+1||result.result!=='PASS')throw new Error('Promotion requires a pass and next class');
  }else if(movement==='FORCE_PROMOTED'){
    const policy=VS_sheetItem(VS_managedSheet('school_settings'),'promotion_policy');
    if(before>=12||after!==before+1||result.result!=='FAIL'||
       prior!=='RETAINED'||old.promotionExamId!==examId||
       !policy||policy.data.allowForcedPromotion!==true||
       typeof next.promotionOverrideReason!=='string'||
       !next.promotionOverrideReason.trim()||next.promotionOverrideReason.length>500)
      throw new Error('Force promotion needs prior retention, policy and audit reason');
  }else throw new Error('Invalid promotion movement');
  if(next.promotionPending!==true||next.promotionSyncState!=='Pending')
    throw new Error('Promotion must retain pending acknowledgement state');
}
// Validate changed person fields, not untouched historical values or exact replays.
function VS_validatePersonContactFields(collection,current,next) {
  const changed=key=>next[key]!==undefined&&next[key]!==(current||{})[key];
  if(collection==='students_directory'&&changed('pinCode')&&next.pinCode!==null&&next.pinCode!==''&&
     (typeof next.pinCode!=='string'||!/^[0-9]{6}$/.test(next.pinCode.trim())))throw new Error('PERSON_POSTAL_PIN_INVALID');
  function parse(value){
    if(value&&typeof value==='object'&&Object.keys(value).length===1&&typeof value.__vsTimestamp==='string'){
      const iso=value.__vsTimestamp;
      if(!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(iso)||!Number.isFinite(Date.parse(iso)))return null;
      value=iso.slice(0,10);
    }
    if(typeof value!=='string')return null;
    const s=value.trim(),d=/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(s),i=/^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
    if(!d&&!i)return null;
    const y=Number(d?d[3]:i[1]),m=Number(d?d[2]:i[2]),day=Number(d?d[1]:i[3]);
    const date=new Date(Date.UTC(y,m-1,day));
    return y>=1900&&y<=2100&&date.getUTCFullYear()===y&&date.getUTCMonth()===m-1&&date.getUTCDate()===day?date.getTime():null;
  }
  ['dateOfBirth','joiningDate'].forEach(key=>{
    if(changed(key)&&next[key]!==null&&next[key]!==''&&parse(next[key])===null)throw new Error('PERSON_DATE_INVALID');
  });
  const birth=parse(next.dateOfBirth),joining=parse(next.joiningDate);
  if(changed('dateOfBirth')&&birth!==null&&birth>Date.now())throw new Error('PERSON_DATE_INVALID');
  if((changed('dateOfBirth')||changed('joiningDate'))&&birth!==null&&joining!==null&&joining<birth)throw new Error('PERSON_DATE_ORDER_INVALID');
}
function VS_studentUnique(store,id,data,existing) {
  const slot=VS_studentSlot(data),oldSlot=existing?VS_studentSlot(existing.data):null,all=VS_sheetRecords(store);let partial=slot===null;
  Object.keys(all).forEach(other=>{
    if(all[other]._syncDeleted)return;
    const otherSlot=VS_studentSlot(all[other]);if(otherSlot===null)partial=true;
    if(other!==id&&slot!==null&&otherSlot===slot){
      if(slot!==oldSlot)throw new Error('Student class/section/roll conflict');
      partial=true; // Preserve unrelated updates to already duplicated legacy slots.
    }
  });
  return partial?'partial-legacy':'measured-active-slots';
}
function VS_syncRequestShape(b) {
  const data=Object.create(null);
  if(b.operation==='write')Object.keys(b.data||{}).forEach(k=>{if(['_syncRevision','_syncOperationId','_syncRequestHash','_syncDeleted','_syncDeletedFileId','_syncFileCleanupComplete','_syncFieldRevisions'].indexOf(k)<0)data[k]=b.data[k];});
  return {operation:b.operation,data:data};
}
// TEST-only duration diagnostics. No change to lock ownership, CAS,
// ACK rules, student content, queue processing or storage. Never enabled for
// real schools; only isolated synthetic version-2 TEST notice writes qualify.
var VS_TEST_SYNC_TIMING=null;
function VS_testSyncTimingAdd(key,start){
  if(VS_TEST_SYNC_TIMING)VS_TEST_SYNC_TIMING[key]=(VS_TEST_SYNC_TIMING[key]||0)+Math.max(0,Date.now()-start);
}
function VS_managedRecord(b) {
  VS_BACKUP_READ_CACHE=null;
  // Cheap JS-only checks first: ordinary school traffic makes no new
  // Apps Script PropertiesService call just to determine instrumentation.
  const timed=b.syncProtocol===2&&b.operation==='write'&&['school_notices','students_directory','teachers_directory','documents','fee_ledger','fee_payments','school_expenses'].indexOf(b.collection)>=0&&
    b.data&&b.data.syntheticTest===true&&
    PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID')==='vs-db8afb01a3be46a983c8284714d06e5d';
  const timing=timed?{version:1,scope:'isolated_synthetic_TEST_only',
    lockWaitMs:0,recordLookupCount:0,sheetSearchMs:0,sheetWriteFlushMs:0,finalVerificationMs:0,
    postVerificationMs:0,storageMode:'unknown',totalScriptMs:0}:null;
  const began=Date.now(),lock=LockService.getScriptLock();
  // Acquire the EXACT SAME lock with the EXACT SAME deadline.
  const waiting=Date.now();lock.waitLock(30000);
  if(timing)timing.lockWaitMs=Date.now()-waiting;
  try{
    if(timing)VS_TEST_SYNC_TIMING=timing;
    // Reuse workbook ancestry/marker verification only within this locked
    // request. The final canonical row is still independently read below.
    const requestContext={};
    const result=VS_managedRecordUnlocked(b,requestContext);
    // The canonical record and its revision are one receipt. Capture both
    // while the same writer lock is held; a later PC edit must not replace
    // this operation's record after its revision has already been selected.
    if(b.operation!=='read'&&result.recordRevision&&VS_sheetLifecycleEnabled()){
      const saved=VS_sheetItem(VS_managedSheet(b.collection,requestContext),b.id);
      if(saved){
        if(saved.data._syncRevision!==result.recordRevision)throw new Error('School record verification failed');
        result.record=saved.data;
      }
    }
    if(timing){timing.totalScriptMs=Date.now()-began;result.testScriptTiming=timing;}
    return result;
  }finally{
    VS_TEST_SYNC_TIMING=null;
    lock.releaseLock();
  }
}
// Capability-gated field edits. Same-field stale retries never overwrite a
// later edit, including an A->B->A change. Per-field revisions prevent ABA.
function VS_applyFieldPatch(b,existing,school) {
  const patch=b.data&&b.data._syncFieldPatch;
  if(!patch)return null;
  if(b.operation!=='write'||b.syncProtocol!==2||!b.expectedRecordRevision||
      ['documents','backups'].indexOf(b.collection)>=0||!existing||existing.schoolId!==school||existing.id!==b.id||b.data.schoolId!==school||existing.data._syncDeleted||
      patch.version!==1||!patch.set||typeof patch.set!=='object'||Array.isArray(patch.set)||
      !Array.isArray(patch.remove)||patch.remove.length>256||!patch.before||typeof patch.before!=='object'||
      Object.keys(b.data).some(k=>k!=='schoolId'&&k!=='_syncFieldPatch'))throw new Error('Invalid sync operation');
  const current=existing.data,identity=patch.identity||{},keys=[...new Set([...Object.keys(patch.set),...patch.remove])];
  if(keys.length>256||keys.some(k=>typeof k!=='string'||!k||k.length>200||
      ['id','schoolId','createdAt','__proto__','prototype','constructor'].indexOf(k)>=0||k.indexOf('_sync')===0)||
      patch.remove.some(k=>Object.prototype.hasOwnProperty.call(patch.set,k)))throw new Error('Invalid sync operation');
  for(const key of Object.keys(identity)) {
    if(['mobileStableId','teacherId','studentId','personId'].indexOf(key)<0||typeof identity[key]!=='string'||!identity[key]||identity[key]!==current[key])
      throw new Error('Record revision conflict');
  }
  for(const key of ['studentId','personId'])if(current[key]&&identity[key]!==current[key])throw new Error('Record revision conflict');
  const personKey=b.collection==='students_directory'?'mobileStableId':b.collection==='teachers_directory'?'teacherId':null;
  if(personKey&&(!identity[personKey]||identity[personKey]!==current[personKey]))throw new Error('Record revision conflict');
  if(current._syncRecreatesDeletedRevision&&current._syncRevision!==b.expectedRecordRevision)throw new Error('Record revision conflict');
  for(const key of [personKey,'studentId','personId'].filter(Boolean)) {
    if(Object.prototype.hasOwnProperty.call(patch.set,key)&&patch.set[key]!==current[key]||patch.remove.indexOf(key)>=0)
      throw new Error('Record revision conflict');
  }
  if(current._syncRevision!==b.expectedRecordRevision) {
    for(const key of keys.filter(k=>k!=='updatedAt')) {
      const proof=patch.before[key],exists=Object.prototype.hasOwnProperty.call(current,key);
      const revision=current._syncFieldRevisions&&current._syncFieldRevisions[key]|| (exists?current._syncRevision:'absent');
      if(!proof||typeof proof.exists!=='boolean'||proof.exists!==exists||proof.revision!==revision)
        throw new Error('Record revision conflict');
    }
  }
  const data=Object.assign({},current,patch.set,{schoolId:school});patch.remove.forEach(k=>delete data[k]);
  return data;
}
function VS_nextFieldRevisions(previous,data,revision) {
  const stamps=Object.assign({},previous&&previous._syncFieldRevisions||{});
  const keys=new Set([...Object.keys(previous||{}),...Object.keys(data)]);
  keys.forEach(key=>{if(key==='id'||key==='schoolId'||key.indexOf('_sync')===0)return;
    const had=previous&&Object.prototype.hasOwnProperty.call(previous,key),has=Object.prototype.hasOwnProperty.call(data,key);
    if(!had||!has||VS_layoutHash(previous[key])!==VS_layoutHash(data[key]))stamps[key]=revision;
    else if(!stamps[key])stamps[key]=previous._syncRevision||revision;
  });return stamps;
}
// Called under the canonical school's existing writer lock, before a new
// scan revision is published. Never counts financial or generated ID PDFs.
function VS_validateScanQuota(store,b,existing,school) {
  const incoming=b.data;
  if(b.collection!=='documents'||b.operation!=='write'||
     !incoming||incoming.scanQuotaVersion!==1)return;
  const isScan=row=>row&&!row._syncDeleted&&!row.deleted&&
    !['idCard','feeReceipt','marksheet'].includes(row.documentKind)&&
    !['generatedIdCard','feeReceipt','examMarksheet'].includes(row.inventoryCategory);
  if(!isScan(incoming)||typeof incoming.studentId!=='string'||!incoming.studentId||
     !Number.isSafeInteger(incoming.pageCount)||incoming.pageCount<1||
     !Number.isSafeInteger(incoming.sizeBytes)||incoming.sizeBytes<1)
    throw new Error('Student scan inventory requires review');
  if(existing&&!existing.data._syncDeleted&&existing.data.studentId!==incoming.studentId)
    throw new Error('Foreign school record');
  let pages=incoming.pageCount,bytes=incoming.sizeBytes;
  const rows=VS_sheetRecords(store);
  for(const id of Object.keys(rows)){
    if(id===b.id)continue;
    const row=rows[id];
    if(!isScan(row)||row.studentId!==incoming.studentId)continue;
    if(row.schoolId!==school||!Number.isSafeInteger(row.sizeBytes)||row.sizeBytes<1)
      throw new Error('Student scan inventory requires review');
    const mime=row.optimizedMimeType||row.mimeType;
    const count=Number.isSafeInteger(row.pageCount)&&row.pageCount>0?
      row.pageCount:['image/jpeg','image/png'].includes(mime)?1:0;
    if(!count)throw new Error('Student scan inventory requires review');
    bytes+=row.sizeBytes;pages+=count;
  }
  if(pages>8||bytes>500*1024)
    throw new Error('Student scan inventory limit exceeded');
}
// The signed Script owner applies the same exact-paise and append-only ledger
// checks as the native live-record owner. Legacy amount-only rows are retained.
function VS_validatePayrollMonth(b,existing){
  const current=existing&&existing.data,next=b.data;
  if(b.operation==='delete'||!next||next._syncDeleted===true)throw new Error('SALARY_MONTH_CONTROL_IMMUTABLE');
  if(typeof next.month!=='string'||!/^\d{4}-(0[1-9]|1[0-2])$/.test(next.month)||b.id!=='payroll_month_'+next.month||current&&current.month!==next.month||typeof next.closed!=='boolean')throw new Error('SALARY_MONTH_CONTROL_INVALID');
  const before=current&&current.history||[],after=next.history;
  if(!Array.isArray(before)||!Array.isArray(after)||after.length<before.length||before.some((e,i)=>VS_layoutHash(e)!==VS_layoutHash(after[i])))throw new Error('SALARY_MONTH_HISTORY_INVALID');
  const ids=new Set();let closed=false;
  for(const e of after){
    if(!e||typeof e.id!=='string'||!e.id||e.id.length>200||ids.has(e.id)||typeof e.closed!=='boolean'||e.closed===closed||!Number.isSafeInteger(e.at))throw new Error('SALARY_MONTH_HISTORY_INVALID');
    ids.add(e.id);closed=e.closed;
  }
  if(closed!==next.closed)throw new Error('SALARY_MONTH_HISTORY_INVALID');
}
function VS_guardClosedPayrollMonth(b,existing,school){
  const current=existing&&existing.data,next=b.data||{};
  const months=[...new Set([current&&current.month,next.month].filter(v=>typeof v==='string'&&v))];
  if(!months.length)return;
  const controls=VS_managedSheet('school_settings');
  for(const month of months){
    const control=VS_sheetItem(controls,'payroll_month_'+month);
    if(!control)continue;
    if(control.schoolId!==school||control.data.month!==month)throw new Error('SALARY_MONTH_CONTROL_INVALID');
    if(control.data.closed!==true)continue;
    if(b.operation==='delete'||!current||current._syncDeleted===true)throw new Error('SALARY_MONTH_CLOSED');
    const allowed=new Set(current.netPaise===undefined?['updatedAt']:['payments','paidPaise','balancePaise','status','updatedAt','salaryLocked','salaryLockHistory']);
    const frozen=row=>Object.fromEntries(Object.entries(row).filter(([k])=>!allowed.has(k)&&!k.startsWith('_sync')));
    if(VS_layoutHash(frozen(current))!==VS_layoutHash(frozen(next)))throw new Error('SALARY_MONTH_CLOSED');
  }
}
function VS_validatePayrollLeave(b,existing,school){
  const current=existing&&existing.data,next=b.data;
  if(b.operation==='delete'||!next||next._syncDeleted===true)throw new Error('SALARY_LEAVE_HISTORY_IMMUTABLE');
  const staffId=next.staffId,month=next.month;
  if(typeof staffId!=='string'||!staffId||typeof month!=='string'||!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)||
    b.id!=='payroll_leave_'+VS_payrollIdentityHash(JSON.stringify([staffId,month]))||current&&(current.staffId!==staffId||current.month!==month))throw new Error('SALARY_LEAVE_IDENTITY');
  const settings=VS_managedSheet('school_settings'),control=VS_sheetItem(settings,'payroll_month_'+month);
  if(control&&(control.schoolId!==school||control.data.month!==month||control.data.closed===true))throw new Error('SALARY_MONTH_CLOSED');
  let owner;
  if(staffId.startsWith('teacher:')){
    const item=VS_sheetItem(VS_managedSheet('teachers_directory'),staffId.slice(8));
    owner=item&&item.schoolId===school?item.data:null;
  }else{
    const item=VS_sheetItem(settings,'staff_payroll_directory');
    const staff=item&&item.schoolId===school&&Array.isArray(item.data.staff)?item.data.staff.filter(x=>x.id===staffId):[];
    owner=staff.length===1?staff[0]:null;
  }
  if(!owner||owner.active===false||owner.inactive===true||owner.deleted===true||owner._syncDeleted===true)throw new Error('SALARY_LEAVE_OWNER_RETIRED');
  const before=current&&current.events||[],after=next.events;
  if(!Array.isArray(before)||!Array.isArray(after)||after.length<before.length||before.some((e,i)=>VS_layoutHash(e)!==VS_layoutHash(after[i])))throw new Error('SALARY_LEAVE_HISTORY_IMMUTABLE');
  const ids=new Set(),days=new Map();
  for(const e of after){
    if(!e||typeof e.id!=='string'||!e.id||e.id.length>200||ids.has(e.id)||typeof e.date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(e.date)||
      !e.date.startsWith(month+'-')||!Number.isFinite(Date.parse(e.date))||new Date(e.date).toISOString().slice(0,10)!==e.date||
      !['paid','unpaid','cancelled'].includes(e.kind)||days.get(e.date)===e.kind||e.kind==='cancelled'&&!days.has(e.date)||
      typeof e.reason!=='string'||!e.reason.trim()||e.reason.length>500||!Number.isSafeInteger(e.at))throw new Error('SALARY_LEAVE_EVENT_INVALID');
    ids.add(e.id);days.set(e.date,e.kind);
  }
}
function VS_payrollIdentityHash(value){return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,String(value),Utilities.Charset.UTF_8).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');}
function VS_validatePayrollAdvance(b,existing,school){
  const current=existing&&existing.data;
  if(b.operation==='delete'||!b.data||b.data._syncDeleted===true)throw new Error('SALARY_ADVANCE_HISTORY_IMMUTABLE');
  const next=b.data,staffId=next.staffId;
  if(typeof staffId!=='string'||!staffId||b.id!=='payroll_advance_'+VS_payrollIdentityHash(staffId)||current&&current.staffId!==staffId)throw new Error('SALARY_ADVANCE_OWNER_IMMUTABLE');
  const events=v=>{if(v===undefined||v===null)return [];if(!Array.isArray(v)||v.some(e=>!e||typeof e!=='object'||Array.isArray(e)))throw new Error('SALARY_ADVANCE_EVENT_INVALID');return v;};
  const before=events(current&&current.events),after=events(next.events);
  if(after.length<before.length||before.some((e,i)=>VS_layoutHash(e)!==VS_layoutHash(after[i])))throw new Error('SALARY_ADVANCE_HISTORY_IMMUTABLE');
  let balance=0;const ids=new Set();
  for(const e of after){
    if(typeof e.id!=='string'||!e.id||e.id.length>200||ids.has(e.id)||!Number.isSafeInteger(e.amountPaise)||e.amountPaise<=0||typeof e.reference!=='string'||!e.reference.trim()||e.reference.length>500||!Number.isSafeInteger(e.recordedAt))throw new Error('SALARY_ADVANCE_EVENT_INVALID');
    ids.add(e.id);
    if(e.type==='advance'||e.type==='loan')balance+=e.amountPaise;
    else if(e.type==='repayment')balance-=e.amountPaise;
    else throw new Error('SALARY_ADVANCE_EVENT_INVALID');
    if(!Number.isSafeInteger(balance)||balance<0)throw new Error('SALARY_ADVANCE_BALANCE_MISMATCH');
  }
  if(balance!==next.balancePaise)throw new Error('SALARY_ADVANCE_BALANCE_MISMATCH');
  if(!current||after.slice(before.length).some(e=>e.type!=='repayment')){
    let owner;
    if(staffId.startsWith('teacher:')){
      const item=VS_sheetItem(VS_managedSheet('teachers_directory'),staffId.slice(8));
      owner=item&&item.schoolId===school?item.data:null;
    }else{
      const item=VS_sheetItem(VS_managedSheet('school_settings'),'staff_payroll_directory');
      const staff=item&&item.schoolId===school&&Array.isArray(item.data.staff)?item.data.staff.filter(x=>x.id===staffId):[];
      owner=staff.length===1?staff[0]:null;
    }
    if(!owner||owner.active===false||owner.inactive===true||owner.deleted===true||owner._syncDeleted===true)throw new Error('SALARY_ADVANCE_OWNER_RETIRED');
  }
}
// New paired links may enter the signed Drive path only from the verified
// native backup job. Ordinary salary/advance writes keep original links.
function VS_validatePayrollRecoveryBackup(b,existing,school){
  const prior=existing&&existing.data||{},next=b.data||{};
  const list=v=>{if(v===undefined||v===null)return [];if(!Array.isArray(v)||v.some(e=>!e||typeof e!=='object'||Array.isArray(e)))throw new Error('PAYROLL_RECOVERY_HISTORY_INVALID');return v;};
  const bound=b.payrollRecoveryVersion===1&&typeof b.payrollRecoveryBundleId==='string'&&/^[A-Za-z0-9_-]{16,100}$/.test(b.payrollRecoveryBundleId);
  const append=(before,after)=>{if(after.length<before.length||before.some((e,i)=>VS_layoutHash(e)!==VS_layoutHash(after[i])))throw new Error('PAYROLL_RECOVERY_HISTORY_IMMUTABLE');};
  const linked=e=>Object.prototype.hasOwnProperty.call(e,'salaryRecoveryId');
  const positive=v=>Number.isSafeInteger(v)&&v>0;
  if(b.collection==='teacher_salary'){
    const before=list(prior.advanceRecoveries),after=list(next.advanceRecoveries);
    append(before,after);
    let recovered=0;const ids=new Set();
    for(const link of after){
      if(typeof link.id!=='string'||!link.id||ids.has(link.id)||!positive(link.amountPaise)||
         link.salaryId!==b.id||link.month!==next.month||typeof next.staffId!=='string'||
         link.advanceId!=='payroll_advance_'+VS_payrollIdentityHash(next.staffId)||typeof link.reference!=='string'||!link.reference.trim()||
         !Number.isSafeInteger(link.at))throw new Error('PAYROLL_RECOVERY_LINK_INVALID');
      ids.add(link.id);recovered+=link.amountPaise;
    }
    if(after.length&&(!Number.isSafeInteger(recovered)||!Number.isSafeInteger(next.deductionPaise)||
       next.deductionPaise<recovered+(next.attendanceAdjustment?.amountPaise||0)))throw new Error('PAYROLL_RECOVERY_DEDUCTION_IMMUTABLE');
    if(after.length>before.length){
      if(!bound||!existing||b.operation!=='write'||after.length!==before.length+1)throw new Error('PAYROLL_RECOVERY_PAIRED_BACKUP_REQUIRED');
      const e=after[after.length-1],item=VS_sheetItem(VS_managedSheet('school_settings'),e.advanceId),advance=item&&item.data;
      if(!item||item.schoolId!==school||!advance||advance._syncDeleted===true||advance.staffId!==next.staffId||
         !Number.isSafeInteger(advance.balancePaise)||advance.balancePaise<e.amountPaise||list(advance.events).some(x=>x.id===e.id)||
         next.paidPaise!==prior.paidPaise||next.netPaise!==prior.netPaise-e.amountPaise||
         next.deductionPaise!==prior.deductionPaise+e.amountPaise)throw new Error('PAYROLL_RECOVERY_COUNTERPART_MISMATCH');
    }
  }else{
    const before=list(prior.events).filter(linked),after=list(next.events).filter(linked);
    append(before,after);
    if(after.length>before.length){
      if(!bound||!existing||b.operation!=='write'||after.length!==before.length+1)throw new Error('PAYROLL_RECOVERY_PAIRED_BACKUP_REQUIRED');
      const e=after[after.length-1],item=typeof e.salaryId==='string'&&VS_sheetItem(VS_managedSheet('teacher_salary'),e.salaryId),salary=item&&item.data;
      if(!item||item.schoolId!==school||!salary||salary._syncDeleted===true||salary.staffId!==next.staffId||
         e.type!=='repayment'||e.salaryRecoveryId!==e.id||!positive(e.amountPaise)||
         next.balancePaise!==prior.balancePaise-e.amountPaise||
         list(salary.advanceRecoveries).filter(link=>link.id===e.id&&link.salaryId===e.salaryId&&link.advanceId===b.id&&
          link.month===e.month&&link.amountPaise===e.amountPaise&&link.reference===e.reference&&link.at===e.recordedAt).length!==1)
        throw new Error('PAYROLL_RECOVERY_COUNTERPART_MISMATCH');
    }
  }
}
function VS_validateSalaryLedger(current,next,operation){
  const fail=code=>{throw new Error(code);};
  const paise=v=>{if(!Number.isSafeInteger(v)||v<0)fail('SALARY_INVALID_AMOUNT');return v;};
  const events=v=>{if(v===undefined||v===null)return [];if(!Array.isArray(v)||v.some(e=>!e||typeof e!=='object'||Array.isArray(e)))fail('SALARY_INVALID_HISTORY');return v;};
  const canon=v=>Array.isArray(v)?'['+v.map(canon).join(',')+']':v&&typeof v==='object'?'{'+Object.keys(v).sort().map(k=>JSON.stringify(k)+':'+canon(v[k])).join(',')+'}':JSON.stringify(v)??'null';
  const append=(old,next)=>{if(next.length<old.length||old.some((e,i)=>canon(e)!==canon(next[i])))fail('SALARY_HISTORY_IMMUTABLE');};
  const validId=v=>typeof v==='string'&&v.length>0&&v.length<=200;
  const sum=row=>{
    const effective=new Map(),original=new Map(),ids=new Set();
    for(const p of events(row.payments)){
      if(!validId(p.id)||ids.has(p.id))fail('SALARY_DUPLICATE_EVENT');
      const n=paise(p.amountPaise);if(!n)fail('SALARY_INVALID_AMOUNT');
      ids.add(p.id);effective.set(p.id,n);original.set(p.id,n);
    }
    for(const c of events(row.paymentCorrections)){
      if(!validId(c.id)||ids.has(c.id)||!validId(c.paymentId)||!effective.has(c.paymentId))fail('SALARY_INVALID_CORRECTION');
      const before=paise(c.previousPaise),after=paise(c.correctedPaise);
      if(before!==effective.get(c.paymentId)||before===after||c.originalPaise!==original.get(c.paymentId)||c.differencePaise!==after-before)fail('SALARY_INVALID_CORRECTION');
      ids.add(c.id);effective.set(c.paymentId,after);
    }
    return paise([...effective.values()].reduce((a,b)=>a+b,0));
  };
  const prior=current&&!current._syncDeleted?current:null;
  if(operation==='delete'){
    if(prior&&prior.netPaise!==undefined&&(Number(prior.paidPaise??0)>0||prior.salaryLocked===true||events(prior.salaryLockHistory).length||events(prior.payments).length||events(prior.paymentCorrections).length))fail('SALARY_HISTORY_IMMUTABLE');
    return;
  }
  if(next.netPaise===undefined){if(prior&&prior.netPaise!==undefined)fail('SALARY_SCHEMA_DOWNGRADE');return;}
  const net=paise(next.netPaise),paid=paise(next.paidPaise),balance=paise(next.balancePaise===undefined&&(!prior||prior.balancePaise===undefined)?net-paid:next.balancePaise);
  if(paid>net||balance!==net-paid)fail('SALARY_BALANCE_MISMATCH');
  if(next.status!==(paid===net?'Paid':paid===0?'Pending':'Part paid'))fail('SALARY_STATUS_MISMATCH');
  if(next.amount!==undefined&&(typeof next.amount!=='number'||Math.round(next.amount*100)!==net))fail('SALARY_NET_MISMATCH');
  const keys=['basicPaise','allowancePaise','bonusPaise','overtimePaise','deductionPaise'];
  if(keys.some(k=>next[k]!==undefined)){const a=keys.map(k=>paise(next[k]??0));if(a[0]+a[1]+a[2]+a[3]-a[4]!==net)fail('SALARY_NET_MISMATCH');}
  if(next.attendanceAdjustment!==undefined){
    const adj=next.attendanceAdjustment;
    if(!adj||typeof adj!=='object'||Array.isArray(adj)||!Array.isArray(adj.unpaidDates)||typeof adj.reason!=='string'||!adj.reason.trim())fail('SALARY_ATTENDANCE_INVALID');
    const dates=adj.unpaidDates;
    if(dates.length>31||new Set(dates).size!==dates.length||dates.some(d=>typeof d!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(d)||!d.startsWith(String(next.month)+'-')))fail('SALARY_ATTENDANCE_INVALID');
    const n=paise(adj.ratePaise)*dates.length;
    if((dates.length>0&&n===0)||n!==adj.amountPaise||n>paise(next.deductionPaise))fail('SALARY_ATTENDANCE_INVALID');
  }
  if(prior&&prior.month!==undefined&&prior.month!==next.month)fail('SALARY_MONTH_IMMUTABLE');
  append(events(prior&&prior.payments),events(next.payments));
  append(events(prior&&prior.paymentCorrections),events(next.paymentCorrections));
  const oldLocks=events(prior&&prior.salaryLockHistory),newLocks=events(next.salaryLockHistory);
  append(oldLocks,newLocks);
  let locked=!!(prior&&prior.salaryLocked===true);
  for(const entry of newLocks.slice(oldLocks.length)){
    if(!validId(entry.id)||typeof entry.locked!=='boolean'||entry.locked===locked||!Number.isSafeInteger(entry.at))fail('SALARY_LOCK_HISTORY_INVALID');
    locked=entry.locked;
  }
  if(locked!==(next.salaryLocked===true))fail('SALARY_LOCK_HISTORY_INVALID');
  if(prior&&prior.salaryLocked===true&&(keys.concat(['netPaise','amount']).some(k=>prior[k]!==next[k])||canon(prior.paymentCorrections??[])!==canon(next.paymentCorrections??[])||canon(prior.attendanceAdjustment??null)!==canon(next.attendanceAdjustment??null)))fail('SALARY_LOCKED');
  let opening=0;
  if(prior){const priorPaid=prior.paidPaise!==undefined?paise(prior.paidPaise):String(prior.status).toLowerCase()==='paid'?paise(prior.netPaise??Math.round(Number(prior.amount??0)*100)):0;opening=priorPaid-sum(prior);}
  if(opening<0||paid!==opening+sum(next))fail('SALARY_PAYMENT_TOTAL_MISMATCH');
}

function VS_managedRecordUnlocked(b,readContext) {
  if(b.operation==='read'&&b.knownRecordRevisions!==undefined)return VS_managedIncrementalRecords(b,readContext);
  const store=VS_managedSheet(b.collection,readContext), school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  if(b.operation==='read' && b.syncProtocol===2 && b.id!==undefined) {
    if(typeof b.id!=='string'||!/^[^/]{1,200}$/.test(b.id)||b.id==='.'||b.id==='..')throw new Error('Invalid record ID');
    const item=VS_sheetItem(store,b.id),records=Object.create(null),head=VS_sheetLifecycleEnabled()?VS_recordHead(b.collection,b.id):null;
    if(!item&&head&&!head.head.deleted)throw new Error('Verified local Sheet recovery required before editing');
    if(item){if(item.schoolId!==school||item.id!==b.id)throw new Error('Foreign school record');if(head&&VS_layoutHash(item.data)!==head.head.payloadHash)throw new Error('External Sheet edit requires review');records[b.id]=item.data;}
    else if(head&&head.head.deleted)records[b.id]={schoolId:school,_syncDeleted:true,_syncRevision:head.head.revision,_syncDeletedOwner:head.head.generation};
    return {records:records,pointRead:true,syncProtocol:2,collectionRevision:PropertiesService.getScriptProperties().getProperty('VS_RECORD_REV_'+b.collection)||'legacy'};
  }
  if(b.operation==='read') {
    VS_recoverMissingBackupRows(b.collection,store);
    VS_refreshStudentReadable(store);
    VS_refreshRecordReadable(store);
    const revision=PropertiesService.getScriptProperties().getProperty('VS_RECORD_REV_'+b.collection)||'legacy';
    const all=VS_sheetRecords(store);VS_seedRecordHeads(store,all,readContext);const missingRecords=VS_missingRecordHeads(store,all,readContext),records=Object.create(null);
    missingRecords.filter(h=>h.deleted).forEach(h=>{all[h.id]={schoolId:school,_syncDeleted:true,_syncRevision:h.revision,...(h.generation?{_syncDeletedOwner:h.generation}:{}),_syncRetiredStudentGenerations:h.retiredGenerations||[]};});
    if(b.syncProtocol===2 && b.knownRevision===revision&&!missingRecords.length)return {records:{},unchanged:true,collectionRevision:revision,syncProtocol:2};Object.keys(all).forEach(id=>{if(b.syncProtocol===2||!all[id]._syncDeleted)records[id]=all[id];});
    return {records:records,collectionRevision:revision,syncProtocol:2,...(missingRecords.some(h=>!h.deleted)?{missingRecords:missingRecords.filter(h=>!h.deleted)}:{})};
  }
  if(!/^[^/]{1,200}$/.test(b.id||'')||b.id==='.'||b.id==='..')throw new Error('Invalid record ID');
  if(b.operation==='recover')return VS_recoverSheetRecord(b,store);
  let existing=VS_sheetItem(store,b.id);
  const lockedLookup=!store.json&&!store.partitions?{store:store,id:b.id,item:existing}:undefined;
  const retained=VS_sheetLifecycleEnabled()?VS_recordHead(b.collection,b.id):null;
  if(!existing&&retained){const h=retained.head;existing={id:b.id,schoolId:school,data:{schoolId:school,_syncRevision:h.revision,_syncOperationId:h.operationId,_syncRequestHash:h.requestHash,...(h.deleted?{_syncDeleted:true,_syncDeletedOwner:h.generation,_syncRetiredStudentGenerations:h.retiredGenerations||[]}:{})}};
    if(!h.deleted)throw new Error('Verified local Sheet recovery required before editing');}
  const wireHash=VS_layoutHash(VS_syncRequestShape(b));
  if(b.deleteEverywhereVersion===1)return VS_deleteEverywhere(b,store,existing,wireHash);
  if(existing&&existing.data._syncErasePlan&&!existing.data._syncErasePlan.complete&&b.operation==='write')throw new Error('Delete everywhere cleanup pending');
  // Only an identical authenticated full snapshot can repair a lost-ACK head.
  const provenFullReplay=existing&&b.operation==='write'&&!(b.data&&b.data._syncFieldPatch)&&
    existing.data._syncOperationId===b.operationId&&existing.data._syncRequestHash===wireHash&&
    VS_layoutHash(VS_syncRequestShape({operation:'write',data:existing.data}))===wireHash;
  if(existing&&retained&&VS_layoutHash(existing.data)!==retained.head.payloadHash&&!provenFullReplay)throw new Error('External Sheet edit requires review');
  const patchReplay=b.operation==='write'&&b.syncProtocol===2&&typeof b.expectedRecordRevision==='string'&&b.data&&b.data.schoolId===school&&b.data._syncFieldPatch&&existing&&existing.schoolId===school&&existing.id===b.id&&existing.data._syncOperationId===b.operationId;
  if(patchReplay) {
    if(existing.data._syncRequestHash!==wireHash)throw new Error('Sync operation ID conflict');
    return {recordRevision:existing.data._syncRevision,syncProtocol:2,record:Object.assign({id:b.id},existing.data)};
  }
  const patched=VS_applyFieldPatch(b,existing,school);
  if(patched)b=Object.assign({},b,{data:patched});
  const file=existing;
  if(existing&&b.createOnly===true){VS_recordJsonBackup(store,existing);return {skipped:true};}
  if(existing&&(existing.schoolId!==school||existing.id!==b.id))throw new Error('Foreign school record');
  if(b.operation==='write' && b.collection==='school_config' && b.id==='school_profile_cache') {
    const core=['schoolName','principalName','schoolContactNo'];
    const empty=v=>v===undefined||v===null||String(v).trim()==='';
    if(core.every(k=>empty((b.data||{})[k])))throw new Error('Blank school profile blocked');
    if(existing && core.some(k=>!empty(existing.data[k])&&empty((b.data||{})[k])))
      throw new Error('Empty school profile overwrite blocked');
  }
  // A lost response may replay an already committed legacy document write.
  // Only identical, live, same-school content is a receipt; never rebase a stale edit.
  if(b.collection==='documents' && b.operation==='write' && b.syncProtocol!==2 &&
      existing && !existing.data._syncOperationId && !existing.data._syncDeleted &&
      b.data && b.data.schoolId===school && typeof b.data.documentRevision==='string' &&
      b.data.documentRevision.length>0 && b.data.documentRevision===existing.data.documentRevision &&
      VS_layoutHash(VS_syncRequestShape(b))===VS_layoutHash(VS_syncRequestShape({operation:'write',data:existing.data}))) {
    VS_saveRecordHead(store,existing);if(existing.row){VS_refreshStudentReadable(store,existing,existing.row);VS_refreshRecordReadable(store,existing,existing.row);}VS_recordJsonBackup(store,existing);return {recordRevision:existing.data._syncRevision,syncProtocol:2};
  }
  if(b.syncProtocol!==2 && existing&&existing.data._syncOperationId)throw new Error('Record revision conflict');
  if(b.syncProtocol===2){
    if(!/^[A-Za-z0-9_-]{16,100}$/.test(b.operationId||'')||typeof b.expectedRecordRevision!=='string')throw new Error('Invalid sync operation');
    if(existing&&existing.data._syncOperationId===b.operationId){
      const digest=wireHash;
      const original=existing.data._syncRequestHash||VS_layoutHash(VS_syncRequestShape({operation:existing.data._syncDeleted?'delete':'write',data:existing.data}));
      if(digest!==original)throw new Error('Sync operation ID conflict');
      VS_saveRecordHead(store,existing);if(existing.row){VS_refreshStudentReadable(store,existing,existing.row);VS_refreshRecordReadable(store,existing,existing.row);}VS_recordJsonBackup(store,existing);return {recordRevision:existing.data._syncRevision,syncProtocol:2,...(b.operation==='write'?{record:Object.assign({id:b.id},existing.data)}:{}),fileCleanup:existing.data._syncDeleted?VS_managedDeletedFile(store,b.id,existing.data):undefined};
    }
    const replacement=VS_sheetLifecycleEnabled()&&b.collection==='students_directory'&&b.operation==='write'&&existing&&b.data&&/^p-[a-f0-9]{32,64}$/.test(b.data.mobileStableId||'')&&b.data.mobileStableId!==b.data.replacesStudentGeneration&&b.data.replacesStudentGeneration===(existing.data._syncDeleted?existing.data._syncDeletedOwner:VS_studentGeneration(existing.data,b.id));
    const childReplacement=VS_reusableStudentChild(b,existing);
    const sameDeletion=VS_sheetLifecycleEnabled()&&b.collection==='students_directory'&&b.operation==='delete'&&existing&&typeof b.deletedStudentGeneration==='string'&&b.deletedStudentGeneration===(existing.data._syncDeleted?existing.data._syncDeletedOwner:VS_studentGeneration(existing.data,b.id));
    // Independent devices may delete the same record from an older revision.
    // The authoritative tombstone already fulfils that intent. Never rebase a
    // stale delete onto a live (possibly restored/new-generation) record.
    const alreadyDeleted=b.operation==='delete'&&existing&&existing.data._syncDeleted===true;
    if((existing&&existing.data._syncRevision||'')!==b.expectedRecordRevision&&!replacement&&!sameDeletion&&!childReplacement&&!alreadyDeleted&&!patched)throw new Error('Record revision conflict');
    if(b.operation==='write'&&['students_directory','teachers_directory'].includes(b.collection))VS_validatePersonContactFields(b.collection,existing&&existing.data,b.data||{});
    if(replacement&&!existing.data._syncDeleted){VS_deleteStudentOwnedRecords(b.id,existing.data,b.operationId,b.data);}
  }

  if(b.collection==='documents' && (b.expectedRevision!==undefined || file)) {
    const current=existing;
    if(current&&(current.schoolId!==school||current.id!==b.id))throw new Error('Foreign document record');
    const revision=current&&current.data.documentRevision||'';
    if(b.expectedRevision!==undefined) {
      if(typeof b.expectedRevision!=='string'||b.expectedRevision!==revision ||
         (!revision&&current&&b.expectedUploadedAt!==undefined&&b.expectedUploadedAt!==current.data.uploadedAt))throw new Error('Newer cloud document retained; resolve version conflict');
    } else if(revision) throw new Error('Versioned document requires a matching revision');
  }
  if(b.operation==='write' && existing && existing.data._syncDeleted && !VS_reusableStudentChild(b,existing) && !(b.syncProtocol===2&&b.expectedRecordRevision===existing.data._syncRevision&&b.data&&(b.data._syncRecreatesDeletedRevision===existing.data._syncRevision||b.data._syncRecreatesDeletedOperationId&&b.data._syncRecreatesDeletedOperationId===existing.data._syncOperationId)&&b.collection!=='students_directory') && !(VS_sheetLifecycleEnabled()&&b.collection==='students_directory'&&b.syncProtocol===2&&/^p-[a-f0-9]{32,64}$/.test(b.data&&b.data.mobileStableId||'')&&b.data.mobileStableId!==existing.data._syncDeletedOwner&&(b.expectedRecordRevision===existing.data._syncRevision||b.data.replacesStudentGeneration===existing.data._syncDeletedOwner)))throw new Error('Record revision conflict');
  if(b.collection==='school_settings'&&String(b.id||'').startsWith('promotion_event_')&&b.operation==='delete')
    throw new Error('Promotion audit events are immutable');
  if(b.collection==='teacher_salary'&&(b.operation==='write'||b.operation==='delete')){
    VS_guardClosedPayrollMonth(b,existing,school);
    VS_validateSalaryLedger(existing&&existing.data,b.data||{},b.operation);
    VS_validatePayrollRecoveryBackup(b,existing,school);
  }
  if(b.collection==='school_settings'&&b.id.startsWith('payroll_month_'))VS_validatePayrollMonth(b,existing);
  if(b.collection==='school_settings'&&b.id.startsWith('payroll_advance_')){VS_validatePayrollAdvance(b,existing,school);VS_validatePayrollRecoveryBackup(b,existing,school);}
  if(b.collection==='school_settings'&&b.id.startsWith('payroll_leave_'))VS_validatePayrollLeave(b,existing,school);
  if(b.operation==='delete'){
    if(VS_recycleEnabled()&&b.syncProtocol!==2)throw new Error('Invalid sync operation');
    if(existing&&existing.data._syncDeleted){VS_saveRecordHead(store,existing);if(existing.row){VS_refreshStudentReadable(store,existing,existing.row);VS_refreshRecordReadable(store,existing,existing.row);}VS_recordJsonBackup(store,existing);return {recordRevision:existing.data._syncRevision,syncProtocol:2,...(b.operation==='write'?{record:Object.assign({id:b.id},existing.data)}:{}),fileCleanup:VS_managedDeletedFile(store,b.id,existing.data)};}
    {
      const revision=Utilities.getUuid(),data={schoolId:school,_syncDeleted:true,_syncRevision:revision};
      if(b.syncProtocol===2){data._syncOperationId=b.operationId;data._syncRequestHash=wireHash;}
      if(VS_sheetLifecycleEnabled()&&b.collection==='teachers_directory'&&existing){const generation=VS_teacherGeneration(existing.data,b.id);if(b.deletedTeacherGeneration!==undefined&&b.deletedTeacherGeneration!==generation)throw new Error('Record revision conflict');VS_retireTeacherAccess(b.id,existing.data,b.operationId||revision);data._syncDeletedOwner=generation;data._syncRetiredTeacherId=existing.data.teacherId||existing.data._syncRetiredTeacherId||b.id;}
      if(VS_sheetLifecycleEnabled()&&b.collection==='school_settings'&&b.id==='staff_payroll_directory')throw new Error('Retire staff with active false; payroll identity is permanent');
      if(VS_sheetLifecycleEnabled()&&b.collection==='students_directory'&&existing){VS_deleteStudentOwnedRecords(b.id,existing.data,b.operationId||revision);data._syncDeletedOwner=VS_studentGeneration(existing.data,b.id);data._syncRetiredStudentGenerations=[...new Set([...(existing.data._syncRetiredStudentGenerations||[]),data._syncDeletedOwner])];}
      if(VS_sheetLifecycleEnabled()&&existing&&existing.data.personId)data._syncDeletedOwner=existing.data.personId;
      if(b.collection==='documents' && existing){data.documentRevision=existing.data.documentRevision||'';const fileId=existing.data._syncDeletedFileId||existing.data.fileId;if(fileId)data._syncDeletedFileId=fileId;}
      if(VS_recycleEnabled()&&existing&&!(VS_sheetLifecycleEnabled()&&b.collection==='students_directory')){const saved=VS_recycleSnapshot(b.collection,b.id,existing,revision);data._syncRecycleFileId=saved.fileId;data._syncRecycleUntil=saved.recoverUntil;}
      PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+b.collection,Utilities.getUuid());
      VS_sheetPut(store,{id:b.id,schoolId:school,data:data},lockedLookup);
      return {recordRevision:revision,syncProtocol:2,fileCleanup:VS_managedDeletedFile(store,b.id,data)};
    }

  }
  if(b.collection==='school_settings'&&String(b.id||'').startsWith('promotion_event_')){
    if(b.operation!=='write'||!b.data||existing&&existing.data||
       !['RETAINED','PROMOTED','FORCE_PROMOTED','GRADUATED'].includes(b.data.movement)||
       b.id!=='promotion_event_'+b.data.examId+'_'+b.data.studentId+'_'+b.data.movement||
       b.data.schoolId!==school||typeof b.data.at!=='number'||!Number.isFinite(b.data.at))
      throw new Error('Promotion audit event requires immutable school ownership');
  }
  if(b.operation!=='write'||!b.data||b.data.schoolId!==school)throw new Error('Invalid school record');
  if(b.syncProtocol!==2&&['students_directory','teachers_directory'].includes(b.collection))VS_validatePersonContactFields(b.collection,existing&&existing.data,b.data);
  VS_validateScanQuota(store,b,existing,school);
  if(VS_sheetLifecycleEnabled()&&b.collection==='teachers_directory')VS_validateTeacherPayrollIdentity(b.id,b.data);
  if(VS_sheetLifecycleEnabled()&&b.collection==='teacher_salary'&&existing&&!existing.data._syncDeleted){for(const key of ['teacherId','personId','staffId','employeeId'])if(existing.data[key]!=null&&b.data[key]!==existing.data[key]){const directory=key==='employeeId'&&!String(existing.data.employeeId||'').trim()&&existing.data.staffId===b.data.staffId?VS_sheetItem(VS_managedSheet('school_settings'),'staff_payroll_directory'):null;const enrolled=directory&&(directory.data.staff||[]).some(row=>row.id===existing.data.staffId&&row.employeeId===b.data.employeeId);if(!enrolled)throw new Error('Payroll history owner is immutable');}}
  if(VS_sheetLifecycleEnabled()&&b.collection==='teachers_directory'&&existing){const old=existing.data,next=b.data;if((old.teacherId||old._syncRetiredTeacherId||b.id)!==(next.teacherId||b.id)||VS_teacherGeneration(old,b.id)!==VS_teacherGeneration(next,b.id))throw new Error('Teacher identity reassignment requires review');if(next.active===false)VS_retireTeacherAccess(b.id,old,b.operationId||Utilities.getUuid());}
  if(VS_sheetLifecycleEnabled()&&b.collection==='school_settings'&&b.id==='staff_payroll_directory')VS_validateStaffPayrollDirectory(b.data,existing);
  if(VS_sheetLifecycleEnabled()&&b.collection!=='teachers_directory')VS_guardTeacherDependent(b,existing);
  if(VS_sheetLifecycleEnabled()&&b.collection==='students_directory'&&existing&&!existing.data._syncDeleted&&existing.data.mobileStableId&&b.data.mobileStableId!==existing.data.mobileStableId&&b.data.replacesStudentGeneration!==existing.data.mobileStableId)throw new Error('Record revision conflict');
  if(VS_sheetLifecycleEnabled()&&b.collection!=='students_directory'&&b.data.personId&&b.data.studentId){
    const parentStore=VS_managedSheet('students_directory'),parent=VS_sheetItem(parentStore,b.data.studentId),head=VS_recordHead('students_directory',b.data.studentId);
    const known=parent?parent.data:head?{_syncDeleted:head.head.deleted,mobileStableId:head.head.generation,_syncDeletedOwner:head.head.generation,_syncRetiredStudentGenerations:head.head.retiredGenerations||[]}:null;
    if(known&&known._syncDeleted){if(b.data.personId===known._syncDeletedOwner||(known._syncRetiredStudentGenerations||[]).indexOf(b.data.personId)>=0)throw new Error('Student generation was deleted; stale child rejected');throw new Error('New student parent must sync first');}
    if(known&&known.mobileStableId&&known.mobileStableId!==b.data.personId)throw new Error('Student generation was deleted; stale child rejected');
  }
  if(b.collection==='students_directory')VS_guardFinalPromotion(b,existing,school);
  const studentUniquenessScope=b.collection==='students_directory'?VS_studentUnique(store,b.id,b.data,existing):undefined;
  const generation=b.collection!=='students_directory'&&existing&&!existing.data._syncDeleted&&existing.data._syncRecreatesDeletedRevision;
  if(generation&&b.data._syncRecreatesDeletedRevision&&b.data._syncRecreatesDeletedRevision!==generation)throw new Error('Record revision conflict');
  const revision=Utilities.getUuid(),data=Object.assign({},b.data);
  if(generation)data._syncRecreatesDeletedRevision=generation;
  Object.keys(data).filter(k=>k.indexOf('_syncRecycle')===0).forEach(k=>delete data[k]);
  delete data._syncDeleted;delete data._syncOperationId;delete data._syncRevision;
  data._syncRevision=revision;
  if(['documents','backups'].indexOf(b.collection)<0)data._syncFieldRevisions=VS_nextFieldRevisions(existing&&existing.data,data,revision);
  if(b.syncProtocol===2){data._syncOperationId=b.operationId;data._syncRequestHash=wireHash;}
  if(VS_sheetLifecycleEnabled()&&b.collection==='students_directory'){
    delete data._syncRetiredStudentGenerations;delete data._syncDeletedOwner;
    if(existing){const retired=[...new Set([...(existing.data._syncRetiredStudentGenerations||[]),...(existing.data._syncDeleted?[existing.data._syncDeletedOwner]:b.data.replacesStudentGeneration?[b.data.replacesStudentGeneration]:[])].filter(v=>typeof v==='string'&&v))];if(retired.length)data._syncRetiredStudentGenerations=retired;}
  }
  delete data._syncDeletedFileId;delete data._syncFileCleanupComplete;
  const text=JSON.stringify({id:b.id,schoolId:school,data:data});if(text.length>512*1024)throw new Error('Record too large; upload files separately');
  PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+b.collection,Utilities.getUuid());VS_sheetPut(store,{id:b.id,schoolId:school,data:data},lockedLookup);return {recordRevision:revision,syncProtocol:2,record:Object.assign({id:b.id},data),studentUniquenessScope:studentUniquenessScope};
}
/** Opt-in recovery proof for isolated TEST. Financial/document rows require review. */
function VS_enableTestBackupRecovery() {
  const p=PropertiesService.getScriptProperties();
  if(p.getProperty('VS_MANAGED_SCHOOL_ID')!=='vs-db8afb01a3be46a983c8284714d06e5d')throw new Error('Isolated TEST backup authorization required');
  VS_managedRoot();p.setProperty('VS_TEST_BACKUP_RECOVERY','1');
  const result={success:true,recordBackupVersion:4,financialRecoveryAutomatic:false};
  if(typeof console!=='undefined')console.log(JSON.stringify(result));return result;
}
function VS_testBackupRecoveryEnabled() {
  const p=PropertiesService.getScriptProperties();return p.getProperty('VS_MANAGED_SCHOOL_ID')==='vs-db8afb01a3be46a983c8284714d06e5d'&&p.getProperty('VS_TEST_BACKUP_RECOVERY')==='1';
}
function VS_verifiedRecordBackup(fileId) {
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  if(VS_BACKUP_READ_CACHE&&VS_BACKUP_READ_CACHE.school===school&&VS_BACKUP_READ_CACHE.id===fileId)return VS_BACKUP_READ_CACHE.backup;
  const file=VS_managedFile(fileId);
  if(file.getSize()>20*1024*1024)throw new Error('Backup exceeds verification limit');
  const text=file.getBlob().getDataAsString(),digest=VS_layoutHash(text);
  if(file.getDescription()!=='VIDYA_RECORD_BACKUP:'+school+':'+digest)throw new Error('Backup integrity requires review');
  const backup=JSON.parse(text);
  if(backup.schemaVersion!==4||backup.schoolId!==school||!backup.records||!backup.collectionRevisions)throw new Error('Foreign or unsupported backup');
  Object.keys(backup.records).forEach(col=>{VS_validateManagedCollection(col);Object.keys(backup.records[col]).forEach(id=>{
    const data=backup.records[col][id];if(!/^[^/]{1,200}$/.test(id)||id==='.'||id==='..'||!data||data.schoolId!==school||typeof data._syncRevision!=='string')throw new Error('Backup record requires review');
  });});VS_BACKUP_READ_CACHE={school:school,id:fileId,backup:backup};return backup;
}
function VS_createVerifiedRecordBackup() {
  if(!VS_testBackupRecoveryEnabled())throw new Error('Isolated TEST backup authorization required');
  VS_BACKUP_READ_CACHE=null;
  const p=PropertiesService.getScriptProperties(),records={},heads={},properties=p.getProperties();
  if(properties.VS_LAST_VERIFIED_RECORD_BACKUP){try{VS_verifiedRecordBackup(properties.VS_LAST_VERIFIED_RECORD_BACKUP);}catch(_){/* Invalid prior backup does not block a fresh verified capture. */}}
  const collections=VS_LAYOUT_COLLECTIONS.filter(col=>properties['VS_RECORD_REV_'+col]);
  // Release the school lock between collections. A busy school invalidates this
  // snapshot instead of blocking normal sync for the whole backup duration.
  collections.forEach(col=>{
    const lock=LockService.getScriptLock();lock.waitLock(30000);
    try{const result=VS_managedRecordUnlocked({collection:col,operation:'read',syncProtocol:2});records[col]=result.records;heads[col]=result.collectionRevision;}
    finally{lock.releaseLock();}
  });
  const checkLock=LockService.getScriptLock();checkLock.waitLock(30000);
  try{
    const current=p.getProperties();
    if(VS_LAYOUT_COLLECTIONS.filter(col=>current['VS_RECORD_REV_'+col]).length!==collections.length||
       collections.some(col=>heads[col]!==properties['VS_RECORD_REV_'+col]||heads[col]!==current['VS_RECORD_REV_'+col]))
      throw new Error('Backup changed during capture; existing snapshot retained');
  }finally{checkLock.releaseLock();}
    const backup={schemaVersion:4,schoolId:p.getProperty('VS_MANAGED_SCHOOL_ID'),createdAt:Date.now(),records:records,collectionRevisions:heads,
      scope:'records_and_tombstones',documentBinariesIncluded:false};
    const text=JSON.stringify(backup);if(text.length>20*1024*1024)throw new Error('Backup exceeds verification limit');
    const file=VS_managedFolder(VS_managedRoot(),'Backups').createFile('Verified_Record_Backup_'+Date.now()+'.json',text,'application/json');
    file.setDescription('VIDYA_RECORD_BACKUP:'+backup.schoolId+':'+VS_layoutHash(text));
    VS_setDriveReadOnly(file,true,'Managed by Vidya Saarthi');
    const readback=VS_verifiedRecordBackup(file.getId());if(JSON.stringify(readback)!==text)throw new Error('Backup verification failed');
    const commitLock=LockService.getScriptLock();commitLock.waitLock(30000);
    try{if(Number(p.getProperty('VS_LAST_VERIFIED_RECORD_BACKUP_AT')||0)<=backup.createdAt){
      p.setProperty('VS_LAST_VERIFIED_RECORD_BACKUP',file.getId());p.setProperty('VS_LAST_VERIFIED_RECORD_BACKUP_AT',String(backup.createdAt));
    }}finally{commitLock.releaseLock();}
    return {fileId:file.getId(),recordBackupVersion:4,verified:true,collections:Object.keys(records).length,documentBinariesIncluded:false};
}
function VS_recoverMissingBackupRows(collection,store,verifiedBackup) {
  if(!VS_testBackupRecoveryEnabled()||['fee_payments','fee_ledger','teacher_salary','school_expenses','documents'].includes(collection))return;
  const p=PropertiesService.getScriptProperties(),id=p.getProperty('VS_LAST_VERIFIED_RECORD_BACKUP');if(!id)return;
  let backup=verifiedBackup;try{if(!backup)backup=VS_verifiedRecordBackup(id);}catch(_){p.setProperty('VS_LAST_RECORD_RECOVERY',JSON.stringify({at:Date.now(),verified:false,needsReview:true,code:'BACKUP_INTEGRITY_UNVERIFIED'}));return;}
  const rows=backup.records[collection];
  // Any accepted cloud write since this backup invalidates automatic recovery.
  if(!rows||backup.collectionRevisions[collection]!==p.getProperty('VS_RECORD_REV_'+collection))return;
  const existing=VS_sheetRecords(store),missing=Object.keys(rows).filter(key=>!existing[key]);
  if(missing.length>100){p.setProperty('VS_LAST_RECORD_RECOVERY',JSON.stringify({at:Date.now(),verified:false,needsReview:true,code:'RECOVERY_BATCH_REVIEW_REQUIRED'}));return;}
  missing.forEach(key=>VS_sheetPut(store,{id:key,schoolId:store.school,data:rows[key]}));
  if(missing.length){p.setProperty('VS_RECORD_REV_'+collection,Utilities.getUuid());
    p.setProperty('VS_LAST_RECORD_RECOVERY',JSON.stringify({at:Date.now(),restored:missing.length,verified:true,financial:false}));}
}
/** Owner-only real-cloud rehearsal. Deletes only its own fresh disposable row,
 * after verifying the complete record backup; ordinary read then repairs it. */
function VS_testMissingRecordRecoveryRehearsal() {
  if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');
  if(!VS_testBackupRecoveryEnabled())throw new Error('Isolated TEST backup authorization required');
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  const id='recovery-rehearsal-'+Utilities.getUuid(),operation='recovery-create-'+Utilities.getUuid(),capturedAt=Date.now();
  const ack=VS_managedRecord({collection:'school_notices',operation:'write',id:id,syncProtocol:2,operationId:operation,expectedRecordRevision:'',
    data:{schoolId:school,syntheticTest:true,title:'Disposable missing-row recovery rehearsal',capturedAt:capturedAt}});
  const backup=VS_createVerifiedRecordBackup(),lock=LockService.getScriptLock();lock.waitLock(30000);
  try {
    const saved=VS_verifiedRecordBackup(backup.fileId),p=PropertiesService.getScriptProperties(),store=VS_managedSheet('school_notices'),row=VS_sheetItem(store,id);
    if(!row||row.data.syntheticTest!==true||row.data._syncRevision!==ack.recordRevision||saved.collectionRevisions.school_notices!==p.getProperty('VS_RECORD_REV_school_notices'))throw new Error('TEST rehearsal changed; no fault injected');
    store.sheet.getRange(row.row,1,1,33).setValues([Array(33).fill('')]);SpreadsheetApp.flush();
    if(VS_sheetItem(store,id))throw new Error('TEST fault injection unverified');
    const result=VS_managedRecordUnlocked({collection:'school_notices',operation:'read',syncProtocol:2,knownRevision:saved.collectionRevisions.school_notices}),restored=result.records&&result.records[id];
    if(!restored||restored._syncRevision!==ack.recordRevision||restored._syncOperationId!==operation||restored.capturedAt!==capturedAt)throw new Error('TEST recovery readback failed; verified backup retained');
    const evidence={at:Date.now(),stage:'missing_row_cloud_readback',success:true,verifiedDriveBackup:true,recordRevisionPreserved:true,operationIdentityPreserved:true,timestampPreserved:true,originalSchoolTouched:false};
    if(typeof console!=='undefined')console.log(JSON.stringify(evidence));return evidence;
  } finally {lock.releaseLock();}
}
function VS_managedFile(id) {
  const file=DriveApp.getFileById(id),root=VS_managedRoot().getId(),seen={};
  function own(folder){if(folder.getId()===root)return true;if(seen[folder.getId()])return false;seen[folder.getId()]=true;const parents=folder.getParents();while(parents.hasNext())if(own(parents.next()))return true;return false;}
  const parents=file.getParents();while(parents.hasNext())if(own(parents.next()))return file;throw new Error('Foreign school file');
}

// Read-only application-media inventory. Archives, native Google files and
// arbitrary root files are intentionally outside this declared scope.
const VS_BINARY_FOLDERS=['Files','Student_Photos','Teacher_Photos','Staff_Photos','Student_Documents','Teacher_Documents','Staff_Documents','ID_Cards','School_Assets','Other_Files'];
const VS_BINARY_MAX_BYTES=20*1024*1024;
function VS_binaryFolderAllowed(folder) {
  const root=VS_managedRoot().getId(),seen={};let visits=0;
  function walk(f) {
    const id=f.getId();if(seen[id]||++visits>250)return false;seen[id]=true;
    if(['Backups','Backup_And_Recovery','records_legacy'].indexOf(f.getName())>=0)return false;
    const parents=f.getParents();while(parents.hasNext()){
      const parent=parents.next();if(parent.getId()===root)return VS_BINARY_FOLDERS.indexOf(f.getName())>=0;
      if(walk(parent))return true;
    }return false;
  }return walk(folder);
}
function VS_binaryFile(id) {
  const file=VS_managedFile(id);if(file.isTrashed()||String(file.getMimeType()).indexOf('application/vnd.google-apps.')===0)throw new Error('Unsupported school binary');
  const parents=file.getParents();while(parents.hasNext())if(VS_binaryFolderAllowed(parents.next()))return file;
  throw new Error('School binary is outside application media');
}
function VS_binaryMetadata(file,includeBytes) {
  const size=file.getSize(),updated=file.getLastUpdated().getTime();
  if(!Number.isSafeInteger(size)||size<1||size>VS_BINARY_MAX_BYTES)throw new Error('File limit exceeded');
  const bytes=file.getBlob().getBytes();if(bytes.length!==size||file.getSize()!==size||file.getLastUpdated().getTime()!==updated)throw new Error('School binary changed during verification');
  const digest=Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,bytes).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');
  return {fileId:file.getId(),name:file.getName(),mime:file.getMimeType(),sizeBytes:size,sha256:digest,version:String(updated)+'-'+String(size)+'-'+digest,...(includeBytes?{base64:Utilities.base64Encode(bytes)}:{})};
}
function VS_binaryInventory(b) {
  const root=VS_managedRoot(),pending=[],all=[],seen={};let limited=false,visited=0;
  const started=Date.now(),folders=root.getFolders();let rootScanned=0;while(folders.hasNext()) {if(++rootScanned>250||Date.now()-started>6000){limited=true;break;}const f=folders.next();if(VS_BINARY_FOLDERS.indexOf(f.getName())>=0)pending.push(f);if(pending.length>250){limited=true;break;}}
  while(pending.length) {
    if(++visited>250||all.length>=1000||Date.now()-started>6000){limited=true;break;}
    const folder=pending.shift();if(seen[folder.getId()]){limited=true;continue;}seen[folder.getId()]=true;
    if(!VS_binaryFolderAllowed(folder))continue;
    const children=folder.getFolders();while(children.hasNext()){if(pending.length+visited>=250){limited=true;break;}pending.push(children.next());}
    const files=folder.getFiles();while(files.hasNext()) {if(all.length>=1000||Date.now()-started>6000){limited=true;break;}const file=files.next();
      if(!file.isTrashed()&&String(file.getMimeType()).indexOf('application/vnd.google-apps.')!==0)all.push(file);
    }
  }
  const unique=all.filter((file,index)=>all.findIndex(other=>other.getId()===file.getId())===index);
  unique.sort((a,c)=>a.getId()<c.getId()?-1:a.getId()>c.getId()?1:0);
  const inventoryManifest=unique.map(f=>({id:f.getId(),size:f.getSize(),updated:f.getLastUpdated().getTime()})),inventoryFingerprint=VS_layoutHash(inventoryManifest);
  const candidates=unique.filter(f=>!b.cursor||f.getId()>b.cursor),items=[];let bytes=0,cursor=b.cursor||'',unverified=false;
  for(const file of candidates) {
    if(items.length>=5)break;const size=file.getSize();if(size>VS_BINARY_MAX_BYTES||size<1){items.push({fileId:file.getId(),name:file.getName(),mime:file.getMimeType(),sizeBytes:size,verification:'unavailable',reason:'size_limit'});unverified=true;cursor=file.getId();continue;}
    if(bytes+size>VS_BINARY_MAX_BYTES)break;
    const verified=VS_binaryMetadata(VS_binaryFile(file.getId()),false),captured=inventoryManifest.find(entry=>entry.id===file.getId());
    if(verified.sizeBytes!==captured.size||verified.version.indexOf(String(captured.updated)+'-'+String(captured.size)+'-')!==0)throw new Error('School binary changed during verification');
    items.push({...verified,verification:'bytes_hashed'});bytes+=size;cursor=file.getId();
  }
  const more=candidates.some(f=>f.getId()>cursor);
  return {binaryInventoryVersion:1,inventoryFingerprint:inventoryFingerprint,inventoryScope:'application_media_folders',observedAt:Date.now(),items:items,nextCursor:more?cursor:null,partial:limited||more||unverified,scanLimited:limited,coverageComplete:!limited&&!more&&!unverified,hashedBytes:bytes};
}
function VS_binaryDownload(b) {
  const item=VS_binaryMetadata(VS_binaryFile(b.fileId),true);
  if(item.sha256!==b.expectedSha256||item.version!==b.expectedVersion)throw new Error('School binary version changed; refresh inventory');
  return {...item,binaryDownloadVersion:1,verification:'bytes_hashed'};
}
function VS_managedCentralEndpoint(school) {
  const configured = PropertiesService.getScriptProperties().getProperty('VS_MANAGED_CENTRAL_ENDPOINT');
  const endpoint = configured == null ? VS_MANAGED_CENTRAL_DEFAULT : configured;
  const production = 'https://saarthi-oauth-staging.onrender.com/school-cloud';
  const isolated = 'https://saarthi-sync-v2-test.onrender.com/school-cloud';
  if (endpoint !== production && endpoint !== isolated) throw new Error('Untrusted central endpoint');
  if (endpoint === isolated && school !== 'vs-db8afb01a3be46a983c8284714d06e5d') throw new Error('TEST endpoint requires isolated TEST school');
  return endpoint;
}
function VS_managedConnect(b) {
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
  if(!school||b.schoolId!==school||!/^[a-f0-9]{64}$/.test(b.ticket||''))throw new Error('School storage connection rejected');
  VS_managedRoot();
  // Fixed trusted broker. Never accept a caller-supplied URL or Firebase token.
  const response=UrlFetchApp.fetch(VS_managedCentralEndpoint(school),{method:'post',contentType:'application/json',payload:JSON.stringify({action:'managed/storage/authorize',schoolId:school,ticket:b.ticket}),muteHttpExceptions:true,followRedirects:false});
  const authorization=JSON.parse(response.getContentText());
  if(response.getResponseCode()!==200||authorization.success!==true||authorization.schoolId!==school)throw new Error('Connection ticket rejected');
  const secret=p.getProperty('VS_MANAGED_SECRET');if(!/^[a-f0-9]{64}$/.test(secret||''))throw new Error('Managed storage not prepared');
  return jsonResponse({success:true,schoolId:school,storageReady:true,connectionSecret:secret});
}
// Fixed diagnostic categories only. Never return/log exception text, stack or record contents.
function VS_managedDiagnostic(error) {
  const message=String(error && error.message || '');
  const known={
    'External Sheet edit requires review':'SCRIPT_EXTERNAL_EDIT_REVIEW_REQUIRED',
    'Record revision conflict':'SCRIPT_RECORD_REVISION_CONFLICT',
    'Sync operation ID conflict':'SCRIPT_OPERATION_ID_CONFLICT',
    'JSON category identity mismatch':'SCRIPT_JSON_IDENTITY_MISMATCH',
    'JSON readback verification failed':'SCRIPT_JSON_READBACK_FAILED',
    'JSON head missing; operator review required':'SCRIPT_JSON_HEAD_MISSING',
    'JSON category exceeds safe limit':'SCRIPT_JSON_CAPACITY_REVIEW',
    'New student parent must sync first':'SCRIPT_STUDENT_PARENT_PENDING',
    'Delete everywhere cleanup pending':'SCRIPT_DELETE_EVERYWHERE_PENDING',
    'Delete everywhere Drive file verification pending':'SCRIPT_DELETE_EVERYWHERE_PENDING',
    'Delete everywhere Drive file deletion pending':'SCRIPT_DELETE_EVERYWHERE_PENDING',
    'Delete everywhere archive readback pending':'SCRIPT_DELETE_EVERYWHERE_PENDING',
    'Delete everywhere archive plan requires review':'SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW',
    'Delete everywhere archive scan identity requires review':'SCRIPT_DELETE_ARCHIVE_SCAN_REVIEW',
    'Delete everywhere archive inventory requires bounded review':'SCRIPT_DELETE_ARCHIVE_PLAN_REVIEW',
    'Delete everywhere archive generation requires review':'SCRIPT_DELETE_ARCHIVE_GENERATION_REVIEW',
    'Verified local Sheet recovery required before editing':'SCRIPT_SHEET_RECOVERY_REQUIRED',
    'Recovery revision or content mismatch':'SCRIPT_RECOVERY_MISMATCH',
    'Sync state identity mismatch':'SCRIPT_SYNC_STATE_IDENTITY',
    'Sync state unavailable; recovery requires review':'SCRIPT_SYNC_STATE_UNAVAILABLE',
    'Student generation was deleted; stale child rejected':'SCRIPT_STUDENT_GENERATION_DELETED',
    'JSON head changed; retry Sync':'SCRIPT_JSON_HEAD_CONFLICT',
    'JSON cutover exists; stale Sheet routing blocked':'SCRIPT_JSON_STALE_SHEET_BLOCKED',
    'Signed school request required':'SCRIPT_SIGNED_REQUEST_REQUIRED',
    'Invalid request signature':'SCRIPT_SIGNATURE_REJECTED',
    'Request already used':'SCRIPT_REPLAY_REJECTED',
    'Retry storage shortly':'SCRIPT_NONCE_CAPACITY',
    'School Drive root mismatch':'SCRIPT_ROOT_IDENTITY_MISMATCH',
    'School workbook identity mismatch':'SCRIPT_WORKBOOK_IDENTITY_MISMATCH',
    'Pending workbook identity mismatch':'SCRIPT_WORKBOOK_IDENTITY_MISMATCH',
    'School workbook requires operator review':'SCRIPT_WORKBOOK_REVIEW_REQUIRED',
    'Invalid or duplicate legacy record; operator review required':'SCRIPT_LEGACY_RECORD_REVIEW_REQUIRED',
    'Foreign school record':'SCRIPT_FOREIGN_RECORD_REJECTED',
    'Invalid sync operation':'SCRIPT_INVALID_SYNC_OPERATION',
    'Blank school profile blocked':'SCRIPT_BLANK_SCHOOL_PROFILE',
    'Empty school profile overwrite blocked':'SCRIPT_EMPTY_PROFILE_OVERWRITE',
    'Versioned document requires a matching revision':'SCRIPT_DOCUMENT_REVISION_REQUIRED',
    'Newer cloud document retained; resolve version conflict':'SCRIPT_DOCUMENT_REVISION_CONFLICT',
    'Student scan inventory requires review':'SCRIPT_STUDENT_SCAN_REVIEW',
    'Student scan inventory limit exceeded':'SCRIPT_STUDENT_SCAN_LIMIT',
    'Migration conflict; both versions retained':'SCRIPT_MIGRATION_CONFLICT',
    'Verified school tab is missing; operator recovery required':'SCRIPT_MISSING_MIGRATED_TAB',
    'School record verification failed':'SCRIPT_RECORD_VERIFY_FAILED',
    'Managed storage not prepared':'SCRIPT_STORAGE_NOT_PREPARED',
    'School data organization in progress; retry Sync. Pending data retained':'SCRIPT_MIGRATION_PENDING'
  };
  if(known[message])return known[message];
  if(/permission|not authorized|authorization is required|access denied/i.test(message))return 'SCRIPT_PERMISSION_DENIED';
  if(/quota|too many times|limit exceeded/i.test(message))return 'SCRIPT_QUOTA_EXCEEDED';
  if(/lock|timed out|timeout/i.test(message))return 'SCRIPT_TIMEOUT';
  if(error && error.name==='TypeError')return 'SCRIPT_TYPE_ERROR';
  if(error && error.name==='SyntaxError')return 'SCRIPT_PARSE_ERROR';
  return 'SCRIPT_OPERATION_FAILED';
}

/** Account-wide quota requires explicit owner consent; not school file usage. */
function VS_managedStorageQuota(b) {
 const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
 if(!b||b.schoolId!==school)throw new Error('Foreign school record');
 VS_managedRoot();
 if(p.getProperty('VS_ALLOW_DRIVE_QUOTA_REPORTING')!=='true')return {success:true,schoolId:school,driveQuotaVersion:1,status:'Unknown',reason:'School owner has not enabled Google account quota reporting'};
 try {
  const usage=DriveApp.getStorageUsed(),limit=DriveApp.getStorageLimit();
  if(!Number.isSafeInteger(usage)||usage<0||!Number.isSafeInteger(limit))throw new Error('Invalid quota');
  return {success:true,schoolId:school,driveQuotaVersion:1,status:'Measured',usage:usage,limit:limit<0?null:limit,scope:'Google account storage; separate from school application files',measuredAt:Date.now(),reason:limit<0?'Google reports no storage limit for this account':null};
 }catch(_){return {success:true,schoolId:school,driveQuotaVersion:1,status:'Unknown',reason:'Authorized Google storage quota read unavailable; no additional permission requested'};}
}

/** Read-only record census. No sheet/folder creation, migration or recovery writes. */
function VS_managedBackupSnapshot(b) {
 const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
 if(!b||b.schoolId!==school)throw new Error('Foreign school record');
 const root=VS_managedRoot(),collections=VS_LAYOUT_COLLECTIONS.filter(c=>['mobile_sessions','mobile_users','mobile_complaints'].indexOf(c)<0);
 const records={},heads={},missing=[],initial=p.getProperties();let bytes=0;
 if(initial.VS_MANAGED_SHEET_PENDING)missing.push({collection:'school workbook',reason:'Pending workbook identity requires owner review'});
 collections.forEach(col=>{
  const lock=LockService.getScriptLock();lock.waitLock(5000);
  try {
   const state=VS_layoutState(col);let values=Object.create(null);
   if(VS_collectionUsesJson(col)&&p.getProperty('VS_JSON_CUTOVER_'+col)==='1'&&!p.getProperty('VS_JSON_HEAD_'+col))throw new Error('JSON head missing; operator review required');
   if(VS_collectionUsesJson(col)&&p.getProperty('VS_JSON_HEAD_'+col))values=VS_jsonRead({json:true,school:school,collection:col}).records;
   else if(state&&['active','rollingBack'].indexOf(state.phase)>=0&&p.getProperty('VS_SHEET_CUTOVER_'+col)!=='1')values=VS_sheetRecords(VS_layoutStore(state));
   else {
    const id=p.getProperty('VS_MANAGED_SHEET_ID');
    if(id){const f=VS_managedFile(id);if(f.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');const sheet=SpreadsheetApp.openById(id).getSheetByName(col);if(sheet)values=VS_sheetRecords({sheet:sheet,school:school});else if(p.getProperty('VS_SHEET_MIGRATED_'+col)==='1')missing.push({collection:col,reason:'Verified school tab missing'});}
    if(p.getProperty('VS_SHEET_MIGRATED_'+col)!=='1'){
     const folders=root.getFoldersByName('records_'+col);
     if(folders.hasNext()){
      const folder=folders.next();if(folders.hasNext())throw new Error('Duplicate collection folders; operator review required');
      const files=folder.getFiles();
      while(files.hasNext()){
       const raw=files.next().getBlob().getDataAsString();bytes+=raw.length*4;if(bytes>20*1024*1024)throw new Error('Backup exceeds verification limit');
       const item=JSON.parse(raw);if(!item||item.schoolId!==school||typeof item.id!=='string'||!item.data||item.data.schoolId!==school)throw new Error('Foreign school record');
       if(values[item.id]&&JSON.stringify(values[item.id])!==JSON.stringify(item.data))throw new Error('Migration conflict; both versions retained');
       values[item.id]=item.data;
      }
     }
    }
    if(state)missing.push({collection:col,reason:'Organized layout migration is not active; partial census'});
   }
   Object.keys(values).forEach(id=>{if(values[id].schoolId!==school)throw new Error('Foreign school record');});
   bytes+=JSON.stringify(values).length*4;if(bytes>20*1024*1024)throw new Error('Backup exceeds verification limit');
   records[col]=values;heads[col]=p.getProperty('VS_RECORD_REV_'+col)||'legacy';
  }finally{lock.releaseLock();}
 });
 const check=LockService.getScriptLock();check.waitLock(5000);
 try {const current=p.getProperties();if(collections.some(col=>initial['VS_JSON_HEAD_'+col]!==current['VS_JSON_HEAD_'+col]||(initial['VS_RECORD_REV_'+col]||'legacy')!==heads[col]||heads[col]!== (current['VS_RECORD_REV_'+col]||'legacy')||initial['VS_LAYOUT_'+col]!==current['VS_LAYOUT_'+col]))throw new Error('Backup changed during capture; retry snapshot');}finally{check.releaseLock();}
 return {success:true,schoolId:school,snapshotProtocol:1,collections:collections,records:records,collectionRevisions:heads,missingData:missing,recordsComplete:missing.length===0,documentBinariesIncluded:false,createdAt:Date.now()};
}

// An upload may have reached Drive even when its signed HTTP ACK was lost.
// Read-only owner probe; never creates a file, changes its marker, clears an
// upload queue or calls the broker. An unknown result is NOT an absence proof.
function VS_managedPhotoReceipt(b) {
 if(!b||!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey||'')||
    !/^[a-f0-9]{64}$/.test(b.sha256||'')||
    !Number.isSafeInteger(b.sizeBytes)||b.sizeBytes<1||b.sizeBytes>512*1024||
    typeof b.name!=='string'||!b.name||b.name.length>200||
    ['image/jpeg','image/png','image/webp'].indexOf(b.mime)<0)
  throw new Error('Invalid original photo receipt inquiry');
 const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),
   root=VS_managedRoot(),
   marker='VIDYA_UPLOAD:'+school+':'+b.uploadKey+':'+b.sha256;
 const unknown=()=>({photoReceiptVersion:1,uploadKey:b.uploadKey,
   sha256:b.sha256,sizeBytes:b.sizeBytes,name:b.name,mime:b.mime,
   verified:false,status:'unknown'});
 let file=VS_cachedOriginalUpload(school,root.getId(),b,marker,b.sizeBytes,b.sha256);
 if(!file) {
  const started=Date.now();let matched=0,scanned=0;
  // Existing folder lookup only: NEVER create a new Drive root or folder
  // to satisfy a receipt probe for an unconfirmed upload.
  for(const folder of VS_layoutUploadFolders(root,root)) {
   if(++scanned>20||Date.now()-started>5000)return unknown();
   const matches=folder.getFilesByName(b.name);
   while(matches.hasNext()) {
    if(++matched>40||Date.now()-started>5000)return unknown();
    const candidate=matches.next();
    if(candidate.getDescription()!==marker)continue;
    if(file&&file.getId()!==candidate.getId())
     throw new Error('Original upload identity collision');
    file=candidate;
   }
  }
 }
 if(!file||file.isTrashed())return unknown();
 const proof=VS_binaryMetadata(VS_binaryFile(file.getId()),false);
 if(proof.fileId!==file.getId()||proof.name!==b.name||
    proof.mime!==b.mime||proof.sizeBytes!==b.sizeBytes||
    proof.sha256!==b.sha256||file.getDescription()!==marker)
  throw new Error('Original photo bytes or Drive marker require review');
 return {photoReceiptVersion:1,uploadKey:b.uploadKey,
   sha256:b.sha256,sizeBytes:b.sizeBytes,name:b.name,mime:b.mime,
   verified:true,fileId:proof.fileId};
}

function VS_managedHandle(e) {
  VS_BACKUP_READ_CACHE=null;
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  let verified=false;
  try {
    const request=JSON.parse(e.postData.contents);
    if(request.action==='managed_connect')return VS_managedConnect(request);
    const b=VS_managedVerify(e,()=>{verified=true;});verified=true;let result;
    if(b.action==='managed_backup_snapshot'){
      result=VS_managedBackupSnapshot(b);
    }else if(b.action==='managed_storage_quota'){
      result=VS_managedStorageQuota(b);
    }else if(b.action==='managed_health'){
      const root=VS_managedRoot();const p=PropertiesService.getScriptProperties();let sheetsVerified=null;
      if(VS_testBackupRecoveryEnabled()&&!VS_jsonEnabled()){
        const properties=p.getProperties(),collection=VS_LAYOUT_COLLECTIONS.find(col=>properties['VS_SHEET_MIGRATED_'+col]==='1');
        if(collection){const store=VS_managedSheet(collection),parts=store.partitions||[store];parts.forEach(part=>{
          if(part.sheet.getRange(1,1,1,1).getValues()[0][0]!=='Record Key')throw new Error('School tab identity requires review');
        });sheetsVerified=true;}
      }
      result={storageReady:true,driveRootVerified:true,sheetsAccessVerified:sheetsVerified,documentVersions:1,recordSyncVersion:2,deleteEverywhereVersion:1,deleteEverywhereArchiveFastPathVersion:1,recordFieldPatchVersion:1,recordPointReadVersion:1,recordWriteBatchVersion:1,recordDeltaBatchVersion:1,recordChangeHeadsVersion:1,recordStorageVersion:VS_jsonEnabled()?2:1,recordJsonBackupVersion:VS_sheetLifecycleEnabled()?0:1,jsonSchemaVersion:VS_jsonEnabled()?1:0,organizedStorageVersion:2,managedViewVersion:1,recycleVersion:VS_recycleEnabled()?1:0,
        binaryInventoryVersion:1,binaryDownloadVersion:1,uploadResumableVersion:p.getProperty('VS_NATIVE_RESUMABLE_UPLOAD')==='1'?1:0,recordBackupVersion:VS_testBackupRecoveryEnabled()?4:0,disasterRehearsalVersion:VS_testBackupRecoveryEnabled()?5:0,disasterReadbackVersion:VS_testBackupRecoveryEnabled()?1:0,lastVerifiedRecordBackupAt:Number(p.getProperty('VS_LAST_VERIFIED_RECORD_BACKUP_AT')||0),
        studentImportSheetVersion:1,studentSlotUniquenessVersion:1,studentReadableViewVersion:1,studentReadableViewStatus:PropertiesService.getScriptProperties().getProperty('VS_STUDENT_READABLE_STATUS')||'not yet measured',sheetLifecycleVersion:1,teacherRetirementVersion:VS_sheetLifecycleEnabled()?1:0,staffRetirementVersion:VS_sheetLifecycleEnabled()?1:0,recordStorageMode:VS_sheetLifecycleEnabled()?'sheets':VS_jsonEnabled()?'json':'sheets',attendanceScheduleVersion:1,attendanceBatchVersion:2,attendanceBatchMaxOperations:25,attendanceBatchBudgetMillis:45000,recordDeltaRecordsVersion:1,sheetIntegrityAuditVersion:1,recordLookupReuseVersion:1,photoReceiptVersion:1,payrollLedgerVersion:2,payrollLeaveVersion:1,payrollRecoveryBackupVersion:1,scriptBundleVersion:'2026-11-04.4',googleEmail:'',...(b.profilePhoto===true?VS_managedOwnerProfilePhoto(root):{})};
    }
    else if(b.action==='managed_integrity_audit'){result=VS_managedIntegrityAudit(b);}
    else if(b.action==='managed_delta'){result=VS_managedDelta(b);}
    else if(b.action==='managed_view'){result=VS_managedView(b);}
    else if(b.action==='managed_mobile'){result=VS_managedMobile(b.request,b.lease);}
    else if(b.action==='managed_attendance_batch'){result=VS_managedAttendanceBatch(b);}
    else if(b.action==='managed_summary'){result=VS_managedSummary();}
    else if(['managed_import_sheet_setup','managed_import_sheet_read'].indexOf(b.action)>=0){result=VS_importSheet(b);}
    else if(b.action==='managed_records_batch'){
      if(Array.isArray(b.operations)&&b.operations.some(op=>op&&op.collection==='school_settings'&&String(op.id||'').startsWith('attendance_class_receipt_')))throw new Error('Class receipt is managed by the attendance delivery owner');
      result=VS_managedRecordBatch(b);
    }
    else if(b.action==='managed_records'){
      if(b.collection==='school_settings'&&b.operation!=='read'&&String(b.id||'').startsWith('attendance_class_receipt_'))throw new Error('Class receipt is managed by the attendance delivery owner');
      result=VS_managedRecord(b);
    }
    else if(b.action==='managed_upload_resumable'){result=VS_managedResumableUpload(b);}
    else if(b.action==='managed_upload_receipt'){result=VS_managedPhotoReceipt(b);}
    else if(b.action==='managed_upload'){
      if(!/^[-\w.+]+\/[-\w.+]+$/.test(b.mime||'')||typeof b.name!=='string'||b.name.length>200)throw new Error('Invalid file');const bytes=Utilities.base64Decode(b.base64);if(!bytes.length||bytes.length>20*1024*1024)throw new Error('File limit exceeded');
      const lock=LockService.getScriptLock();lock.waitLock(30000);
      try {
        const root=VS_managedRoot(),target=PropertiesService.getScriptProperties().getProperty('VS_LAYOUT_JOB')?VS_managedFolder(root,'Other_Files'):VS_managedFolder(VS_managedFolder(root,'Files'),b.mime.indexOf('image/')===0?'Photos':'Documents');let file=null,marker='',uploadDigest='';
        if(b.uploadKey!==undefined) {
          if(!/^[A-Za-z0-9_-]{1,150}$/.test(b.uploadKey))throw new Error('Invalid upload key');
          const digest=Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,bytes).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');
          marker='VIDYA_UPLOAD:'+school+':'+b.uploadKey+':'+digest;
          uploadDigest=digest;
          file=VS_cachedOriginalUpload(school,root.getId(),b,marker,bytes.length,digest);
          if(file)return jsonResponse({success:true,schoolId:school,fileId:file.getId(),fileUrl:'https://drive.google.com/file/d/'+file.getId()+'/view'});
          for(const source of VS_layoutUploadFolders(root,target)){const matches=source.getFilesByName(b.name);if(matches.hasNext()){const found=matches.next();if(matches.hasNext()||found.getDescription()!==marker||(file&&file.getId()!==found.getId()))throw new Error('Upload key collision; existing file retained');file=found;}}
        }
        if(!file){file=target.createFile(Utilities.newBlob(bytes,b.mime,b.name));if(marker)file.setDescription(marker);VS_setDriveReadOnly(file,true,'Managed by Vidya Saarthi');}
        if(marker)VS_rememberOriginalUpload(school,root.getId(),b,file,bytes.length,uploadDigest);
        result={fileId:file.getId(),fileUrl:'https://drive.google.com/file/d/'+file.getId()+'/view'};
      } finally {lock.releaseLock();}

    }else if(b.action==='managed_binary_inventory'){
      result=VS_binaryInventory(b);
    }else if(b.action==='managed_binary_download'){
      result=VS_binaryDownload(b);
    }else if(b.action==='managed_file'){
      const blob=VS_managedFile(b.fileId).getBlob();if(blob.getBytes().length>20*1024*1024)throw new Error('File limit exceeded');result={mime:blob.getContentType(),base64:Utilities.base64Encode(blob.getBytes())};
    }else if(b.action==='managed_backup'){
      if(PropertiesService.getScriptProperties().getProperty('VS_SHEET_LIFECYCLE')!=='off'){result=VS_createSheetBackup();return jsonResponse(Object.assign({success:true,schoolId:school},result));}
      if(VS_jsonEnabled())throw new Error('Use verified full snapshot for JSON storage backup');
      if(VS_testBackupRecoveryEnabled())return jsonResponse(Object.assign({success:true,schoolId:school},VS_createVerifiedRecordBackup()));
      const root=VS_managedRoot(),folders=root.getFolders(),records={};while(folders.hasNext()){const f=folders.next();if(f.getName().indexOf('records_')===0)records[f.getName().slice(8)]=VS_managedRecord({collection:f.getName().slice(8),operation:'read'}).records;}
      const text=JSON.stringify({schemaVersion:3,schoolId:school,createdAt:new Date().toISOString(),records:records});if(text.length>20*1024*1024)throw new Error('Backup exceeds safe file limit');const file=VS_managedFolder(root,'Backups').createFile('School_Backup_'+Date.now()+'.json',text,'application/json');result={fileId:file.getId(),fileUrl:'https://drive.google.com/file/d/'+file.getId()+'/view'};
    }else if(b.action==='managed_disaster'){
      result=VS_managedDisaster(b);
    }else if(b.action==='managed_disaster_readback'){
      result=VS_managedDisasterReadback(b);
    }else if(b.action==='managed_recycle'){
      result=VS_managedRecycle(b);
    }else if(b.action==='managed_restore'){
      const file=VS_managedFile(b.fileId),blob=file.getBlob();if(blob.getBytes().length>20*1024*1024)throw new Error('Backup too large');const backup=JSON.parse(blob.getDataAsString());
      if(backup.schemaVersion!==3||backup.schoolId!==school||!backup.records||typeof backup.records!=='object')throw new Error('Foreign or unsupported backup');
      const pending=[];Object.keys(backup.records).forEach(col=>{VS_managedCollection(col);Object.keys(backup.records[col]).forEach(id=>{const data=backup.records[col][id];if(!/^[^/]{1,200}$/.test(id)||id==='.'||id==='..'||!data||data.schoolId!==school)throw new Error('Invalid backup record');pending.push({collection:col,id:id,data:data,operation:'write',createOnly:true});});});
      let copied=0,skipped=0;const lock=LockService.getScriptLock();lock.waitLock(30000);try{pending.forEach(r=>{const result=VS_managedRecordUnlocked(r);if(result.skipped)skipped++;else copied++;});}finally{lock.releaseLock();}result={copied:copied,skipped:skipped};
    }else throw new Error('Unknown managed storage action');
    return jsonResponse(Object.assign({success:true,schoolId:school},result));
  }catch(error){
    const safe={
      'This QR does not belong to the active school':'This QR is invalid or has not synced to this school. Ask the school to sync or regenerate the ID card.',
      'External Sheet edit requires review':'External Sheet edit requires review',
      'Record revision conflict':'Record revision conflict',
      'Student class/section/roll conflict':'Student class/section/roll conflict',
      'Import Sheet school binding requires review':'Import Sheet school binding requires review',
      'Import Sheet header/version requires review':'Import Sheet header/version requires review',
      'Import Sheet exceeds 100 row admission bound':'Import Sheet exceeds 100 row admission bound',
      'Explicit import Sheet creation confirmation required':'Explicit import Sheet creation confirmation required',
      'Sync operation ID conflict':'Sync operation ID conflict',
      'School data organization in progress; retry Sync. Pending data retained':'School data organization in progress; retry Sync. Pending data retained',
      'This ID card needs a new secure school QR':'Ask your school to regenerate this ID card.',
      'Class, roll number or date of birth is incorrect':'Class, roll number or date of birth is incorrect',
      'School session expired':'School session expired. Scan your ID again.',
      'School record or ID card was changed; scan again':'School record or ID card was changed; scan again',
      'Student attendance is outside the school schedule':'Student attendance is outside the school schedule',
      'Today’s attendance is already recorded':'Today’s attendance is already recorded'
    };
    // Owner-only execution diagnostics: constants and source line, never raw
    // exceptions, payloads, identities, signatures, paths or credentials.
    const diagnostic=VS_managedDiagnostic(error);
    const site=String(error&&error.stack||'').match(/(?:Code|SaarthiManagedAll)(?:\.gs)?:(\d+)/);
    const trace={event:'managed_storage_failure',at:Date.now(),phase:verified?'authorized_operation':'request_verification',code:diagnostic,line:site?Number(site[1]):0};
    if(typeof console!=='undefined')console.info(JSON.stringify(trace));
    // Anonymous web-app executions may not expose logs in the default Cloud
    // project. Keep only the same non-sensitive trace in a short-lived cache.
    try{CacheService.getScriptCache().put('VS_SYNC_DIAGNOSTIC_V1',JSON.stringify(trace),1800);}catch(_){}
    // Anonymous web-app cache and owner-editor cache can be different.
    // Save ONLY a sanitized owner-only category + line for at most 24 hours.
    // Never persist payloads, URLs, school identifiers or raw exceptions.
    if(verified){
      try{PropertiesService.getScriptProperties().setProperty('VS_OWNER_LAST_SYNC_DIAGNOSTIC_V2',JSON.stringify(trace));}catch(_){}
    }
    const code=verified?diagnostic:'SCRIPT_OPERATION_FAILED';
    return jsonResponse(Object.assign({success:false,message:safe[error.message]||'School storage request rejected',code:code},verified?{schoolId:school}:{}));
  }
}

// Run manually in the owner editor only; not routed through doPost/doGet.
function VS_readLastSyncDiagnostic() {
  // Owner-editor function ONLY. This is NOT a doGet/doPost action.
  const key='VS_OWNER_LAST_SYNC_DIAGNOSTIC_V2';
  let trace=null;
  function sanitized(raw,maxAge){
    if(typeof raw!=='string'||raw.length>4096)return null;
    try{
      const candidate=JSON.parse(raw);
      if(candidate&&candidate.event==='managed_storage_failure'&&
          Number.isSafeInteger(candidate.at)&&candidate.at>=0&&candidate.at<=Date.now()&&
          Date.now()-candidate.at<=maxAge&&
          /^[A-Z0-9_]{4,80}$/.test(candidate.code||'')&&
          Number.isSafeInteger(candidate.line)&&candidate.line>=0&&candidate.line<=1000000){
        return {at:candidate.at,phase:candidate.phase==='authorized_operation'?'authorized_operation':'request_verification',code:candidate.code,line:candidate.line};
      }
    }catch(_){}
    return null;
  }
  try{trace=sanitized(PropertiesService.getScriptProperties().getProperty(key),86400000);}catch(_){}
  if(!trace){
    try{trace=sanitized(CacheService.getScriptCache().get('VS_SYNC_DIAGNOSTIC_V1'),1800000);}catch(_){}
  }
  Logger.log(trace||'No recent sync diagnostic captured');
}

// Organized storage is a layout of the SAME revision/CAS adapter, not a second
// sync engine. Owner-editor steps are explicit; installing code never migrates.
const VS_LAYOUT_COLLECTIONS = ['students_directory','teachers_directory','attendance_logs','teacher_attendance','attendance_records','teacher_schedules','school_notices','school_calendar','exam_results','teacher_salary','school_config','school_settings','fee_settings','fee_ledger','fee_payments','school_expenses','student_scan_index','scanner_devices','documents','backups','exams','exam_center_results','mobile_sessions','mobile_users','mobile_complaints'];
function VS_layoutHash(value) {
  function ordered(v){if(Array.isArray(v))return v.map(ordered);if(v&&typeof v==='object'){const out=Object.create(null);Object.keys(v).sort().forEach(k=>out[k]=ordered(v[k]));return out;}return v;}
  return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,JSON.stringify(ordered(value)),Utilities.Charset.UTF_8).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');
}
function VS_layoutState(collection) {
  if(VS_LAYOUT_COLLECTIONS.indexOf(collection)<0)throw new Error('Unknown collection');
  const text=PropertiesService.getScriptProperties().getProperty('VS_LAYOUT_'+collection);
  if(!text)return null;const state=JSON.parse(text);
  if(state.version!==2||state.schoolId!==PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID')||state.collection!==collection)throw new Error('School layout identity mismatch');
  return state;
}
function VS_layoutSave(state){if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');PropertiesService.getScriptProperties().setProperty('VS_LAYOUT_'+state.collection,JSON.stringify(state));}
function VS_managedSheet(collection,readContext) {
  if(VS_jsonEnabled()){if(!VS_sheetLifecycleEnabled())return VS_jsonStore(collection);return VS_migrateJsonCategoryToSheets(collection,readContext);}
  const state=VS_layoutState(collection);
  return state&&['active','rollingBack'].indexOf(state.phase)>=0?VS_layoutStore(state,readContext):VS_legacySheet(collection,readContext);
}
function VS_layoutTargets(collection) {
  if(collection==='teacher_attendance')return ['05_Teacher_Attendance','06_Staff_Attendance','17_Other_School_Records'];
  if(collection==='teachers_directory')return ['02_Teachers','03_Other_Staff','17_Other_School_Records'];
  if(['attendance_records','attendance_logs'].indexOf(collection)>=0)return ['04_Student_Attendance','05_Teacher_Attendance','06_Staff_Attendance','17_Other_School_Records'];
  const map={students_directory:'01_Students',teacher_attendance:'05_Teacher_Attendance',fee_ledger:'07_School_Fees',fee_payments:'07_School_Fees',fee_settings:'08_Fee_Structure',school_expenses:'09_School_Expenses',exams:'10_Examinations',exam_results:'11_Exam_Results',exam_center_results:'11_Exam_Results',teacher_salary:'12_Staff_Salary',school_notices:'13_School_Notices',school_config:'14_School_Profile',school_settings:'14_School_Profile',school_calendar:'15_Academic_Sessions',documents:'16_Documents_Metadata',backups:'16_Documents_Metadata'};
  return [map[collection]||'17_Other_School_Records'];
}
function VS_layoutPartition(collection,data) {
  const role=String(data.role||data.ownerRole||data.personRole||data.staffType||data.staffCategory||data.type||'').toLowerCase().replace(/[ _-]/g,'');
  if(collection==='teacher_attendance')return role==='teacher'?0:['staff','officestaff','otherstaff','nonteaching','nonteachingstaff','supportstaff'].indexOf(role)>=0?1:2;
  if(collection==='teachers_directory')return ['teacher','teaching','teachingstaff'].indexOf(role)>=0?0:['staff','otherstaff','nonteaching','nonteachingstaff','supportstaff'].indexOf(role)>=0?1:2;
  if(['attendance_records','attendance_logs'].indexOf(collection)>=0){
    if(role==='student'||data.studentId&&!data.teacherId)return 0;
    if(['staff','officestaff','otherstaff','nonteaching','nonteachingstaff','supportstaff'].indexOf(role)>=0)return 2;
    if(role==='teacher'||data.teacherId&&!data.studentId)return 1;
    return 3;
  }
  return 0;
}
function VS_layoutBook(name) {
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
  const key='VS_LAYOUT_BOOK_'+name,pendingKey='VS_LAYOUT_PENDING_'+name,root=VS_managedRoot(),filename=name+' — '+school;
  let id=p.getProperty(key)||p.getProperty(pendingKey);
  if(!id){
    // Unique school name also detects a create-timeout orphan outside the root.
    const local=root.getFilesByName(filename),global=DriveApp.getFilesByName(filename),candidates={};
    [local,global].forEach(matches=>{while(matches.hasNext()){const file=matches.next();candidates[file.getId()]=file;}});
    const ids=Object.keys(candidates);if(ids.length>1)throw new Error('Duplicate organized workbook; operator review required');
    if(ids.length){const file=candidates[ids[0]];if(file.getDescription()!=='VIDYA_LAYOUT:'+school+':'+name)throw new Error('Unverified create-timeout workbook; owner review required');id=file.getId();}
    else{const book=SpreadsheetApp.create(filename);id=book.getId();p.setProperty(pendingKey,id);}
    p.setProperty(key,id);
  }
  const file=DriveApp.getFileById(id),marker='VIDYA_LAYOUT:'+school+':'+name;
  if(!file.getDescription()&&p.getProperty(pendingKey)===id)file.setDescription(marker);
  if(file.getDescription()!==marker)throw new Error('Organized workbook identity mismatch');
  let own=false;const parents=file.getParents();while(parents.hasNext())if(parents.next().getId()===root.getId())own=true;
  if(!own)file.moveTo(root);VS_managedFile(id);p.deleteProperty(pendingKey);return id;
}
function VS_layoutStore(state,readContext) {
  const school=state.schoolId;
  return {school:school,collection:state.collection,partitions:state.targets.map(target=>{
    const key=school+':'+target.id+':'+target.name,verified=readContext&&readContext.layoutBooks&&readContext.layoutBooks[key];let book;
    if(verified)book=verified;
    else{const f=VS_managedFile(target.id);if(f.getDescription()!=='VIDYA_LAYOUT:'+school+':'+target.name)throw new Error('Organized workbook identity mismatch');book=SpreadsheetApp.openById(target.id);if(readContext){if(!readContext.layoutBooks)readContext.layoutBooks=Object.create(null);readContext.layoutBooks[key]=book;}}
    let sheet=book.getSheetByName(state.collection);
    if(!sheet){if(['active','rollingBack'].indexOf(state.phase)>=0)throw new Error('Active organized tab missing');sheet=book.insertSheet(state.collection);if(sheet.getMaxColumns()<33)sheet.insertColumnsAfter(sheet.getMaxColumns(),33-sheet.getMaxColumns());sheet.getRange(1,1,1,33).setValues([['Record Key','School ID','Revision','Deleted','Operation ID','Display Name'].concat(Array.from({length:27},(_,n)=>'Data '+(n+1)))]);sheet.setFrozenRows(1);}
    return {sheet:sheet,school:school,collection:state.collection,bookId:target.id};
  })};
}
function VS_layoutEntries(store) {
  const last=store.sheet.getLastRow();return last<2?[]:store.sheet.getRange(2,1,last-1,33).getValues().filter(v=>v[0]).map(v=>VS_sheetDecode(store,v));
}
function VS_layoutChoose(items) {
  if(!items.length)return null;
  const hashes=items.map(item=>VS_layoutHash(item.data));
  if(hashes.every(hash=>hash===hashes[0]))return items[0];
  const proven=items.filter((item,index)=>Array.isArray(item.layoutPrevious)&&hashes.every((hash,n)=>n===index||item.layoutPrevious.indexOf(hash)>=0));
  if(proven.length!==1)throw new Error('Partition conflict; all versions retained');return proven[0];
}
function VS_layoutItem(store,id) {
  return VS_layoutChoose(store.partitions.map(part=>VS_sheetItem(part,id)).filter(item=>item&&!item.layoutRedirect));
}
function VS_layoutPut(store,item) {
  const index=VS_layoutPartition(store.collection,item.data),previous=[];
  store.partitions.forEach((part,n)=>{if(n!==index){const old=VS_sheetItem(part,item.id);if(old&&!old.layoutRedirect)previous.push(VS_layoutHash(old.data));}});
  VS_sheetPut(store.partitions[index],Object.assign({},item,previous.length?{layoutPrevious:previous}:{}));
  store.partitions.forEach((part,n)=>{if(n===index)return;const old=VS_sheetItem(part,item.id);if(old&&!old.layoutRedirect)VS_sheetPut(part,{id:old.id,schoolId:old.schoolId,data:old.data,layoutRedirect:index+1});});
}
function VS_layoutRecords(store) {
  const groups=Object.create(null),records=Object.create(null);store.partitions.forEach(part=>VS_layoutEntries(part).forEach(item=>{if(!item.layoutRedirect)(groups[item.id]||(groups[item.id]=[])).push(item);}));
  Object.keys(groups).forEach(id=>records[id]=VS_layoutChoose(groups[id]).data);return records;
}
function VS_layoutSnapshot(collection,records,label) {
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
  const value={version:2,schoolId:school,collection:collection,records:records},text=JSON.stringify(value);
  if(text.length>20*1024*1024)throw new Error('Snapshot exceeds safe limit; source retained');
  const hash=VS_layoutHash(value),folder=VS_managedFolder(VS_managedRoot(),'Backup_And_Recovery');
  const name='Layout_'+label+'_'+Utilities.getUuid()+'.json',file=folder.createFile(name,text,'application/json');file.setDescription('VIDYA_LAYOUT_BACKUP:'+school+':'+hash);
  const saved=JSON.parse(VS_managedFile(file.getId()).getBlob().getDataAsString());if(VS_layoutHash(saved)!==hash)throw new Error('Backup verification failed');return {id:file.getId(),hash:hash};
}
function VS_layoutVerifyBackup(backup) {
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),f=VS_managedFile(backup.id);
  if(f.getDescription()!=='VIDYA_LAYOUT_BACKUP:'+school+':'+backup.hash||VS_layoutHash(JSON.parse(f.getBlob().getDataAsString()))!==backup.hash)throw new Error('Backup changed; migration paused');
}
function VS_layoutCopy(collection,rollback,limit) {
  if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');
  let state=VS_layoutState(collection);const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
  if(!state){const source=VS_legacySheet(collection),records=VS_sheetRecords(source);state={version:2,schoolId:school,collection:collection,phase:'copying',cursor:0,revision:p.getProperty('VS_RECORD_REV_'+collection)||'legacy',backup:VS_layoutSnapshot(collection,records,'before_'+collection),targets:VS_layoutTargets(collection).map(name=>({name:name,id:VS_layoutBook(name)}))};VS_layoutSave(state);}
  if(!rollback&&state.phase==='active'||rollback&&state.phase==='rolledBack')return {complete:true,phase:state.phase};
  if(rollback&&state.phase==='active'){VS_layoutVerifyBackup(state.backup);state.rollbackBackup=VS_layoutSnapshot(collection,VS_sheetRecords(VS_layoutStore(state)),'before_rollback_'+collection);state.phase='rollingBack';state.cursor=0;state.revision=p.getProperty('VS_RECORD_REV_'+collection)||'legacy';VS_layoutSave(state);}
  if(rollback&&state.phase!=='rollingBack')throw new Error('Collection is not active');
  if(!rollback&&state.phase!=='copying')throw new Error('Collection migration requires review');
  VS_layoutVerifyBackup(state.backup);if(state.rollbackBackup)VS_layoutVerifyBackup(state.rollbackBackup);if(state.activationBackup)VS_layoutVerifyBackup(state.activationBackup);
  const revision=p.getProperty('VS_RECORD_REV_'+collection)||'legacy';if(state.revision!==revision){state.revision=revision;state.cursor=0;}
  const organized=VS_layoutStore(state),legacy=VS_legacySheet(collection),source=rollback?organized:legacy,target=rollback?legacy:organized;
  const records=VS_sheetRecords(source),ids=Object.keys(records).sort();
  for(let n=0;n<limit&&state.cursor<ids.length;n++,state.cursor++){const id=ids[state.cursor];VS_sheetPut(target,{id:id,schoolId:school,data:records[id]});}
  if(state.cursor===ids.length){
    const copied=VS_sheetRecords(target);if(VS_layoutHash(records)!==VS_layoutHash(copied))throw new Error('Migration validation mismatch; authoritative route retained');
    state.activationBackup=VS_layoutSnapshot(collection,records,(rollback?'rollback_':'activate_')+collection);
    state.count=ids.length;state.reviewCount=!rollback&&organized.partitions.length>1?VS_layoutEntries(organized.partitions[organized.partitions.length-1]).filter(item=>!item.layoutRedirect&&!item.data._syncDeleted).length:0;state.hash=VS_layoutHash(records);state.phase=rollback?'rolledBack':'active';
  }
  // This single property is the activation commit point. A crash before it
  // leaves source authoritative; after it all readers/writers use the new route.
  VS_layoutSave(state);return {complete:state.phase!=='copying'&&state.phase!=='rollingBack',phase:state.phase,copied:state.cursor,count:ids.length};
}
function VS_layoutBinaryInventory() {
  const root=VS_managedRoot(),pending=[root],files=[],seen={};let visited=0;
  while(pending.length){const folder=pending.shift();if(seen[folder.getId()])throw new Error('Drive ancestry cycle');seen[folder.getId()]=true;if(++visited+files.length>5000)throw new Error('Drive inventory limit; source retained');
    const name=folder.getName();if(name==='Backups'||name==='Backup_And_Recovery'||name.indexOf('records_')===0)continue;
    const children=folder.getFolders();while(children.hasNext())pending.push(children.next());
    const entries=folder.getFiles();while(entries.hasNext()){const f=entries.next(),mime=f.getMimeType?f.getMimeType():f.getBlob().getContentType();if(mime.indexOf('application/vnd.google-apps.')===0||mime==='application/json')continue;
      if(files.length+visited>=5000)throw new Error('Drive inventory limit; source retained');const parents=f.getParents(),ids=[];while(parents.hasNext())ids.push(parents.next().getId());files.push({id:f.getId(),name:f.getName(),mime:mime,size:f.getSize(),parents:ids});}
  }return files;
}
function VS_layoutBinaryTarget(entry) {
  // Stable Drive IDs are preserved. Unclassified assets have their own folder;
  // never invent a student/teacher identity from a filename.
  const map={};function reference(value,target){if(typeof value!=='string')return;const match=value.match(/(?:\/d\/|[?&]id=)([A-Za-z0-9_-]+)/);const id=match?match[1]:value;if(!/^[A-Za-z0-9_-]+$/.test(id))return;if(map[id]&&map[id]!==target)map[id]='Other_Files';else map[id]=target;}
  ['students_directory','teachers_directory','school_config','documents'].forEach(col=>{const records=VS_sheetRecords(VS_managedSheet(col));Object.keys(records).forEach(id=>{const d=records[id];if(d._syncDeleted)return;
    const role=String(d.ownerRole||d.role||'').toLowerCase(),photoTarget=col==='students_directory'?'Student_Photos':col==='teachers_directory'?(role==='teacher'?'Teacher_Photos':role==='staff'?'Staff_Photos':'Other_Files'):'School_Assets';
    ['photoUrl','photoFileId','logoUrl','sealUrl','signatureUrl'].forEach(key=>reference(d[key],photoTarget));
    if(d.fileId)reference(d.fileId,col==='documents'?(d.documentKind==='idCard'?'ID_Cards':role==='student'?'Student_Documents':role==='teacher'?'Teacher_Documents':role==='staff'?'Staff_Documents':'Other_Files'):'School_Assets');});});
  return map[entry.id]||'Other_Files';
}
function VS_layoutBinaryStep(job,rollback,limit) {
  VS_layoutVerifyBackup(job.binaryManifest);const manifest=JSON.parse(VS_managedFile(job.binaryManifest.id).getBlob().getDataAsString()).records;
  const p=PropertiesService.getScriptProperties(),school=job.schoolId,backupFolder=VS_managedFolder(VS_managedRoot(),'Backup_And_Recovery');
  for(let n=0;n<limit&&job.binaryCursor<manifest.length;n++,job.binaryCursor++){
    const entry=manifest[job.binaryCursor],file=VS_managedFile(entry.id);if(file.getSize()>20*1024*1024)throw new Error('Binary exceeds safe backup limit; file retained');
    const auditName='Audit_'+entry.id+'.json',auditFiles=backupFolder.getFilesByName(auditName);let audit=null;if(auditFiles.hasNext()){const f=auditFiles.next();if(auditFiles.hasNext())throw new Error('Duplicate binary audit');audit=JSON.parse(f.getBlob().getDataAsString());}
    if(!audit){if(rollback)continue;const blob=file.getBlob(),bytes=blob.getBytes(),hash=VS_layoutBytesHash(bytes),name='Original_'+entry.id;
      const found=backupFolder.getFilesByName(name);let copy;if(found.hasNext()){copy=found.next();if(found.hasNext()||copy.getDescription()!=='VIDYA_BINARY_BACKUP:'+school+':'+hash)throw new Error('Binary backup collision');}
      else {copy=backupFolder.createFile(Utilities.newBlob(bytes,entry.mime,name));copy.setDescription('VIDYA_BINARY_BACKUP:'+school+':'+hash);}
      if(VS_layoutBytesHash(copy.getBlob().getBytes())!==hash)throw new Error('Binary backup verification failed');
      audit={schoolId:school,hash:hash,backupId:copy.getId(),target:VS_layoutBinaryTarget(entry)};const auditFile=backupFolder.createFile(auditName,JSON.stringify(audit),'application/json');if(VS_layoutHash(JSON.parse(auditFile.getBlob().getDataAsString()))!==VS_layoutHash(audit))throw new Error('Binary audit verification failed');}
    if(audit.schoolId!==school||VS_layoutBytesHash(VS_managedFile(audit.backupId).getBlob().getBytes())!==audit.hash||VS_layoutBytesHash(file.getBlob().getBytes())!==audit.hash)throw new Error('Binary changed; both versions retained');
    if(entry.parents.length!==1)throw new Error('Ambiguous binary parents; file retained');
    const target=rollback?DriveApp.getFolderById(entry.parents[0]):VS_managedFolder(VS_managedRoot(),audit.target);VS_layoutOwnFolder(target);
    // Parent must itself still belong to this school's ancestry.
    const current=file.getParents();let already=false,recognized=false;while(current.hasNext()){const parent=current.next();if(parent.getId()===target.getId())already=true;if(parent.getId()===entry.parents[0]||parent.getName()===audit.target)recognized=true;}
    if(!already&&!recognized)throw new Error('Binary was independently relocated; file retained');
    if(!already)file.moveTo(target);VS_managedFile(entry.id);const actual=file.getParents();if(!actual.hasNext()||actual.next().getId()!==target.getId()||actual.hasNext())throw new Error('Binary move not verified');if(VS_layoutBytesHash(file.getBlob().getBytes())!==audit.hash)throw new Error('Binary content changed during move');
  }
  return job.binaryCursor===manifest.length;
}
/** Owner editor ONLY; no signed API route. Run begin once, then step until done.
 * Installing this source never activates a layout or moves a school file.
 */
/** Read-only owner preview: never creates/backfills tabs or moves files. */
function VS_previewOrganizedStorageMigration() {
  if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try {
    const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),root=VS_managedRoot(),collections=[];
    VS_LAYOUT_COLLECTIONS.forEach(collection=>{
      const state=VS_layoutState(collection);let records=Object.create(null);
      if(state&&['active','rollingBack'].indexOf(state.phase)>=0)records=VS_sheetRecords(VS_layoutStore(state));
      else {
        const bookId=p.getProperty('VS_MANAGED_SHEET_ID');
        if(bookId){const f=VS_managedFile(bookId);if(f.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');const sheet=SpreadsheetApp.openById(bookId).getSheetByName(collection);if(sheet)records=VS_sheetRecords({sheet:sheet,school:school});else if(p.getProperty('VS_SHEET_MIGRATED_'+collection)==='1')throw new Error('Verified school tab is missing; operator recovery required');}
        if(p.getProperty('VS_SHEET_MIGRATED_'+collection)!=='1'){
          const folders=root.getFoldersByName('records_'+collection);
          if(folders.hasNext()){
            const folder=folders.next();if(folders.hasNext())throw new Error('Duplicate collection folders; operator review required');const files=folder.getFiles(),seen=Object.create(null);let bytes=0;
            while(files.hasNext()){
              const raw=files.next().getBlob().getDataAsString();bytes+=raw.length*4;if(bytes>20*1024*1024)throw new Error('Collection migration exceeds safe limit');const item=JSON.parse(raw);
              if(!item||item.schoolId!==school||typeof item.id!=='string'||!item.data||item.data.schoolId!==school||seen[item.id])throw new Error('Invalid or duplicate legacy record; operator review required');seen[item.id]=true;
              if(records[item.id]&&VS_layoutHash(records[item.id])!==VS_layoutHash(item.data))throw new Error('Migration conflict; both versions retained');records[item.id]=item.data;
            }
          }
        }
      }
      const targets=VS_layoutTargets(collection),partitionCounts=Object.create(null);targets.forEach(name=>partitionCounts[name]=0);
      Object.keys(records).forEach(id=>partitionCounts[targets[VS_layoutPartition(collection,records[id])]]++);
      collections.push({collection:collection,count:Object.keys(records).length,hash:VS_layoutHash(records),partitionCounts:partitionCounts,sourcePhase:state?state.phase:'legacy'});
    });
    const files=VS_layoutBinaryInventory();return {dryRun:true,schoolId:school,rootFolderId:root.getId(),collections:collections,binaryCount:files.length,binaryBytes:files.reduce((sum,f)=>sum+f.size,0),oversizedFileIds:files.filter(f=>f.size>20*1024*1024).map(f=>f.id),limits:{snapshotBytes:20*1024*1024,binaryBytes:20*1024*1024,inventoryEntries:5000},writesPerformed:0};
  }finally{lock.releaseLock();}
}
function VS_beginOrganizedStorageMigration() {
  if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try{const p=PropertiesService.getScriptProperties(),old=p.getProperty('VS_LAYOUT_JOB');if(old)return VS_organizedStorageStatus();
    const school=p.getProperty('VS_MANAGED_SCHOOL_ID');VS_managedRoot();
    const manifest=VS_layoutSnapshot('binary_manifest',VS_layoutBinaryInventory(),'binary_inventory');
    p.setProperty('VS_LAYOUT_JOB',JSON.stringify({version:2,schoolId:school,id:Utilities.getUuid(),phase:'records',collectionCursor:0,binaryCursor:0,binaryManifest:manifest}));return VS_organizedStorageStatus();
  }finally{lock.releaseLock();}
}
function VS_stepOrganizedStorageMigration(){return VS_layoutJobStep(false);}
function VS_rollbackOrganizedStorageMigration(){return VS_layoutJobStep(true);}
function VS_layoutJobStep(rollback) {
  if(VS_jsonEnabled())throw new Error('JSON storage active; Sheet layout changes require owner review');
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try{const p=PropertiesService.getScriptProperties(),raw=p.getProperty('VS_LAYOUT_JOB');if(!raw)throw new Error('Begin organized storage migration first');const job=JSON.parse(raw);
    if(job.version!==2||job.schoolId!==p.getProperty('VS_MANAGED_SCHOOL_ID'))throw new Error('Foreign migration job');
    if(rollback&&['rollingBackRecords','rollingBackFiles','rolledBack'].indexOf(job.phase)<0){job.phase='rollingBackRecords';job.collectionCursor=0;job.binaryCursor=0;}
    if(job.phase==='records'||job.phase==='rollingBackRecords'){
      while(job.collectionCursor<VS_LAYOUT_COLLECTIONS.length){const col=VS_LAYOUT_COLLECTIONS[job.collectionCursor],state=VS_layoutState(col);
        if(rollback&&(!state||['active','rollingBack'].indexOf(state.phase)<0)){job.collectionCursor++;continue;}
        const result=VS_layoutCopy(col,rollback,25);if(result.complete)job.collectionCursor++;break;}
      if(job.collectionCursor===VS_LAYOUT_COLLECTIONS.length)job.phase=rollback?'rollingBackFiles':'files';
    } else if(job.phase==='files'||job.phase==='rollingBackFiles'){
      if(VS_layoutBinaryStep(job,rollback,5))job.phase=rollback?'rolledBack':'complete';
    }
    p.setProperty('VS_LAYOUT_JOB',JSON.stringify(job));return VS_organizedStorageStatus();
  }finally{lock.releaseLock();}
}
function VS_organizedStorageStatus() {
  const p=PropertiesService.getScriptProperties(),raw=p.getProperty('VS_LAYOUT_JOB');if(!raw)return {started:false};const job=JSON.parse(raw);
  if(job.schoolId!==p.getProperty('VS_MANAGED_SCHOOL_ID'))throw new Error('Foreign migration job');
  return {started:true,schoolId:job.schoolId,migrationId:job.id,phase:job.phase,collectionCursor:job.collectionCursor,binaryCursor:job.binaryCursor,
    collections:VS_LAYOUT_COLLECTIONS.map(col=>{const state=VS_layoutState(col);return {collection:col,phase:state?state.phase:'legacy',count:state?state.count:null,reviewCount:state?state.reviewCount||0:0};})};
}

function VS_layoutBytesHash(bytes){return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,bytes).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join('');}
function VS_layoutOwnFolder(folder){const root=VS_managedRoot().getId(),seen={};function own(f){if(f.getId()===root)return true;if(seen[f.getId()])return false;seen[f.getId()]=true;const parents=f.getParents();while(parents.hasNext())if(own(parents.next()))return true;return false;}if(!own(folder))throw new Error('Foreign migration folder');}
function VS_layoutUploadFolders(root,target){const result=[target,root];const old=root.getFoldersByName('Files');if(old.hasNext()){const files=old.next();['Photos','Documents'].forEach(name=>{const matches=files.getFoldersByName(name);if(matches.hasNext())result.push(matches.next());});}['Student_Photos','Teacher_Photos','Staff_Photos','Student_Documents','Teacher_Documents','Staff_Documents','ID_Cards','School_Assets','Other_Files'].forEach(name=>{const matches=root.getFoldersByName(name);if(matches.hasNext())result.push(matches.next());});const seen={};return result.filter(f=>{if(seen[f.getId()])return false;seen[f.getId()]=true;return true;});}

function VS_managedView(b) {
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try{const p=PropertiesService.getScriptProperties(),known=b.knownRevisions||{},groups={},revisions={};
    const collections=['exams','fee_settings','fee_ledger','fee_payments','school_notices','school_config','school_settings'];
    function preview(key,records){const rows=Object.keys(records).filter(id=>!records[id]._syncDeleted&&!records[id].deleted).map(id=>Object.assign({},records[id],{id:id}));rows.sort((a,c)=>Number(c.updatedAt||c.timestamp||0)-Number(a.updatedAt||a.timestamp||0)||a.id.localeCompare(c.id));groups[key]={count:rows.length,rows:rows.slice(0,100)};}
    collections.forEach(col=>{const out=VS_managedRecordUnlocked({collection:col,operation:'read',syncProtocol:2,knownRevision:known[col]});revisions[col]=out.collectionRevision;if(!out.unchanged)preview(col,out.records);});
    ['exam_results','exam_center_results'].forEach(col=>VS_managedSheet(col));
    const revision=JSON.stringify(['exam_results','exam_center_results'].map(col=>p.getProperty('VS_RECORD_REV_'+col)||'legacy'));revisions.examResults=revision;
    if(known.examResults!==revision){const rows=Object.create(null),removed=Object.create(null);['exam_results','exam_center_results'].forEach(col=>{const all=VS_sheetRecords(VS_managedSheet(col));Object.keys(all).forEach(id=>{const row=all[id];if(row._syncDeleted||row.deleted)removed[id]=true;else if(!rows[id]||Number(row.timestamp||row.updatedAt||0)>=Number(rows[id].timestamp||rows[id].updatedAt||0))rows[id]=row;});});Object.keys(removed).forEach(id=>delete rows[id]);preview('examResults',rows);}
    const result={groups:groups,revisions:revisions,previewLimit:100};if(JSON.stringify(result).length>4*1024*1024)throw new Error('View exceeds safe limit');return result;
  }finally{lock.releaseLock();}
}

// Same version-2 record contracts, one lock/checkpoint round-trip per pull.
function VS_managedDelta(b) {
  VS_BACKUP_READ_CACHE=null;
  if(!Array.isArray(b.collections)||b.collections.length>22||new Set(b.collections).size!==b.collections.length||b.collections.some(col=>VS_LAYOUT_COLLECTIONS.indexOf(col)<0||['mobile_sessions','mobile_users','mobile_complaints'].indexOf(col)>=0))throw new Error('Invalid delta collections');
  // Discovery hints only: no Sheets/Drive opens, recovery, writes or ACKs.
  // Normal delta reads verify records; hourly audit detects external edits.
  if(b.headOnly!==undefined&&typeof b.headOnly!=='boolean')throw new Error('Invalid delta mode');
  if(b.headOnly===true){
    // Advisory snapshot only: a concurrent commit may make this hint stale.
    // The subsequent normal delta verifies records under its existing lock.
    // Do not reacquire the writer lock after signed nonce verification here.
    const props=PropertiesService.getScriptProperties().getProperties(),revisions={};
    b.collections.forEach(col=>{revisions[col]=props['VS_RECORD_REV_'+col]||'legacy';});
    return {syncProtocol:2,headOnly:true,revisions:revisions};
  }
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try{const changes={},p=PropertiesService.getScriptProperties(),readContext={};
    let recoveryBackup=null;if(VS_testBackupRecoveryEnabled()&&p.getProperty('VS_LAST_VERIFIED_RECORD_BACKUP')){
      try{recoveryBackup=VS_verifiedRecordBackup(p.getProperty('VS_LAST_VERIFIED_RECORD_BACKUP'));}catch(_){p.setProperty('VS_LAST_RECORD_RECOVERY',JSON.stringify({at:Date.now(),verified:false,needsReview:true,code:'BACKUP_INTEGRITY_UNVERIFIED'}));}
    }
    if(b.knownRecordRevisions!==undefined)VS_validateRecordCheckpoints(b.knownRecordRevisions,b.collections);
    b.collections.forEach(col=>{if(VS_sheetLifecycleEnabled()){changes[col]=VS_managedRecordUnlocked({operation:'read',collection:col,syncProtocol:2,knownRevision:b.knownRevisions&&b.knownRevisions[col],...(b.knownRecordRevisions&&Object.prototype.hasOwnProperty.call(b.knownRecordRevisions,col)?{knownRecordRevisions:b.knownRecordRevisions[col]}:{})},readContext);return;}if(VS_jsonEnabled())VS_jsonStore(col);if(recoveryBackup&&recoveryBackup.records[col])VS_recoverMissingBackupRows(col,VS_managedSheet(col),recoveryBackup);const revision=p.getProperty('VS_RECORD_REV_'+col)||'legacy';if(col==='students_directory'&&b.knownRevisions&&b.knownRevisions[col]===revision)VS_refreshStudentReadable(VS_managedSheet(col));changes[col]=b.knownRevisions&&b.knownRevisions[col]===revision?{records:{},unchanged:true,collectionRevision:revision,syncProtocol:2}:VS_managedRecordUnlocked({operation:'read',collection:col,syncProtocol:2});});
    if(JSON.stringify(changes).length>20*1024*1024)throw new Error('Delta export exceeds safe limit');return {syncProtocol:2,changes:changes};
  }finally{lock.releaseLock();}
}

// JSON category generations are immutable. The single Script Property head is
// the commit point under the existing Sync request lock. Failed/unpublished
// generations and all previous heads remain in Drive as recovery evidence.
function VS_jsonEnabled(){
  const p=PropertiesService.getScriptProperties(),mode=p.getProperty('VS_RECORD_STORAGE');
  const hasJSON=Object.keys(p.getProperties()).some(k=>k.indexOf('VS_JSON_CUTOVER_')===0||k.indexOf('VS_JSON_HEAD_')===0);
  if(mode==='json')return true;
  if(mode&&mode!=='sheets')throw new Error('Unknown school record storage mode');
  if(hasJSON){if(mode==='sheets'&&!VS_sheetLifecycleEnabled())throw new Error('JSON cutover exists; stale Sheet routing blocked');return true;}
  return false; // User-selected default: readable Google Sheets, media in Drive.
}
function VS_jsonValidate(store,value){
  if(!value||value.schemaVersion!==1||value.schoolId!==store.school||value.collection!==store.collection||!value.records||Array.isArray(value.records)||typeof value.records!=='object')throw new Error('JSON category identity mismatch');
  Object.keys(value.records).forEach(id=>{const d=value.records[id];if(!/^[^/]{1,200}$/.test(id)||id==='.'||id==='..'||!d||typeof d!=='object'||Array.isArray(d)||d.schoolId!==store.school)throw new Error('Foreign school record');});
  value.records=Object.assign(Object.create(null),value.records);return value;
}
function VS_jsonRead(store){
  const raw=PropertiesService.getScriptProperties().getProperty('VS_JSON_HEAD_'+store.collection);
  if(!raw)throw new Error('JSON head missing; operator review required');
  const head=JSON.parse(raw),file=VS_managedFile(head.fileId);
  if(head.schoolId!==store.school||head.schemaVersion!==1||file.getDescription()!=='VIDYA_JSON:'+store.school+':'+store.collection+':'+head.hash)throw new Error('JSON category identity mismatch');
  const blob=file.getBlob();if(blob.getBytes().length>20*1024*1024)throw new Error('JSON category exceeds safe limit');
  const value=VS_jsonValidate(store,JSON.parse(blob.getDataAsString()));
  if(VS_layoutHash(value)!==head.hash)throw new Error('JSON readback verification failed');
  return value;
}
function VS_jsonCommit(store,records){
  const p=PropertiesService.getScriptProperties(),key='VS_JSON_HEAD_'+store.collection,previous=p.getProperty(key)||null;
  const value=VS_jsonValidate(store,{schemaVersion:1,schoolId:store.school,collection:store.collection,generation:Utilities.getUuid(),createdAt:new Date().toISOString(),previousHead:previous?JSON.parse(previous):null,records:records});
  const text=JSON.stringify(value);if(Utilities.base64Decode(Utilities.base64Encode(text)).length>20*1024*1024)throw new Error('JSON category exceeds safe limit');
  const folder=VS_managedFolder(VS_managedFolder(VS_managedRoot(),'School JSON'),store.collection),hash=VS_layoutHash(value);
  const file=folder.createFile(store.collection+'_'+value.generation+'.json',text,'application/json');
  file.setDescription('VIDYA_JSON:'+store.school+':'+store.collection+':'+hash);
  VS_setDriveReadOnly(file,true,'Managed by Vidya Saarthi');
  if(VS_layoutHash(VS_jsonValidate(store,JSON.parse(file.getBlob().getDataAsString())))!==hash)throw new Error('JSON readback verification failed');
  if((p.getProperty(key)||null)!==previous)throw new Error('JSON head changed; retry Sync');
  p.setProperty(key,JSON.stringify({schemaVersion:1,schoolId:store.school,fileId:file.getId(),hash:hash,collectionRevision:Utilities.getUuid()}));
  p.setProperty('VS_RECORD_REV_'+store.collection,JSON.parse(p.getProperty(key)).collectionRevision);
  VS_jsonRead(store); // No ACK before independently reading the committed head.
}
function VS_jsonLegacyRecords(collection,school){
  const p=PropertiesService.getScriptProperties(),state=VS_layoutState(collection);
  if(state&&state.phase!=='active'&&state.phase!=='rolledBack')throw new Error('Sheet migration in progress; owner review required');
  if(state&&state.phase==='active')return VS_sheetRecords(VS_layoutStore(state));
  const records=Object.create(null),bookId=p.getProperty('VS_MANAGED_SHEET_ID');
  if(p.getProperty('VS_MANAGED_SHEET_PENDING'))throw new Error('Pending workbook identity requires owner review');
  if(bookId){const f=VS_managedFile(bookId);if(f.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');const tab=SpreadsheetApp.openById(bookId).getSheetByName(collection);if(tab)Object.assign(records,VS_sheetRecords({sheet:tab,school:school}));else if(p.getProperty('VS_SHEET_MIGRATED_'+collection)==='1')throw new Error('Verified school tab is missing; operator recovery required');}
  if(p.getProperty('VS_SHEET_MIGRATED_'+collection)!=='1'){
    const folders=VS_managedRoot().getFoldersByName('records_'+collection);if(folders.hasNext()){
      const folder=folders.next();if(folders.hasNext())throw new Error('Duplicate collection folders; operator review required');
      const files=folder.getFiles(),seen=Object.create(null);let bytes=0;
      while(files.hasNext()){const raw=files.next().getBlob().getDataAsString();bytes+=raw.length*4;if(bytes>20*1024*1024)throw new Error('Collection migration exceeds safe limit');const item=JSON.parse(raw);
        if(!item||typeof item.id!=='string'||item.schoolId!==school||!item.data||item.data.schoolId!==school)throw new Error('Foreign school record');
        if(seen[item.id]||(Object.prototype.hasOwnProperty.call(records,item.id)&&VS_layoutHash(records[item.id])!==VS_layoutHash(item.data)))throw new Error('Migration conflict; both versions retained');
        seen[item.id]=true;records[item.id]=item.data;
      }
    }
  }
  return records;
}
function VS_jsonStore(collection){
  VS_validateManagedCollection(collection);
  const p=PropertiesService.getScriptProperties(),store={json:true,collection:collection,school:p.getProperty('VS_MANAGED_SCHOOL_ID')};
  if(!p.getProperty('VS_JSON_HEAD_'+collection)){
    if(p.getProperty('VS_JSON_CUTOVER_'+collection)==='1')throw new Error('JSON head missing; operator review required');
    const records=VS_jsonLegacyRecords(collection,store.school);
    VS_jsonCommit(store,records);
    if(VS_layoutHash(records)!==VS_layoutHash(VS_jsonRead(store).records))throw new Error('JSON migration verification failed');
    // Invalidate delta cursors only once after verified cutover. Original Sheets
    // are never modified; all metadata, revisions and tombstones are copied.
  }else VS_jsonRead(store);
  const committedHead=JSON.parse(p.getProperty('VS_JSON_HEAD_'+collection));
  if(typeof committedHead.collectionRevision!=='string'||!committedHead.collectionRevision)throw new Error('JSON category identity mismatch');
  p.setProperty('VS_RECORD_REV_'+collection,committedHead.collectionRevision);
  p.setProperty('VS_JSON_CUTOVER_'+collection,'1');
  return store;
}
function VS_jsonPut(store,item){
  const commitStarted=VS_TEST_SYNC_TIMING?Date.now():0;
  if(VS_TEST_SYNC_TIMING)VS_TEST_SYNC_TIMING.storageMode='json';
  if(item.schoolId!==store.school||!item.data||item.data.schoolId!==store.school)throw new Error('Foreign school record');
  if(JSON.stringify(item).length>512*1024)throw new Error('Record too large; upload files separately');
  const records=VS_jsonRead(store).records;records[item.id]=item.data;VS_jsonCommit(store,records);
  if(commitStarted)VS_testSyncTimingAdd('jsonReadCommitMs',commitStarted);
}

// Readable non-student columns derive only from the committed canonical row.
// Never read display cells back into Sync, never overwrite owner columns.
function VS_recordReadableText(value){
  const text=value===undefined||value===null?'':value&&typeof value==='object'&&typeof value.__vsTimestamp==='string'?value.__vsTimestamp:typeof value==='object'?JSON.stringify(value):String(value);
  if(text.length>40000)throw new Error('Readable field exceeds Sheet display limit; canonical record retained');
  return /^[=+\-@]/.test(text)?"'"+text:text;
}
function VS_privateTeacherDisplayField(store,key){return store.collection==='teachers_directory'&&['teacherId','idCardNumber','employeeId'].indexOf(key)>=0;}
function VS_recordReadableHeader(key){return /^[=+\-@]/.test(key)?'Field: '+key:key;}
function VS_recordViewHeaders(sheet,start,width){
  const available=Math.max(0,Math.min(width,sheet.getMaxColumns()-start+1));
  return (available?sheet.getRange(1,start,1,available).getValues()[0]:[]).concat(Array(width-available).fill(''));
}
function VS_refreshRecordReadable(store,item,row){
  if(store.json||store.collection==='students_directory')return;
  const p=PropertiesService.getScriptProperties();
  try{
    if(store.partitions){store.partitions.forEach(part=>VS_refreshRecordReadable(part));return;}
    const key='VS_RECORD_VIEW_FIELDS_'+(store.bookId||'legacy')+':'+store.sheet.getName(),raw=p.getProperty(key);
    const fields=raw?JSON.parse(raw):[];
    if(!Array.isArray(fields)||fields.length>128||fields.some(k=>typeof k!=='string'))throw new Error('Readable view identity requires review');
    const last=store.sheet.getLastRow(),entries=item?[{item:item,row:row}]:[];let nextCursor=null;
    if(!raw&&store.sheet.getMaxColumns()>33&&last>0&&store.sheet.getRange(1,34,last,store.sheet.getMaxColumns()-33).getValues().some(r=>r.some(v=>v!=='')))throw new Error('Readable columns contain owner data; review required');
    if(!item&&last>=2){const start=Math.max(2,Number(p.getProperty(key+'_cursor')||2)),end=Math.min(last,start+99);if(start<=end){store.sheet.getRange(start,1,end-start+1,33).getValues().forEach((v,n)=>{if(v[0])entries.push({item:VS_sheetDecode(store,v),row:start+n});});nextCursor=end+1;}}
    const oldHeaders=['Record ID'].concat(fields.map(VS_recordReadableHeader)),existing=VS_recordViewHeaders(store.sheet,34,oldHeaders.length);
    if(raw?existing.some((v,n)=>v!==oldHeaders[n]&&!(n>0&&VS_privateTeacherDisplayField(store,fields[n-1])&&v==='')):existing.some(v=>v!==''))throw new Error('Readable columns contain owner data; review required');
    const added=[];entries.forEach(e=>Object.keys(e.item.data).sort().forEach(k=>{if(k.indexOf('_sync')!==0&&!VS_privateTeacherDisplayField(store,k)&&fields.indexOf(k)<0){fields.push(k);added.push(k);}}));
    if(fields.length>128)throw new Error('Readable view field capacity exceeded');
    const headers=['Record ID'].concat(fields.map(k=>VS_privateTeacherDisplayField(store,k)?'':VS_recordReadableHeader(k)));
    const nextStart=34+oldHeaders.length,available=Math.max(0,Math.min(added.length,store.sheet.getMaxColumns()-nextStart+1));
    if(available&&store.sheet.getRange(1,nextStart,Math.max(last,1),available).getValues().some(r=>r.some(v=>v!=='')))throw new Error('Readable columns contain owner data; review required');
    if(store.sheet.getMaxColumns()<33+headers.length)store.sheet.insertColumnsAfter(store.sheet.getMaxColumns(),33+headers.length-store.sheet.getMaxColumns());
    const retireTeacherNumbers=fields.some((k,n)=>VS_privateTeacherDisplayField(store,k)&&existing[n+1]!=='');
    if(retireTeacherNumbers){
      // Retire verified generated view columns only; canonical identity stays.
      fields.forEach((k,n)=>{if(VS_privateTeacherDisplayField(store,k)&&last>1)store.sheet.getRange(2,35+n,last-1,1).setValues(Array.from({length:last-1},()=>['']));});
    }
    if(!raw||added.length||retireTeacherNumbers){
      store.sheet.getRange(1,34,1,headers.length).setValues([headers]);SpreadsheetApp.flush();
      if(JSON.stringify(store.sheet.getRange(1,34,1,headers.length).getValues()[0])!==JSON.stringify(headers))throw new Error('Readable view header verification failed');
      p.setProperty(key,JSON.stringify(fields));
    }
    // At most 100 backfill rows; batch adjacent rows without touching gaps or
    // owner cells. Keep readback verification before advancing the cursor.
    const batches=[];
    entries.forEach(e=>{const d=e.item.data,values=[e.item.layoutRedirect||d._syncDeleted?'':VS_recordReadableText(e.item.id)].concat(fields.map(k=>e.item.layoutRedirect||d._syncDeleted||VS_privateTeacherDisplayField(store,k)?'':VS_recordReadableText(d[k]))),lastBatch=batches[batches.length-1];
      if(lastBatch&&lastBatch.row+lastBatch.values.length===e.row)lastBatch.values.push(values);
      else batches.push({row:e.row,values:[values]});
    });
    batches.forEach(batch=>{const range=store.sheet.getRange(batch.row,34,batch.values.length,headers.length);range.setValues(batch.values);SpreadsheetApp.flush();VS_verifyStudentReadable(batch.values,range.getValues());});
    // New fields must be projected to prior rows before hiding canonical data.
    if(added.length&&last>2)p.setProperty(key+'_cursor','2');else if(nextCursor!==null)p.setProperty(key+'_cursor',String(nextCursor));
    if(store.sheet.hideColumns&&Number(p.getProperty(key+'_cursor')||2)>last)store.sheet.hideColumns(1,33);
    p.setProperty('VS_RECORD_READABLE_STATUS_'+store.collection,'available; existing rows may require bounded backfill');
  }catch(_){p.setProperty('VS_RECORD_READABLE_STATUS_'+store.collection,'blocked: owner columns or display limits require review; canonical records retained');}
}

// Immutable, category-scoped JSON backups of verified Sheet records. Sheets
// remain authoritative. Sync receives no write ACK until this file readback
// succeeds; a committed Sheet write with a failed backup retries the same op.
function VS_recordJsonBackup(store,item){
  if(store.json||VS_sheetLifecycleEnabled()||PropertiesService.getScriptProperties().getProperty('VS_RECORD_JSON_BACKUPS')==='off')return null;
  VS_validateManagedCollection(store.collection);
  if(!item||item.schoolId!==store.school||!item.data||item.data.schoolId!==store.school||typeof item.id!=='string')throw new Error('Foreign school record');
  const value={schemaVersion:1,backupKind:'sheet_record_revision',schoolId:store.school,collection:store.collection,id:item.id,recordRevision:item.data._syncRevision||'',data:item.data};
  const text=JSON.stringify(value,null,2);if(Utilities.base64Decode(Utilities.base64Encode(text)).length>1024*1024)throw new Error('Record JSON backup exceeds safe limit');
  const hash=VS_layoutHash(value),root=VS_managedRoot(),folder=VS_managedFolder(VS_managedFolder(VS_managedFolder(root,'Backups'),'Record_JSON'),store.collection);
  const name=VS_layoutHash(item.id)+'_'+hash+'.json',marker='VIDYA_RECORD_JSON:'+store.school+':'+store.collection+':'+hash;
  const matches=folder.getFilesByName(name);let file;
  if(matches.hasNext()){file=matches.next();if(matches.hasNext())throw new Error('Record JSON backup collision; retained for review');if(file.getDescription()!==marker){if(file.getDescription()||VS_layoutHash(JSON.parse(VS_managedFile(file.getId()).getBlob().getDataAsString()))!==hash)throw new Error('Record JSON backup collision; retained for review');file.setDescription(marker);}}
  else {file=folder.createFile(name,text,'application/json');file.setDescription(marker);VS_setDriveReadOnly(file,true,'Managed by Vidya Saarthi');}
  const verified=VS_managedFile(file.getId()),blob=verified.getBlob();
  if(blob.getBytes().length>1024*1024||VS_layoutHash(JSON.parse(blob.getDataAsString()))!==hash)throw new Error('Record JSON backup readback failed');
  return {fileId:file.getId(),fileUrl:'https://drive.google.com/file/d/'+file.getId()+'/view',sha256:hash,recordRevision:value.recordRevision};
}
// Owner-editor export of existing managed Sheet rows; five records per call,
// no scheduler, queue changes, restore or second synchronization engine.
function VS_exportExistingRecordJsonBackups(){
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try{
    VS_managedRoot();if(VS_jsonEnabled())throw new Error('Sheet JSON export requires Sheet authority');
    if(PropertiesService.getScriptProperties().getProperty('VS_RECORD_JSON_BACKUPS')==='off')throw new Error('Record JSON export is disabled');
    const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),key='VS_RECORD_JSON_EXPORT',raw=p.getProperty(key);
    const job=raw?JSON.parse(raw):{schemaVersion:1,schoolId:school,collectionIndex:0,lastId:''};
    if(job.schemaVersion!==1||job.schoolId!==school||!Number.isInteger(job.collectionIndex)||job.collectionIndex<0||job.collectionIndex>VS_LAYOUT_COLLECTIONS.length||typeof job.lastId!=='string')throw new Error('JSON export identity mismatch');
    let exported=0;
    while(job.collectionIndex<VS_LAYOUT_COLLECTIONS.length&&exported<5){
      const collection=VS_LAYOUT_COLLECTIONS[job.collectionIndex],records=VS_jsonLegacyRecords(collection,school),ids=Object.keys(records).sort().filter(id=>id>job.lastId);
      for(const id of ids){if(exported>=5)break;VS_recordJsonBackup({collection:collection,school:school},{id:id,schoolId:school,data:records[id]});job.lastId=id;exported++;p.setProperty(key,JSON.stringify(job));}
      if(!ids.length||job.lastId===ids[ids.length-1]){job.collectionIndex++;job.lastId='';p.setProperty(key,JSON.stringify(job));}
    }
    return {schoolId:school,exported:exported,complete:job.collectionIndex===VS_LAYOUT_COLLECTIONS.length,sourceSheetsChanged:false};
  }finally{lock.releaseLock();}
}

// Sheet-only protocol. Sync State contains hashes/revisions/deletion markers,
// never student names, contact details, photos or record payloads.
function VS_sheetLifecycleEnabled(){return PropertiesService.getScriptProperties().getProperty('VS_SHEET_LIFECYCLE')!=='off';}
function VS_syncStateSheet(create,collection,readContext){
  if(collection)VS_validateManagedCollection(collection);
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID');
  let id=p.getProperty('VS_SYNC_STATE_SHEET_ID'),book;
  if(!id){
    if(!create)return null;
    const pending=p.getProperty('VS_SYNC_STATE_PENDING');
    if(pending){id=pending;const f=DriveApp.getFileById(id);if(f.getDescription()!=='VIDYA_SYNC_STATE:'+school)throw new Error('Sync state identity mismatch');f.moveTo(VS_managedFolder(VS_managedRoot(),'School Data'));VS_managedFile(id);book=SpreadsheetApp.openById(id);}
    else {book=SpreadsheetApp.create('Vidya Saarthi Sync State');id=book.getId();const f=DriveApp.getFileById(id);f.setDescription('VIDYA_SYNC_STATE:'+school);p.setProperty('VS_SYNC_STATE_PENDING',id);f.moveTo(VS_managedFolder(VS_managedRoot(),'School Data'));}
    let tab=book.getSheetByName('Record Heads');if(!tab){tab=book.insertSheet('Record Heads');tab.getRange(1,1,1,2).setValues([['Record key hash','Verified sync metadata']]);}
    p.setProperty('VS_SYNC_STATE_SHEET_ID',id);p.deleteProperty('VS_SYNC_STATE_PENDING');
  }else {
    const verified=readContext&&readContext.syncStateBook;
    if(verified&&verified.id===id&&verified.school===school)book=verified.book;
    else {const f=VS_managedFile(id);if(f.getDescription()!=='VIDYA_SYNC_STATE:'+school||f.isTrashed())throw new Error('Sync state unavailable; recovery requires review');book=SpreadsheetApp.openById(id);}
  }
  if(readContext)readContext.syncStateBook={id:id,school:school,book:book};
  let sheet=book.getSheetByName(collection||'Record Heads');if(!sheet&&create&&collection){sheet=book.insertSheet(collection);sheet.getRange(1,1,1,2).setValues([['Record key hash','Verified sync metadata']]);}if(!sheet&&collection)return null;if(!sheet)throw new Error('Sync state unavailable; recovery requires review');return sheet;
}
function VS_recordHead(collection,id,readContext){
  const sheet=VS_syncStateSheet(false,collection,readContext),last=sheet?sheet.getLastRow():0;if(last<2)return null;
  const key=VS_layoutHash([collection,id]),matches=sheet.getRange(2,1,last-1,1).createTextFinder(key).matchEntireCell(true).matchCase(true).findAll();
  if(matches.length>1)throw new Error('Duplicate sync state; review required');
  if(!matches.length)return null;const row=matches[0].getRow(),head=JSON.parse(sheet.getRange(row,2,1,1).getValues()[0][0]);
  if(head.schoolId!==PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID')||head.collection!==collection||head.id!==id)throw new Error('Sync state identity mismatch');return {row:row,head:head};
}
function VS_saveRecordHead(store,item){
  if(!VS_sheetLifecycleEnabled()||store.json||store.backup)return;
  // Reuse only the workbook verified within this locked save. Head contents
  // are never cached: duplicate detection and post-flush readback remain fresh.
  // This context cannot survive this call or cross a school/workbook identity.
  const context={},d=item.data,sheet=VS_syncStateSheet(true,store.collection,context),old=VS_recordHead(store.collection,item.id,context);
  const head={schoolId:store.school,collection:store.collection,id:item.id,revision:d._syncRevision||'',operationId:d._syncOperationId||'',requestHash:d._syncRequestHash||'',deleted:d._syncDeleted===true,generation:d.mobileStableId||d._syncDeletedOwner||'',retiredGenerations:d._syncRetiredStudentGenerations||[],payloadHash:VS_layoutHash(d)};
  // A verified identical head already is the receipt after a lost ACK.
  // Avoid rewriting the sync-state row and flushing on every safe retry.
  if(old&&VS_layoutHash(old.head)===VS_layoutHash(head))return;
  const row=old?old.row:Math.max(2,sheet.getLastRow()+1);if(row>sheet.getMaxRows())sheet.insertRowsAfter(sheet.getMaxRows(),100);
  sheet.getRange(row,1,1,2).setValues([[VS_layoutHash([store.collection,item.id]),JSON.stringify(head)]]);SpreadsheetApp.flush();
  if(VS_layoutHash(VS_recordHead(store.collection,item.id,context).head)!==VS_layoutHash(head))throw new Error('Sync state verification failed');
}
function VS_missingRecordHeads(store,records,readContext){
  if(!VS_sheetLifecycleEnabled())return [];
  const sheet=VS_syncStateSheet(false,store.collection,readContext);if(!sheet||sheet.getLastRow()<2)return [];
  const missing=[],seen=new Set();
  sheet.getRange(2,1,sheet.getLastRow()-1,2).getValues().forEach(row=>{
    if(!row[0]&&!row[1])return;
    const h=JSON.parse(row[1]);
    if(h.schoolId!==store.school||h.collection!==store.collection||typeof h.id!=='string'||!h.id||row[0]!==VS_layoutHash([store.collection,h.id])||seen.has(h.id))throw new Error('Sync state identity mismatch');
    seen.add(h.id);
    if(!Object.prototype.hasOwnProperty.call(records,h.id))missing.push({id:h.id,revision:h.revision,deleted:h.deleted,generation:h.generation,retiredGenerations:h.retiredGenerations||[]});
    else if(VS_layoutHash(records[h.id])!==h.payloadHash)throw new Error('External Sheet edit requires review');
  });
  return missing;
}
function VS_recoverSheetRecord(b,store){
  if(!VS_sheetLifecycleEnabled()||b.syncProtocol!==2||!b.data||b.data.schoolId!==store.school)throw new Error('Verified Sheet recovery required');
  const saved=VS_recordHead(b.collection,b.id),current=VS_sheetItem(store,b.id);
  if(!saved||saved.head.deleted||saved.head.revision!==b.expectedRecordRevision||VS_layoutHash(b.data)!==saved.head.payloadHash)throw new Error('Recovery revision or content mismatch');
  if(current){if(VS_layoutHash(current.data)!==saved.head.payloadHash)throw new Error('Record revision conflict');}
  else VS_sheetPut(store,{id:b.id,schoolId:store.school,data:b.data});
  PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+b.collection,Utilities.getUuid());
  return {syncProtocol:2,recordRevision:saved.head.revision,recovered:true};
}
function VS_restoreDeletedWorkbook(id,school){
  const file=VS_managedFile(id);if(file.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');
  if(file.isTrashed()) {file.setTrashed(false);if(file.isTrashed())throw new Error('School workbook restore unverified');}
  return file;
}
// Retirement is generation-bound. Salary, attendance and complaint history are
// retained; only current access and generated cards/schedules are revoked.
function VS_teacherGeneration(data,id){return data.mobileStableId||data._syncDeletedOwner||id;}
function VS_isTeacherAccessRecord(collection,data,id,parentId,parent){
  if(!data||data._syncDeleted||data.role==='student'||data.ownerRole==='student')return false;
  const generation=VS_teacherGeneration(parent,parentId),teacherId=parent.teacherId||parentId;
  if(data.personId!=null)return data.personId===generation&&(data.role==='teacher'||data.ownerRole==='teacher'||typeof data.teacherId==='string');
  if(collection==='mobile_users'&&id===Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,'teacher/'+generation,Utilities.Charset.UTF_8).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join(''))return true;
  return data.teacherId===teacherId||data.teacherDocumentId===parentId||collection==='mobile_sessions'&&data.role==='teacher'&&data.documentId===parentId;
}
function VS_referencedDriveFileIds(value){
  if(typeof value!=='string')return [];
  const path=value.match(/^https:\/\/drive\.google\.com\/file\/d\/([A-Za-z0-9_-]{1,200})(?:\/|[?#]|$)/);if(path)return [path[1]];
  if(!/^https:\/\/drive\.google\.com\/uc\?/.test(value))return [];
  const found=[];for(const pair of value.split('#')[0].split('?').slice(1).join('?').split('&')){
    const split=pair.indexOf('=');if(split<0)continue;
    try{const key=decodeURIComponent(pair.slice(0,split).replace(/\+/g,' ')),id=decodeURIComponent(pair.slice(split+1).replace(/\+/g,' '));if(key==='id'&&/^[A-Za-z0-9_-]{1,200}$/.test(id))found.push(id);}catch(_){}
  }
  return [...new Set(found)];
}
function VS_collectRetirementReferences(value,references,depth,budget){
  if(depth>16||--budget.remaining<0){references.retirementScanComplete=false;return;}
  if(!value||typeof value!=='object')return;
  for(const key of Object.keys(value)){
    if(--budget.remaining<0){references.retirementScanComplete=false;return;}
    // Field-revision maps use file-field names for revision UUIDs, not Drive IDs.
    // Cleanup plans are receipts too; neither may become a file ownership claim.
    if(key.indexOf('_sync')===0&&['_syncDeletedFileId','_syncRecycleFileId'].indexOf(key)<0)continue;
    const item=value[key];if((key==='fileId'||/FileId$/.test(key))&&typeof item==='string')references.add(item);
    else if(typeof item==='string')VS_referencedDriveFileIds(item).forEach(id=>references.add(id));
    else VS_collectRetirementReferences(item,references,depth+1,budget);
    if(references.retirementScanComplete===false)return;
  }
}
function VS_personRetirementReferences(collection,parentId){
  const references=new Set();references.retirementScanComplete=true;
  for(const category of VS_LAYOUT_COLLECTIONS){
    const store=VS_managedSheet(category),records=VS_sheetRecords(store);
    if(VS_missingRecordHeads(store,records).some(head=>!head.deleted&&!(category===collection&&head.id===parentId))){references.retirementScanComplete=false;return references;}
    for(const id of Object.keys(records)){
      if(category===collection&&id===parentId||records[id]._syncDeleted)continue;
      VS_collectRetirementReferences(records[id],references,0,{remaining:10000});
      if(references.retirementScanComplete===false)return references;
    }
  }
  return references;
}
function VS_retireTeacherAccess(parentId,parent,operationId){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),generation=VS_teacherGeneration(parent,parentId),cleanup=new Set(parent.photoFileId?[parent.photoFileId]:[]);
  for(const collection of ['documents','teacher_schedules','mobile_sessions','mobile_users']){
    const store=VS_managedSheet(collection),records=VS_sheetRecords(store);
    for(const id of Object.keys(records)){
      const row=records[id];
      if(row._syncDeleted&&row._syncDeletedOwner===generation){if(row._syncDeletedFileId)cleanup.add(row._syncDeletedFileId);continue;}
      if(!VS_isTeacherAccessRecord(collection,row,id,parentId,parent))continue;
      const data={schoolId:school,_syncDeleted:true,_syncRevision:Utilities.getUuid(),_syncOperationId:VS_layoutHash([operationId,collection,id]),_syncDeletedOwner:generation};
      if(collection==='documents'){data.documentRevision=row.documentRevision||'';if(row.fileId)data._syncDeletedFileId=row.fileId;}
      VS_sheetPut(store,{id:id,schoolId:school,data:data});
      if(data._syncDeletedFileId)cleanup.add(data._syncDeletedFileId);
      PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+collection,Utilities.getUuid());
    }
  }
  if(cleanup.size){const references=VS_personRetirementReferences('teachers_directory',parentId);cleanup.forEach(fileId=>VS_removeStudentOwnedFile(fileId,parentId,generation,references));}
}
function VS_guardTeacherDependent(b,existing){
  const data=b.data;if(!data||data.ownerRole==='student'||data.role==='student')return;
  const explicit=data.ownerRole==='teacher'||data.role==='teacher'||['teacher_salary','teacher_attendance','teacher_schedules'].indexOf(b.collection)>=0;
  if(!data.teacherId&&!(explicit&&data.personId))return;
  const teachers=VS_sheetRecords(VS_managedSheet('teachers_directory')),matches=Object.keys(teachers).filter(id=>data.teacherId?(teachers[id].teacherId||teachers[id]._syncRetiredTeacherId||id)===data.teacherId:VS_teacherGeneration(teachers[id],id)===data.personId);
  // A historical payroll correction retains its exact previously verified
  // owner. It cannot create a row or assign that history to a new generation.
  const history=b.collection==='teacher_salary'&&existing&&!existing.data._syncDeleted&&['teacherId','personId','staffId','employeeId'].every(key=>existing.data[key]===data[key]);
  if(history)return;
  if(matches.some(id=>teachers[id]._syncDeleted||teachers[id].active===false))throw new Error('Teacher generation was retired; stale dependent rejected');
  if(explicit&&data.personId){
    if(matches.length!==1)throw new Error('New teacher parent must sync first');
    if(VS_teacherGeneration(teachers[matches[0]],matches[0])!==data.personId)throw new Error('Teacher generation was retired; stale dependent rejected');
  }
}
function VS_validateTeacherPayrollIdentity(parentId,data){
  const employee=String(data.teacherId||parentId).trim().toLowerCase(),teachers=VS_sheetRecords(VS_managedSheet('teachers_directory'));
  if(!employee||employee.length>200)throw new Error('Invalid teacher payroll identity');
  for(const id of Object.keys(teachers))if(id!==parentId&&String(teachers[id].teacherId||teachers[id]._syncRetiredTeacherId||id).trim().toLowerCase()===employee)throw new Error('Teacher payroll identity already assigned');
  const directory=VS_sheetItem(VS_managedSheet('school_settings'),'staff_payroll_directory'),staff=directory&&directory.data.staff||[];
  if(staff.some(row=>String(row.employeeId||'').trim().toLowerCase()===employee))throw new Error('Teacher payroll identity already assigned');
}
function VS_validateStaffPayrollDirectory(data,existing){
  if(!Array.isArray(data.staff)||data.staff.length>1000)throw new Error('Invalid staff payroll directory');
  const ids=new Set(),employees=new Set(),teachers=VS_sheetRecords(VS_managedSheet('teachers_directory'));
  const teacherIds=new Set(Object.keys(teachers).map(id=>String(teachers[id].teacherId||teachers[id]._syncRetiredTeacherId||id).trim().toLowerCase()));
  data.staff.forEach(row=>{const employee=String(row&&row.employeeId||'').trim().toLowerCase();if(!row||typeof row.id!=='string'||!row.id||row.id.length>200||row.id.indexOf('/')>=0||ids.has(row.id)||employee&&(employee.length>60||employees.has(employee)||teacherIds.has(employee)))throw new Error('Staff employee identity conflict');ids.add(row.id);if(employee)employees.add(employee);});
  const previous=existing&&existing.data&&existing.data.staff||[];
  previous.forEach(row=>{const next=data.staff.find(item=>item.id===row.id);if(!next||String(row.employeeId||'').trim()&&next.employeeId!==row.employeeId)throw new Error('Retire staff with active false; payroll identity is permanent');});
}

function VS_studentGeneration(data,id){return data.mobileStableId||id;}
function VS_isStudentOwnedRecord(collection,data,id,stable,aliases){
  if(!data||data._syncDeleted)return false;
  if(data.personId!=null)return data.personId===stable && data.role!=='teacher'&&data.ownerRole!=='teacher';
  if(data.role==='teacher'||data.ownerRole==='teacher')return false;
  if(collection==='mobile_users'&&id===Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256,'student/'+stable,Utilities.Charset.UTF_8).map(v=>('0'+((v+256)%256).toString(16)).slice(-2)).join(''))return true;
  return ['studentId','studentDocId','studentDocumentId','documentId','oldStudentId','previousStudentId'].some(k=>typeof data[k]==='string'&&aliases.indexOf(data[k])>=0) || collection==='student_scan_index'&&aliases.indexOf(id)>=0;
}
function VS_deleteStudentOwnedRecords(parentId,parent,operationId,replacement){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),stable=VS_studentGeneration(parent,parentId),aliases=[parentId].concat(Array.isArray(parent.previousStudentIds)?parent.previousStudentIds:[]);
  // Exact explicit owner references only; never guess from names or roll alone.
  const categories=['documents','attendance_records','attendance_logs','fee_ledger','fee_payments','exam_results','exam_center_results','student_scan_index','mobile_sessions','mobile_users','mobile_complaints'];
  const cleanup=new Set(parent.photoFileId?[parent.photoFileId]:[]),deletedRecords=[{collection:'students_directory',id:parentId}];
  categories.forEach(collection=>{
    const store=VS_managedSheet(collection),records=VS_sheetRecords(store);
    Object.keys(records).forEach(id=>{const row=records[id];if(row._syncDeleted&&row._syncDeletedOwner===stable){deletedRecords.push({collection:collection,id:id});if(row._syncDeletedFileId)cleanup.add(row._syncDeletedFileId);}if(!VS_isStudentOwnedRecord(collection,row,id,stable,aliases))return;
      deletedRecords.push({collection:collection,id:id});
      const data={schoolId:school,_syncDeleted:true,_syncRevision:Utilities.getUuid(),_syncOperationId:VS_layoutHash([operationId,collection,id]),_syncDeletedOwner:stable};
      if(collection==='documents'){data.documentRevision=row.documentRevision||'';if(row.fileId)data._syncDeletedFileId=row.fileId;}
      VS_sheetPut(store,{id:id,schoolId:school,data:data});
      if(data._syncDeletedFileId)cleanup.add(data._syncDeletedFileId);
      if(row.photoFileId)cleanup.add(row.photoFileId);
      PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+collection,Utilities.getUuid());
    });
  });
  VS_removeStudentRecordJsonBackups(deletedRecords);
  if(cleanup.size){const references=VS_studentFileReferences(parentId,stable);function protect(value){if(!value||typeof value!=='object')return;Object.keys(value).forEach(k=>{if((k==='fileId'||/FileId$/.test(k))&&typeof value[k]==='string')references.add(value[k]);else protect(value[k]);});}protect(replacement);cleanup.forEach(fileId=>VS_removeStudentOwnedFile(fileId,parentId,stable,references));}
}

function VS_studentFileReferences(parentId,stable){
  return VS_personRetirementReferences('students_directory',parentId);
}
function VS_removeStudentOwnedFile(fileId,parentId,stable,references){
  if(!fileId)return 'none';
  if(references.retirementScanComplete===false)return 'retained-unverified';
  if(references.has(fileId))return 'retained-shared';
  const file=VS_managedFile(fileId);if(!file.isTrashed())VS_trashManagedFile(file);
  if(!file.isTrashed())throw new Error('Student file deletion not acknowledged');return 'deleted';
}

// One bulk metadata seed per original collection; no per-record Drive files.
// Existing heads always win over a legacy source and cannot be rewritten here.
function VS_seedRecordHeads(store,records,readContext){
  if(!VS_sheetLifecycleEnabled()||store.json||store.partitions)return;
  const p=PropertiesService.getScriptProperties(),key='VS_HEAD_SEEDED_'+store.collection+':'+p.getProperty('VS_MANAGED_SHEET_ID');
  if(p.getProperty(key)==='1')return;
  const ids=Object.keys(records);if(!ids.length){p.setProperty(key,'1');return;}
  const sheet=VS_syncStateSheet(true,store.collection,readContext),last=sheet.getLastRow(),known={};
  if(last>=2)sheet.getRange(2,1,last-1,2).getValues().forEach(row=>{if(row[0])known[row[0]]=true;});
  const rows=[];ids.forEach(id=>{const d=records[id],hash=VS_layoutHash([store.collection,id]);if(known[hash]||!d._syncRevision)return;rows.push([hash,JSON.stringify({schoolId:store.school,collection:store.collection,id:id,revision:d._syncRevision,operationId:d._syncOperationId||'',requestHash:d._syncRequestHash||'',deleted:d._syncDeleted===true,generation:d.mobileStableId||d._syncDeletedOwner||'',retiredGenerations:d._syncRetiredStudentGenerations||[],payloadHash:VS_layoutHash(d)})]);});
  if(rows.length){const start=last+1;if(start+rows.length-1>sheet.getMaxRows())sheet.insertRowsAfter(sheet.getMaxRows(),start+rows.length-1-sheet.getMaxRows());sheet.getRange(start,1,rows.length,2).setValues(rows);SpreadsheetApp.flush();if(VS_layoutHash(sheet.getRange(start,1,rows.length,2).getValues())!==VS_layoutHash(rows))throw new Error('Sync state verification failed');}
  p.setProperty(key,'1');
}

function VS_createSheetBackup(){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),snapshot=VS_managedBackupSnapshot({schoolId:school});
  if(snapshot.recordsComplete!==true)throw new Error('Full record census unavailable; backup not verified');
  const book=SpreadsheetApp.create('School Sheet Backup '+Date.now()),file=DriveApp.getFileById(book.getId());
  file.setDescription('VIDYA_SHEET_BACKUP_PENDING:'+school);file.moveTo(VS_managedFolder(VS_managedRoot(),'Backups'));
  Object.keys(snapshot.records).forEach(collection=>{
    const records=snapshot.records[collection],sheet=book.insertSheet(collection);
    if(sheet.getMaxColumns()<33)sheet.insertColumnsAfter(sheet.getMaxColumns(),33-sheet.getMaxColumns());
    sheet.getRange(1,1,1,33).setValues([['Record Key','School ID','Revision','Deleted','Operation ID','Display Name'].concat(Array.from({length:27},(_,n)=>'Data '+(n+1)))]);
    const rows=Object.keys(records).map(id=>{const d=records[id],text=JSON.stringify({id:id,schoolId:school,data:d}),label=String(d.name||d.studentName||d.title||'').slice(0,200),row=[Utilities.base64EncodeWebSafe(id),school,d._syncRevision||'',d._syncDeleted?'YES':'NO',d._syncOperationId||'',/^[=+\-@]/.test(label)?"'"+label:label];for(let n=0;n<27;n++){const part=text.slice(n*20000,(n+1)*20000);row.push(part?JSON.stringify(part):'');}return row;});
    if(rows.length){if(rows.length+1>sheet.getMaxRows())sheet.insertRowsAfter(sheet.getMaxRows(),rows.length+1-sheet.getMaxRows());sheet.getRange(2,1,rows.length,33).setValues(rows);SpreadsheetApp.flush();}
    if(VS_layoutHash(VS_sheetRecords({sheet:sheet,school:school,collection:collection}))!==VS_layoutHash(records))throw new Error('Sheet backup readback verification failed');
  });
  file.setDescription('VIDYA_SHEET_BACKUP:'+school);
  return {fileId:file.getId(),fileUrl:'https://docs.google.com/spreadsheets/d/'+file.getId()+'/edit',backupFormat:'sheets',verified:true,documentBinariesIncluded:false};
}

// Delete only individually identified legacy record snapshots for the explicit
// student cascade. Mixed-school/full-school archives are never broadly erased.
function VS_removeStudentRecordJsonBackups(deleted){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),root=VS_managedRoot();
  function child(folder,name){const it=folder.getFoldersByName(name);if(!it.hasNext())return null;const result=it.next();if(it.hasNext())throw new Error('Duplicate backup folder; review required');return result;}
  const backups=child(root,'Backups'),records=backups&&child(backups,'Record_JSON');if(!records)return;
  const groups={};deleted.forEach(r=>(groups[r.collection]||(groups[r.collection]=new Set())).add(r.id));
  Object.keys(groups).forEach(collection=>{const folder=child(records,collection);if(!folder)return;const files=folder.getFiles(),prefixes=new Set([...groups[collection]].map(id=>VS_layoutHash(id)));let count=0;
    while(files.hasNext()){if(++count>5000)throw new Error('Student backup cleanup requires bounded owner review');const file=files.next();if(!prefixes.has(file.getName().split('_')[0]))continue;
      const value=JSON.parse(VS_managedFile(file.getId()).getBlob().getDataAsString()),hash=VS_layoutHash(value);
      if(value.schoolId!==school||value.collection!==collection||!groups[collection].has(value.id)||file.getDescription()!=='VIDYA_RECORD_JSON:'+school+':'+collection+':'+hash)throw new Error('Student backup cleanup identity mismatch');
      VS_trashManagedFile(file);if(!file.isTrashed())throw new Error('Student backup deletion not acknowledged');
    }
  });
}

function VS_collectionUsesJson(collection){return VS_jsonEnabled()&&(!VS_sheetLifecycleEnabled()||PropertiesService.getScriptProperties().getProperty('VS_SHEET_CUTOVER_'+collection)!=='1');}
function VS_migrateJsonCategoryToSheets(collection,readContext){
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),key='VS_SHEET_CUTOVER_'+collection;
  if(p.getProperty(key)==='1')return VS_legacySheet(collection,readContext);
  const head=p.getProperty('VS_JSON_HEAD_'+collection),proofKey='VS_SHEET_SOURCE_'+collection,proof=head||'legacy';
  if(p.getProperty(proofKey)&&p.getProperty(proofKey)!==proof)throw new Error('JSON source changed during Sheet cutover; review required');
  const records=head?VS_jsonRead({json:true,school:school,collection:collection}).records:VS_jsonLegacyRecords(collection,school);
  const store=VS_legacySheet(collection,readContext),current=VS_sheetRecords(store);
  if(Object.keys(current).some(id=>!Object.prototype.hasOwnProperty.call(records,id)))throw new Error('Sheet cutover contains unrelated rows; review required');
  p.setProperty(proofKey,proof);let copied=0;
  for(const id of Object.keys(records)){
    if(current[id]&&VS_layoutHash(current[id])===VS_layoutHash(records[id]))continue;
    if(copied>=100)throw new Error('School data organization in progress; retry Sync. Pending data retained');
    VS_sheetPut(store,{id:id,schoolId:school,data:records[id]});copied++;
  }
  if(VS_layoutHash(VS_sheetRecords(store))!==VS_layoutHash(records))throw new Error('Sheet cutover verification failed');
  VS_seedRecordHeads(store,records);
  p.setProperty(key,'1');p.setProperty('VS_RECORD_REV_'+collection,Utilities.getUuid());
  return store;
}

function VS_reusableStudentChild(b,existing){
  if(!VS_sheetLifecycleEnabled()||!existing||!existing.data._syncDeleted||b.syncProtocol!==2||b.operation!=='write'||!b.data||!b.data.personId||!b.data.studentId||['fee_payments','fee_ledger','attendance_records','attendance_logs','exam_results','exam_center_results','student_scan_index'].indexOf(b.collection)<0)return false;
  const owner=existing.data._syncDeletedOwner;if(owner===b.data.personId)return false;
  const parent=VS_sheetItem(VS_managedSheet('students_directory'),b.data.studentId);
  return !!(parent&&!parent.data._syncDeleted&&parent.data.mobileStableId===b.data.personId&&(owner||parent.data.replacesStudentGeneration));
}

// Return verified per-operation receipts before the broker's 90-second deadline.
// Unstarted operations have no receipt: the durable central queue retains them.
// This bounds admission of additional work, not the duration of a Google RPC.
function VS_managedAttendanceBatch(b) {
  if(!Array.isArray(b.operations)||b.operations.length>25)throw new Error('Invalid attendance batch');
  const seen=new Set();
  b.operations.forEach(op=>{
    if(!op||!/^[a-f0-9]{64}$/.test(op.operationId||'')||seen.has(op.operationId)||
       !op.request||typeof op.request!=='object'||Array.isArray(op.request))throw new Error('Invalid attendance operation');
    seen.add(op.operationId);
  });
  const acknowledgements=[],started=Date.now(),budget=45000;let longest=0;
  for(const op of b.operations){
    const elapsed=Date.now()-started;
    if(acknowledgements.length&&(elapsed>=budget||elapsed+longest>=budget))break;
    const before=Date.now();
    try{
     const classBatch=op.request.action==='mobile_class_commit';
     const result=VS_managedMobile(Object.assign({},op.request,{action:classBatch?'mobile_class_commit':'mobile_mark_attendance',operationId:op.operationId}),b.lease,true);
     if(classBatch)acknowledgements.push({operationId:op.operationId,success:result.classComplete===true,
      progress:result.classComplete!==true,verifiedCount:result.verifiedCount,submissionHash:result.submissionHash});
     else acknowledgements.push({operationId:op.operationId,success:true});
    }
    catch(e){const authoritative=/School (session expired|record or ID|licence|is closed)|already recorded|outside the school schedule|capture date needs school review|Attendance can be marked|own school ID|Accurate school location|check-out is disabled|verified absent by the school|Attendance identity changed|Class attendance .*school review|Class attendance .*conflict/.test(e.message||'');acknowledgements.push({operationId:op.operationId,success:false,authoritative:authoritative});}
    longest=Math.max(longest,Date.now()-before);
  }
  return {acknowledgements:acknowledgements,deferredCount:b.operations.length-acknowledgements.length,partial:acknowledgements.length<b.operations.length};
}

// Incremental checkpoints contain revision metadata only, never record payloads.
function VS_validateRecordCheckpoints(checkpoints,collections){
  if(!checkpoints||typeof checkpoints!=='object'||Array.isArray(checkpoints))throw new Error('Invalid record checkpoint');
  let count=0;
  Object.keys(checkpoints).forEach(col=>{
    if(collections.indexOf(col)<0)throw new Error('Invalid record checkpoint');
    const known=checkpoints[col];if(!known||typeof known!=='object'||Array.isArray(known))throw new Error('Invalid record checkpoint');
    Object.keys(known).forEach(id=>{if(++count>100000||!id||id.length>200||id.indexOf('/')>=0||['.','..'].indexOf(id)>=0||typeof known[id]!=='string'||!known[id]||known[id].length>1000)throw new Error('Invalid record checkpoint');});
  });
}
function VS_managedIncrementalRecords(b,readContext){
  VS_validateManagedCollection(b.collection);
  VS_validateRecordCheckpoints({[b.collection]:b.knownRecordRevisions},[b.collection]);
  if(!VS_sheetLifecycleEnabled())throw new Error('Incremental Sheet protocol unavailable');
  const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),revision=p.getProperty('VS_RECORD_REV_'+b.collection)||'legacy';
  // Normal unchanged checks must never scan Sheets, backfill or repair storage.
  if(b.knownRevision===revision)return {syncProtocol:2,collectionRevision:revision,records:{},unchanged:true,partialRecords:true};
  const store=VS_managedSheet(b.collection,readContext);
  if(store.json||store.partitions)throw new Error('Incremental Sheet protocol unavailable');
  const seeded='VS_HEAD_SEEDED_'+store.collection+':'+p.getProperty('VS_MANAGED_SHEET_ID');
  if(p.getProperty(seeded)!=='1')throw new Error('Initial verified record baseline required');
  const sheet=VS_syncStateSheet(false,b.collection,readContext),records=Object.create(null),missing=[],seen=new Set();
  if(!sheet&&(revision!=='legacy'||Object.keys(b.knownRecordRevisions).length))throw new Error('Sync state unavailable; recovery requires review');
  const rows=sheet&&sheet.getLastRow()>=2?sheet.getRange(2,1,sheet.getLastRow()-1,2).getValues():[];
  rows.forEach(row=>{
    if(!row[0]&&!row[1])return;
    const head=JSON.parse(row[1]);
    if(head.schoolId!==school||head.collection!==b.collection||typeof head.id!=='string'||!head.id||typeof head.revision!=='string'||!head.revision||row[0]!==VS_layoutHash([b.collection,head.id])||seen.has(head.id))throw new Error('Sync state identity mismatch');
    seen.add(head.id);
    if(Object.prototype.hasOwnProperty.call(b.knownRecordRevisions,head.id)&&b.knownRecordRevisions[head.id]===head.revision)return;
    const item=VS_sheetItem(store,head.id);
    if(!item){
      if(!head.deleted){missing.push({id:head.id,revision:head.revision,deleted:false});return;}
      records[head.id]={schoolId:school,_syncRevision:head.revision,_syncDeleted:true,...(head.generation?{_syncDeletedOwner:head.generation}:{}),_syncRetiredStudentGenerations:head.retiredGenerations||[]};return;
    }
    if(item.data._syncRevision!==head.revision||VS_layoutHash(item.data)!==head.payloadHash)throw new Error('School record verification failed');
    records[head.id]=item.data;
  });
  if(JSON.stringify(records).length>20*1024*1024)throw new Error('Delta export exceeds safe limit');
  return {syncProtocol:2,collectionRevision:revision,records:records,partialRecords:true,...(missing.length?{missingRecords:missing}:{})};
}

// Bounded transport batch; each row keeps its original CAS/operation receipt.
// No cross-row atomicity is claimed. Parents, files and deletes retain their
// existing dedicated ordering paths. Stop shared failures, keep unsent rows.
function VS_managedRecordBatch(b) {
 const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID');
 if(!Array.isArray(b.operations)||b.operations.length<1||b.operations.length>10||JSON.stringify(b.operations).length>256000)throw new Error('Invalid record batch');
 const seen=new Set(),operationIds=new Set();
 b.operations.forEach(op=>{
  VS_validateManagedCollection(op.collection);
  if(op.operation!=='write'||op.syncProtocol!==2||['students_directory','teachers_directory','documents','backups'].indexOf(op.collection)>=0||
    !op.data||op.data.schoolId!==school||! /^[A-Za-z0-9_-]{16,100}$/.test(op.operationId||'')||typeof op.expectedRecordRevision!=='string'||
    typeof op.id!=='string'||op.id.length<1||op.id.length>200||op.id.indexOf('/')>=0||(seen.has(op.collection+'/'+op.id)||operationIds.has(op.operationId)))throw new Error('Invalid record batch');
  seen.add(op.collection+'/'+op.id);operationIds.add(op.operationId);
 });
 const start=Date.now(),acknowledgements=[];
 for(const op of b.operations) {
  if(Date.now()-start>20000)break;
  try {const r=VS_managedRecord(op);acknowledgements.push({operationId:op.operationId,success:true,...r});}
  catch(error){const code=VS_managedDiagnostic(error);acknowledgements.push({operationId:op.operationId,success:false,code});
   if(['SCRIPT_PERMISSION_DENIED','SCRIPT_QUOTA_EXCEEDED','SCRIPT_TIMEOUT','SCRIPT_OPERATION_FAILED'].indexOf(code)>=0)break;
  }
 }
 return {syncProtocol:2,recordWriteBatchVersion:1,acknowledgements};
}

// Read-only, bounded audit of existing authoritative heads. No workbook/tab
// creation, import, restore, revision rewrite or acknowledgement is permitted.
function VS_managedIntegrityAudit(b) {
  VS_validateManagedCollection(b.collection);
  if(['mobile_sessions','mobile_users','mobile_complaints'].indexOf(b.collection)>=0)throw new Error('Unknown collection');
  const start=b.afterRow===undefined?2:b.afterRow;
  if(!Number.isSafeInteger(start)||start<2||start>10000000)throw new Error('Invalid integrity cursor');
  const lock=LockService.getScriptLock();lock.waitLock(30000);
  try {
    const p=PropertiesService.getScriptProperties(),school=p.getProperty('VS_MANAGED_SCHOOL_ID'),context={};
    const result={integrityAuditVersion:1,collection:b.collection,observedAt:Date.now(),checked:0,findings:[],nextRow:null,readOnly:true};
    if(!VS_sheetLifecycleEnabled()||VS_collectionUsesJson(b.collection))return Object.assign(result,{coverage:'unsupported_storage'});
    const headSheet=VS_syncStateSheet(false,b.collection,context);
    if(!headSheet)return Object.assign(result,{coverage:'no_verified_heads'});
    const state=VS_layoutState(b.collection);let store;
    if(state&&['active','rollingBack'].indexOf(state.phase)>=0){
      if(state.schoolId!==school)throw new Error('Sync state identity mismatch');
      store=VS_layoutStore(state,context); // Active layouts cannot create tabs.
    }else{
      const id=p.getProperty('VS_MANAGED_SHEET_ID');
      if(!id)return Object.assign(result,{coverage:'workbook_missing',findings:[{reason:'workbook_missing'}]});
      const file=VS_managedFile(id);
      if(file.isTrashed()||file.getDescription()!=='VIDYA_SCHOOL_DATA:'+school)throw new Error('School workbook identity mismatch');
      const sheet=SpreadsheetApp.openById(id).getSheetByName(b.collection);
      if(!sheet)return Object.assign(result,{coverage:'tab_missing',findings:[{reason:'tab_missing'}]});
      store={school:school,collection:b.collection,sheet:sheet};
    }
    const last=headSheet.getLastRow(),end=Math.min(last,start+24),seen=new Set();
    const rows=start<=end?headSheet.getRange(start,1,end-start+1,2).getValues():[];
    rows.forEach(row=>{
      if(!row[0]&&!row[1])return;
      const head=JSON.parse(row[1]);
      if(head.schoolId!==school||head.collection!==b.collection||typeof head.id!=='string'||!head.id||head.id.length>200||head.id.indexOf('/')>=0||typeof head.revision!=='string'||!head.revision||row[0]!==VS_layoutHash([b.collection,head.id])||seen.has(head.id))throw new Error('Sync state identity mismatch');
      seen.add(head.id);result.checked++;
      const candidates=(store.partitions||[store]).map(part=>({part:part,item:VS_sheetItem(part,head.id)})).filter(value=>value.item&&!value.item.layoutRedirect);
      const selected=VS_layoutChoose(candidates.map(value=>value.item));
      let reason=null;
      if(!selected){if(!head.deleted)reason='missing_live_row';}
      else if(selected.data._syncRevision!==head.revision||VS_layoutHash(selected.data)!==head.payloadHash)reason='unmanaged_payload_change';
      else {
        const source=candidates.find(value=>VS_layoutHash(value.item.data)===head.payloadHash),item=source.item,part=source.part;
        const cells=part.sheet.getRange(item.row,1,1,6).getValues()[0];
        if(String(cells[2])!==head.revision||String(cells[3])!==(head.deleted?'YES':'NO')||String(cells[4])!==(head.operationId||''))reason='unmanaged_metadata_change';
        else if(b.collection==='students_directory'&&part.sheet.getMaxColumns()>=47){
          const expected=VS_studentReadableValues(item),actual=part.sheet.getRange(item.row,34,1,14).getValues()[0];
          if(actual.some((value,index)=>String(value)!==expected[index]&&String(value)!==expected[index].replace(/^'/,'')))reason='readable_projection_change';
        }else if(b.collection!=='students_directory'){
          const raw=p.getProperty('VS_RECORD_VIEW_FIELDS_'+(part.bookId||'legacy')+':'+part.sheet.getName());
          if(raw){
            const fields=JSON.parse(raw);
            if(!Array.isArray(fields)||fields.length>128||fields.some(key=>typeof key!=='string'))throw new Error('Readable view identity requires review');
            const empty=item.data._syncDeleted===true,expected=[empty?'':VS_recordReadableText(item.id)].concat(fields.map(key=>empty||VS_privateTeacherDisplayField(part,key)?'':VS_recordReadableText(item.data[key])));
            const actual=part.sheet.getRange(item.row,34,1,expected.length).getValues()[0];
            if(actual.some((value,index)=>String(value)!==expected[index]&&String(value)!==expected[index].replace(/^'/,'')))reason='readable_projection_change';
          }
        }
      }
      if(reason)result.findings.push({id:head.id,reason:reason});
    });
    result.nextRow=end<last?end+1:null;result.coverage='bounded_verified_heads';return result;
  } finally {lock.releaseLock();}
}

/** Explicit app deletion policy. Metadata-only durable plan; user payloads are
 * removed from canonical records before external cleanup. No fake Drive ACK is
 * emitted while any exact owned file/archive cleanup is pending. */
function VS_deleteEverywhere(b,store,existing,wireHash){
  const school=store.school;
  if(b.operation!=='delete'||b.syncProtocol!==2||!/^[-A-Za-z0-9_]{16,100}$/.test(b.operationId||'')||typeof b.expectedRecordRevision!=='string')throw new Error('Invalid sync operation');
  if(existing&&(existing.schoolId!==school||existing.id!==b.id))throw new Error('Foreign school record');
  const old=existing&&existing.data;
  const person=b.collection==='students_directory'?'student':b.collection==='teachers_directory'?'teacher':null;
  const generation=old&&(person==='student'?old._syncDeletedOwner||VS_studentGeneration(old,b.id):person==='teacher'?VS_teacherGeneration(old,b.id):old.personId)||null;
  const named=person==='student'?b.deletedStudentGeneration:person==='teacher'?b.deletedTeacherGeneration:undefined;
  if(named!==undefined&&named!==generation)throw new Error('Record revision conflict');
  if(old&&!old._syncDeleted&&(old._syncRevision||'')!==b.expectedRecordRevision&&!(named&&named===generation))throw new Error('Record revision conflict');
  if(b.collection==='documents'&&old&&old.documentRevision&&b.expectedRevision!==old.documentRevision)throw new Error('Versioned document requires a matching revision');
  if(old&&old._syncErasePlan){
    if(old._syncOperationId!==b.operationId&&b.expectedRecordRevision!==old._syncRevision&&!(named&&named===generation))throw new Error('Record revision conflict');
    return VS_resumeEverywhereDelete(store,b.id,old);
  }
  const revision=old&&old._syncDeleted?old._syncRevision:Utilities.getUuid();
  const targets=[],targetKeys=new Set(),files=new Set(),retainedShared=[];
  const key=(collection,id)=>JSON.stringify([collection,id]);
  const hasTarget=(collection,id)=>targetKeys.has(key(collection,id));
  function target(collection,id,row){
    if(hasTarget(collection,id))return;
    targetKeys.add(key(collection,id));
    const owner=row&&(row.mobileStableId||row.personId||row._syncDeletedOwner)||(person?generation:null);
    const value={collection:collection,id:id,sourceRevision:row&&row._syncRevision||'',revision:collection===b.collection&&id===b.id?revision:row&&row._syncDeleted?row._syncRevision:Utilities.getUuid()};
    if(owner)value.generation=owner;
    if(row&&row.teacherId)value.teacherId=row.teacherId;
    targets.push(value);
    if(row)VS_collectRetirementReferences(row,files,0,{remaining:20000});
    if(files.retirementScanComplete===false)throw new Error('Delete everywhere file inventory requires review');
  }
  target(b.collection,b.id,old);
  if(person&&old){
    const aliases=[b.id].concat(Array.isArray(old.previousStudentIds)?old.previousStudentIds:[]);
    const categories=person==='student'?['documents','attendance_records','attendance_logs','fee_ledger','fee_payments','exam_results','exam_center_results','student_scan_index','mobile_sessions','mobile_users','mobile_complaints']:['documents','teacher_schedules','teacher_salary','teacher_attendance','attendance_records','mobile_sessions','mobile_users','mobile_complaints'];
    for(const collection of categories){
      const childStore=VS_managedSheet(collection),records=VS_sheetRecords(childStore);
      if(VS_missingRecordHeads(childStore,records).some(head=>!head.deleted))throw new Error('Delete everywhere inventory requires verified local Sheet recovery');
      for(const id of Object.keys(records)){
        const row=records[id],sameDeleted=row._syncDeleted&&row._syncDeletedOwner===generation;
        const owns=person==='student'?VS_isStudentOwnedRecord(collection,row,id,generation,aliases):VS_isTeacherAccessRecord(collection,row,id,b.id,old);
        if(sameDeleted||owns)target(collection,id,row);
      }
    }
  }
  if(b.collection==='exams')for(const collection of ['exam_results','exam_center_results']){
    const childStore=VS_managedSheet(collection),records=VS_sheetRecords(childStore);
    if(VS_missingRecordHeads(childStore,records).some(head=>!head.deleted))throw new Error('Delete everywhere inventory requires verified local Sheet recovery');
    for(const id of Object.keys(records))if(records[id].examId===b.id)target(collection,id,records[id]);
  }
  // Shared school assets remain owned by the surviving records; deleting one
  // reference must not remove another pupil's ID card/photo or school seal.
  const references=new Set();references.retirementScanComplete=true;
  // A metadata-only delete owns no Drive file. Scanning every school collection
  // cannot protect a file that is not being deleted; it only delays the
  // version-safe tombstone/receipt and can exhaust Apps Script execution.
  // Every file-bearing delete keeps the complete shared-reference census.
  if(files.size>0){
    for(const collection of VS_LAYOUT_COLLECTIONS){
      const view=VS_managedSheet(collection),records=VS_sheetRecords(view);
      if(VS_missingRecordHeads(view,records).some(head=>!head.deleted&&!hasTarget(collection,head.id)))throw new Error('Delete everywhere inventory requires verified local Sheet recovery');
      for(const id of Object.keys(records))if(!records[id]._syncDeleted&&!hasTarget(collection,id))VS_collectRetirementReferences(records[id],references,0,{remaining:20000});
    }
    if(references.retirementScanComplete===false)throw new Error('Delete everywhere shared file inventory requires review');
  }
  const owned=[];for(const fileId of files){if(references.has(fileId)){retainedShared.push(fileId);continue;}VS_managedFile(fileId);owned.push(fileId);}
  const data={schoolId:school,_syncDeleted:true,_syncRevision:revision,_syncOperationId:b.operationId,_syncRequestHash:wireHash,_syncErasePlan:{version:1,targets:targets,files:owned,retainedShared:retainedShared,cursor:0,fileCursor:0,archivesComplete:false,complete:false}};
  if(generation)data._syncDeletedOwner=generation;
  if(person==='student')data._syncRetiredStudentGenerations=[...new Set([...(old&&old._syncRetiredStudentGenerations||[]),generation].filter(Boolean))];
  if(person==='teacher')data._syncRetiredTeacherId=old&&(old.teacherId||old._syncRetiredTeacherId)||b.id;
  if(b.collection==='documents'&&old)data.documentRevision=old.documentRevision||'';
  if(JSON.stringify(data).length>450000)throw new Error('Delete everywhere plan exceeds safe limit');
  PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+b.collection,Utilities.getUuid());
  VS_sheetPut(store,{id:b.id,schoolId:school,data:data});
  return VS_resumeEverywhereDelete(store,b.id,data);
}
function VS_resumeEverywhereDelete(store,id,data){
  const plan=data._syncErasePlan;
  function save(){VS_sheetPut(store,{id:id,schoolId:store.school,data:data});}
  let work=0;
  while(plan.cursor<plan.targets.length){
    const target=plan.targets[plan.cursor],view=VS_managedSheet(target.collection),current=VS_sheetItem(view,target.id);
    if(current){const row=current.data,owner=row.mobileStableId||row.personId||row._syncDeletedOwner;
      if(target.generation&&owner&&owner!==target.generation)throw new Error('Record revision conflict');
      if(!row._syncDeleted&&row._syncRevision!==target.sourceRevision)throw new Error('Record revision conflict');
      if(!(target.collection===store.collection&&target.id===id)){
        const tombstone={schoolId:store.school,_syncDeleted:true,_syncRevision:target.revision,_syncOperationId:VS_layoutHash([data._syncOperationId,target.collection,target.id])};
        if(target.generation)tombstone._syncDeletedOwner=target.generation;
        if(target.teacherId)tombstone._syncRetiredTeacherId=target.teacherId;
        VS_sheetPut(view,{id:target.id,schoolId:store.school,data:tombstone});PropertiesService.getScriptProperties().setProperty('VS_RECORD_REV_'+target.collection,Utilities.getUuid());
      }
    }
    plan.cursor++;save();if(++work>=10&&plan.cursor<plan.targets.length)throw new Error('Delete everywhere cleanup pending');
  }
  while(plan.fileCursor<plan.files.length){
    VS_permanentlyEraseOwnedFile(plan.files[plan.fileCursor]);plan.fileCursor++;save();
    if(++work>=10&&plan.fileCursor<plan.files.length)throw new Error('Delete everywhere cleanup pending');
  }
  if(!plan.archivesComplete){plan.archivesComplete=VS_eraseExactRecordArchives(plan.targets,plan,save);save();if(!plan.archivesComplete)throw new Error('Delete everywhere cleanup pending');}
  plan.complete=true;save();
  return {syncProtocol:2,recordRevision:data._syncRevision,record:Object.assign({id:id},data),deleteEverywhereVersion:1,driveDeletionComplete:true,deletionTargets:plan.targets,deletedFileIds:plan.files,retainedSharedFileIds:plan.retainedShared};
}
// The caller has persisted this exact file ID only after validating school-root
// ancestry. 404 on retry is proof that the previously owned ID is gone; 401/403
// are never interpreted as deletion. No folder IDs enter this function.
function VS_permanentlyEraseOwnedFile(fileId){
  if(!/^[A-Za-z0-9_-]{1,200}$/.test(fileId||''))throw new Error('Invalid school file ID');
  const url='https://www.googleapis.com/drive/v3/files/'+encodeURIComponent(fileId),headers={Authorization:'Bearer '+ScriptApp.getOAuthToken()};
  const probe=UrlFetchApp.fetch(url+'?fields=id,mimeType&supportsAllDrives=true',{method:'get',headers:headers,muteHttpExceptions:true}),status=probe.getResponseCode();
  if(status===404)return;
  if(status!==200)throw new Error('Delete everywhere Drive file verification pending');
  const info=JSON.parse(probe.getContentText());if(info.id!==fileId||info.mimeType==='application/vnd.google-apps.folder')throw new Error('Foreign school file');
  VS_managedFile(fileId);
  const response=UrlFetchApp.fetch(url+'?supportsAllDrives=true',{method:'delete',headers:headers,muteHttpExceptions:true});
  if(![200,204,404].includes(response.getResponseCode()))throw new Error('Delete everywhere Drive file deletion pending');
  const verified=UrlFetchApp.fetch(url+'?fields=id&supportsAllDrives=true',{method:'get',headers:headers,muteHttpExceptions:true});
  if(verified.getResponseCode()!==404)throw new Error('Delete everywhere Drive file deletion pending');
}
/** Inventory is resumable: a large school can have thousands of ordinary
 * images/files or hundreds of folders. Neither count blocks text-only delete.
 * Drive continuation tokens are persisted inside the ORIGINAL same-school
 * deletion plan; no extra school, root, workbook or authority is created.
 * NO deletion ACK is emitted while inventory is incomplete. */
function VS_eraseArchiveInventory(plan,onProgress){
  const root=VS_managedRoot().getId();
  if(!plan.archiveScan){
    plan.archiveScan={root:root,stack:[{id:root,phase:'files',token:null}],ids:[]};
    onProgress();
  }
  const scan=plan.archiveScan;
  if(scan.root!==root||!Array.isArray(scan.stack)||!Array.isArray(scan.ids))
    throw new Error('Delete everywhere archive scan identity requires review');
  // All progress is saved after a bounded amount of work, even if an API
  // request times out. A continuation token may expire; never guess a cursor.
  const started=Date.now();let scanned=0;
  try{
    while(scan.stack.length&&scanned<60&&Date.now()-started<20000){
      const frame=scan.stack[scan.stack.length-1];
      if(!frame||!/^[-A-Za-z0-9_]{1,200}$/.test(frame.id||'')||
        !['files','folders','done'].includes(frame.phase))
        throw new Error('Delete everywhere archive scan identity requires review');
      if(frame.phase==='done'){scan.stack.pop();continue;}
      const folder=DriveApp.getFolderById(frame.id);
      if(frame.phase==='files'){
        const it=frame.token?DriveApp.continueFileIterator(frame.token):folder.getFiles();
        if(!it.hasNext()){frame.phase='folders';frame.token=null;continue;}
        const file=it.next(),more=it.hasNext();
        // Preserve the exact old inventory selection; media is not read.
        if(VS_isRecordArchive(file,folder.getName())){
          if(scan.ids.indexOf(file.getId())<0)scan.ids.push(file.getId());
          // An oversized plan is NOT a verified deletion. Keep pending rather
          // than writing a truncated/invalid Google Sheet cell.
          if(JSON.stringify(scan).length>35000)
            throw new Error('Delete everywhere archive plan requires review');
        }
        frame.token=more?it.getContinuationToken():null;
        if(!more)frame.phase='folders';
        scanned++;
      }else{
        const it=frame.token?DriveApp.continueFolderIterator(frame.token):folder.getFolders();
        if(!it.hasNext()){frame.phase='done';frame.token=null;continue;}
        const child=it.next(),more=it.hasNext();
        frame.token=more?it.getContinuationToken():null;
        if(!more)frame.phase='done';
        scan.stack.push({id:child.getId(),phase:'files',token:null});
        scanned++;
        if(JSON.stringify(scan).length>35000)
          throw new Error('Delete everywhere archive plan requires review');
      }
    }
  }finally{
    onProgress();
  }
  if(scan.stack.length)return false;
  plan.archiveIds=[...new Set(scan.ids)].sort();
  plan.archiveCursor=0;
  delete plan.archiveScan;
  onProgress();
  return true;
}
function VS_isRecordArchive(file,parentName){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),mime=file.getMimeType(),marker=String(file.getDescription()||'');
  if(mime==='application/vnd.google-apps.spreadsheet')return marker==='VIDYA_SHEET_BACKUP:'+school;
  if(mime!=='application/json')return false;
  if(/^VIDYA_(?:RECORD_JSON|RECYCLE|RECORD_BACKUP|LAYOUT_BACKUP|JSON|REDACTED_BACKUP):/.test(marker))return true;
  if(!marker&&(/^School_Backup_/.test(file.getName())||/^Audit_[A-Za-z0-9_-]+\.json$/.test(file.getName())))return true;
  return String(parentName||'').indexOf('records_')===0&&VS_LAYOUT_COLLECTIONS.indexOf(String(parentName).slice(8))>=0;
}
function VS_eraseArchiveGeneration(target,row){
  const owner=row&&(row.mobileStableId||row.personId||row._syncDeletedOwner);
  if(!target.generation)return true;
  if(owner)return owner===target.generation;
  // Legacy snapshots without generation proof must not be assigned to the
  // next pupil who happens to reuse the same Class/Roll slot.
  return target.sourceRevision&&row&&row._syncRevision===target.sourceRevision?true:null;
}
function VS_eraseExactRecordArchives(targets,plan,onProgress){
  if(!plan.archiveIds&&!VS_eraseArchiveInventory(plan,onProgress))return false;
  let count=0,inspected=0;
  const root=VS_managedRoot().getId(),ownedFolders={};
  function owns(folder){const id=folder.getId();if(id===root)return true;if(Object.prototype.hasOwnProperty.call(ownedFolders,id))return ownedFolders[id];ownedFolders[id]=false;const parents=folder.getParents();while(parents.hasNext())if(owns(parents.next())){ownedFolders[id]=true;return true;}return false;}
  // Archive removal/redaction is idempotent. Persist the cursor once per
  // bounded batch, including on failure, rather than rewriting the parent
  // Sheet/head for every unrelated file inspected.
  const started=Date.now();
  try{while(plan.archiveCursor<plan.archiveIds.length&&count<5&&inspected<100&&Date.now()-started<25000){
    const fileId=plan.archiveIds[plan.archiveCursor];let file;
    try{
      file=DriveApp.getFileById(fileId);
      // Plans created by older versions contain ordinary media too. Skip it
      // without spending an archive slot or doing ancestry reads. No skipped
      // file is read, modified or deleted.
      const mime=file.getMimeType();
      if(mime!=='application/json'&&mime!=='application/vnd.google-apps.spreadsheet')file=null;
      if(file){const parents=file.getParents(),folders=[];while(parents.hasNext())folders.push(parents.next());
        if(!VS_isRecordArchive(file,'')&&!folders.some(folder=>VS_isRecordArchive(file,folder.getName())))file=null;
        else if(!folders.some(owns))throw new Error('Foreign school file');
      }
    }catch(error){
      const response=UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/'+encodeURIComponent(fileId)+'?fields=id',{method:'get',headers:{Authorization:'Bearer '+ScriptApp.getOAuthToken()},muteHttpExceptions:true});
      if(response.getResponseCode()!==404)throw error;
    }
    if(file&&VS_eraseOneRecordArchive(file,targets,plan.files)===true)count++;
    plan.archiveCursor++;inspected++;
  }}finally{onProgress();}
  return plan.archiveCursor===plan.archiveIds.length;
}
function VS_eraseOneRecordArchive(file,targets,deletedFiles){
  const school=PropertiesService.getScriptProperties().getProperty('VS_MANAGED_SCHOOL_ID'),marker=String(file.getDescription()||'');
  if(file.getMimeType()==='application/vnd.google-apps.spreadsheet'){
    if(marker!=='VIDYA_SHEET_BACKUP:'+school)return false;
    const book=SpreadsheetApp.openById(file.getId());let updated=false;
    for(const target of targets){const sheet=book.getSheetByName(target.collection);if(!sheet)continue;const view={school:school,collection:target.collection,sheet:sheet},item=VS_sheetItem(view,target.id);if(!item||item.data._syncDeleted)continue;const matches=VS_eraseArchiveGeneration(target,item.data);if(matches===null)throw new Error('Delete everywhere archive generation requires review');if(!matches)continue;
      const values=[Utilities.base64EncodeWebSafe(target.id),school,target.revision,'YES','',...Array(28).fill('')];const tombstone={id:target.id,schoolId:school,data:{schoolId:school,_syncDeleted:true,_syncRevision:target.revision}};values[6]=JSON.stringify(JSON.stringify(tombstone));sheet.getRange(item.row,1,1,33).setValues([values]);SpreadsheetApp.flush();updated=true;
      const check=VS_sheetItem(view,target.id);if(!check||!check.data._syncDeleted||check.data.name)throw new Error('Delete everywhere archive readback pending');
    }
    return updated;
  }
  if(file.getMimeType()!=='application/json')return false;
  const known=/^VIDYA_(?:RECORD_JSON|RECYCLE|RECORD_BACKUP|LAYOUT_BACKUP|JSON|REDACTED_BACKUP):/.test(marker);
  const legacyBackup=!marker&&/^School_Backup_/.test(file.getName());
  const audit=!marker&&/^Audit_[A-Za-z0-9_-]+\.json$/.test(file.getName());
  let legacyCollection=null;const parents=file.getParents();while(parents.hasNext()){const name=parents.next().getName();if(name.indexOf('records_')===0&&VS_LAYOUT_COLLECTIONS.indexOf(name.slice(8))>=0)legacyCollection=name.slice(8);}
  if(!known&&!legacyBackup&&!legacyCollection&&!audit)return false;
  // The exact system-generated single-record backup name commits to the
  // original record ID and JSON digest. Unrelated immutable originals need
  // no expensive full blob read; unknown/legacy layouts are still inspected.
  if(marker.indexOf('VIDYA_RECORD_JSON:'+school+':')===0){
    const parts=marker.split(':'),name=/^([a-f0-9]{64})_([a-f0-9]{64})\.json$/.exec(file.getName());
    if(parts.length===4&&name&&parts[3]===name[2]&&
       VS_LAYOUT_COLLECTIONS.indexOf(parts[2])>=0&&
       !targets.some(t=>t.collection===parts[2]&&VS_layoutHash(t.id)===name[1]))
      return false;
  }
  const blob=file.getBlob();if(blob.getBytes().length>20*1024*1024)throw new Error('Delete everywhere archive exceeds safe limit');
  const raw=blob.getDataAsString(),value=JSON.parse(raw);if(value.schoolId!==school)throw new Error('Foreign school archive');
  if(audit){
    const original=file.getName().slice(6,-5);if(deletedFiles.indexOf(original)<0)return false;
    if(!/^[A-Za-z0-9_-]{1,200}$/.test(value.backupId||'')||!/^[a-f0-9]{64}$/.test(value.hash||''))throw new Error('Delete everywhere archive identity mismatch');
    let copy;try{copy=VS_managedFile(value.backupId);}catch(error){const missing=UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/'+encodeURIComponent(value.backupId)+'?fields=id',{method:'get',headers:{Authorization:'Bearer '+ScriptApp.getOAuthToken()},muteHttpExceptions:true});if(missing.getResponseCode()!==404)throw error;}
    if(copy&&(copy.getDescription()!=='VIDYA_BINARY_BACKUP:'+school+':'+value.hash||VS_layoutBytesHash(copy.getBlob().getBytes())!==value.hash))throw new Error('Delete everywhere archive identity mismatch');
    VS_permanentlyEraseOwnedFile(value.backupId);VS_permanentlyEraseOwnedFile(file.getId());return true;
  }
  if(legacyBackup&&(value.schemaVersion!==3||!value.records||typeof value.records!=='object'))throw new Error('Delete everywhere archive identity mismatch');
  if(known){const parts=marker.split(':'),hash=marker.indexOf('VIDYA_RECORD_BACKUP:')===0?VS_layoutHash(raw):VS_layoutHash(value);if(parts[1]!==school||parts[parts.length-1]!==hash)throw new Error('Delete everywhere archive identity mismatch');}
  const singleCollection=value.collection||legacyCollection,single=targets.find(t=>t.collection===singleCollection&&t.id===value.id);
  if(single){const matches=VS_eraseArchiveGeneration(single,value.data);if(matches===null)throw new Error('Delete everywhere archive generation requires review');if(!matches)return false;VS_permanentlyEraseOwnedFile(file.getId());return true;}
  let changed=false;
  for(const target of targets){
    const rows=value.collection===target.collection?value.records:!value.collection&&value.records?value.records[target.collection]:null;
    if(!rows||!Object.prototype.hasOwnProperty.call(rows,target.id))continue;
    const row=rows[target.id];if(!row||row.schoolId!==school)throw new Error('Foreign school archive record');
    const matches=VS_eraseArchiveGeneration(target,row);if(matches===null)throw new Error('Delete everywhere archive generation requires review');if(!matches)continue;
    const minimal={schoolId:school,_syncDeleted:true,_syncRevision:target.revision,...(target.generation?{_syncDeletedOwner:target.generation}:{})};
    if(VS_layoutHash(row)===VS_layoutHash(minimal))continue;rows[target.id]=minimal;changed=true;
  }
  if(value.previousHead&&targets.some(target=>target.collection===value.collection)){delete value.previousHead;changed=true;}
  if(!changed)return false;
  // These are archival pointers, never an automatic recovery source. Drop the
  // obsolete link on a privacy redaction rather than leave a stale content hash.
  if(value.previousHead)delete value.previousHead;
  const text=JSON.stringify(value),hash=marker.indexOf('VIDYA_RECORD_BACKUP:')===0?VS_layoutHash(text):VS_layoutHash(value);
  file.setContent(text);if(VS_layoutHash(JSON.parse(file.getBlob().getDataAsString()))!==VS_layoutHash(value))throw new Error('Delete everywhere archive readback pending');
  const prefix=known?marker.split(':').slice(0,marker.indexOf('VIDYA_JSON:')===0?3:2).join(':'):'VIDYA_REDACTED_BACKUP:'+school;file.setDescription(prefix+':'+hash);
  const props=PropertiesService.getScriptProperties(),all=props.getProperties();
  for(const key of Object.keys(all)){if(!/^VS_(?:JSON_HEAD_|LAYOUT_)/.test(key))continue;let state;try{state=JSON.parse(all[key]);}catch(_){continue;}
    let touched=false;function update(item,depth){if(!item||typeof item!=='object'||depth>12)return;if((item.fileId===file.getId()||item.id===file.getId())&&typeof item.hash==='string'){item.hash=hash;touched=true;}for(const child of Object.values(item))if(child&&typeof child==='object')update(child,depth+1);}update(state,0);if(touched)props.setProperty(key,JSON.stringify(state));
  }
  return true;
}

// A short-lived lookup hint, never authorization or a completion receipt.
// The original school-owned Drive file is revalidated on every cache hit.
function VS_uploadReceiptKey(school,rootId,uploadKey,digest){
 return 'VS_UPLOAD_LOOKUP_V1_'+VS_layoutHash([school,rootId,uploadKey,digest]);
}
function VS_cachedOriginalUpload(school,rootId,b,marker,byteCount,digest){
 try{
  const raw=CacheService.getScriptCache().get(VS_uploadReceiptKey(school,rootId,b.uploadKey,digest));
  if(!raw)return null;
  const saved=JSON.parse(raw);
  if(saved.name!==b.name||saved.mime!==b.mime||saved.size!==byteCount||typeof saved.id!=='string')return null;
  const file=VS_managedFile(saved.id);
  if(file.getName()!==b.name||file.getMimeType()!==b.mime||file.getSize()!==byteCount||file.getDescription()!==marker)return null;
  return file;
 }catch(_){return null;}
}
function VS_rememberOriginalUpload(school,rootId,b,file,byteCount,digest){
 try{CacheService.getScriptCache().put(VS_uploadReceiptKey(school,rootId,b.uploadKey,digest),
  JSON.stringify({id:file.getId(),name:b.name,mime:b.mime,size:byteCount}),600);}catch(_){}
}
