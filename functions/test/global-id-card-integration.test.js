'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {createGlobalIdCardLibrary,readSelectionUsagePage}=require('../global-id-card-library');
const {createGlobalIdCardR2}=require('../global-id-card-r2');
const {syntheticProbePdf,probeRuntime}=require('../global-id-card-analysis');
const {createHash}=require('node:crypto');
const front='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwaDgAAAJUAXHIMWMAAAAAAElFTkSuQmCC';
function fixture(useR2=false){
 const docs=new Map(),objects=new Map();
 const snapshot=path=>({exists:docs.has(path),data:()=>structuredClone(docs.get(path))});
 const db={doc:path=>({path,get:async()=>snapshot(path)}),collection:root=>({orderBy:()=>({limit:()=>({get:async()=>({docs:[...docs.keys()].filter(k=>k.startsWith(root+'/')&&k.split('/').length===2).map(snapshot)})})})}),
  runTransaction:async fn=>{const changes=[];
   const result=await fn({get:async ref=>snapshot(ref.path),
    create:(ref,value)=>changes.push(()=>{if(docs.has(ref.path))throw Error('exists');docs.set(ref.path,structuredClone(value));}),
    set:(ref,value,opts)=>changes.push(()=>docs.set(ref.path,structuredClone(opts?.merge?{...docs.get(ref.path),...value}:value)))});
   changes.forEach(apply=>apply());return result;
  }};
 const firebaseBucket={getMetadata:async()=>[{iamConfiguration:{uniformBucketLevelAccess:{enabled:true},publicAccessPrevention:'enforced'}}],
  iam:{getPolicy:async()=>[{bindings:[]}]},
  file:path=>({save:async bytes=>{if(objects.has(path))throw Object.assign(Error('exists'),{code:412});objects.set(path,Buffer.from(bytes));},
   download:async()=>{if(!objects.has(path))throw Error('missing object');return [Buffer.from(objects.get(path))];}})};
 const bucket=useR2?createGlobalIdCardR2({
  db,accountId:'1'.repeat(32),bucketName:'saarthi-id-library-staging',
  request:async(url,options)=>{
   const key=new URL(url).pathname.split('/').slice(2).join('/');
   if(options.method==='HEAD')return new Response(null,{status:200});
   if(options.method==='GET')return objects.has(key)?new Response(objects.get(key)):new Response(null,{status:404});
   assert.equal(options.method,'PUT');
   assert.equal(options.headers['If-None-Match'],'*');
   if(objects.has(key))return new Response(null,{status:412});
   objects.set(key,Buffer.from(options.body));
   return new Response(null,{status:200});
  },
 }):firebaseBucket;
 const clock=1700000000000,actor={uid:'synthetic-developer'},member={uid:'synthetic-account',schoolId:'vs-'+'1'.repeat(32),entitlement:{expiresAt:clock+3600000}};
 const library=createGlobalIdCardLibrary({db,bucket,policyReviewed:true,now:()=>clock,analyzer:null,imageAnalyzer:null,rasterizer:null});
 return {library,docs,objects,member,actor,db,bucket,clock};
}
function pkg(id){return {manifest:{id,version:1,canvasWidth:300,canvasHeight:300,printWidthMm:54,printHeightMm:54,
  regions:[{key:'name',side:'front',kind:'text',x:10,y:10,width:180,height:20},{key:'qr',side:'front',kind:'qr',x:10,y:100,width:80,height:80}]},backgrounds:{front}};}
for(const useR2 of [false,true])test('private upload, publish, refresh, revision and rollback (mock '+(useR2?'R2':'Firebase Storage')+')',async()=>{
 const {library,docs,objects,actor,member}=fixture(useR2);
 const source=syntheticProbePdf(),pdfBase64=source.toString('base64');
 async function upload(kind,previousId){
  const response=await library.developerAction('upload',{name:'Synthetic design',kind,syntheticSampleConfirmed:true,pdfBase64,...(previousId?{previousId}:{})},actor);
  assert.equal(response.template.state,'draft');return response.template;
 }
 function simulateAnalysis(id){
  // Separate parser tests cover geometry detection. Here the Firebase and
  // runtime adapters are intentionally mocked, not a production test.
  const row=docs.get('global_id_card_library/'+id);
  row.mappingState='review_required';row.analysis={pages:[{side:'front',printWidthMm:54,printHeightMm:54}]};return row;
 }
 async function publish(id){
  const row=simulateAnalysis(id),packageData=pkg(id);
  await assert.rejects(library.developerAction('publish',{id,sourceSha256:row.sourceSha256,package:packageData,reviewConfirmed:false},actor));
  const wrong=pkg(id);wrong.manifest.printWidthMm=55;wrong.manifest.printHeightMm=55;
  await assert.rejects(library.developerAction('publish',{id,sourceSha256:row.sourceSha256,package:wrong,reviewConfirmed:true},actor));
  return library.developerAction('publish',{id,sourceSha256:row.sourceSha256,package:packageData,reviewConfirmed:true},actor);
 }
 for(const kind of ['studentId','teacherId','otherStaffId']){
  const first=await upload(kind);
  assert.equal((await library.schoolAction('list',{},member)).templates.some(t=>t.id===first.id),false);
  await assert.rejects(library.schoolAction('package',{id:first.id,version:1},member));
  await publish(first.id);
  const list=await library.schoolAction('list',{},member),item=list.templates.find(t=>t.id===first.id);
  assert.equal(item.unlocked,true);assert.equal(item.kind,kind);assert.equal('sourcePath' in item,false);
  const result=await library.schoolAction('package',{id:first.id,version:1},member);
  const bytes=Buffer.from(result.packageBase64,'base64');
  assert.equal(createHash('sha256').update(bytes).digest('hex'),item.packageSha256);
  assert.equal(JSON.parse(bytes).manifest.id,first.id);
  assert.equal(bytes.includes(source),false);
  const second=await upload(kind,first.id);assert.equal(second.version,2);await publish(second.id);
  assert.equal((await library.schoolAction('list',{},member)).templates.find(t=>t.id===second.id).isCurrent,true);
  await library.developerAction('make-current',{id:first.id},actor);
  assert.equal((await library.schoolAction('list',{},member)).templates.find(t=>t.id===first.id).isCurrent,true);
  await library.developerAction('archive',{id:first.id},actor);
  await assert.rejects(library.schoolAction('package',{id:first.id,version:1},member));
  await library.developerAction('make-current',{id:first.id},actor);
  const row=docs.get('global_id_card_library/'+first.id);
  objects.set(row.packagePath,Buffer.from('corrupted'));
  await assert.rejects(library.schoolAction('package',{id:first.id,version:1},member));
 }
});
test('unconfigured runtime probe fails closed without invoking tools',async()=>{
 assert.deepEqual(await probeRuntime(null,null,null),{text:false,imageGeometry:false,raster:false});
 const pdf=syntheticProbePdf();assert.match(pdf.toString(),/^%PDF-1\.4/);
 assert.match(pdf.toString(),/%%EOF\n$/);
});
test('unreviewed Firebase policy blocks school refresh and developer upload',async()=>{
 const {db,bucket,actor,member,clock}=fixture();
 const library=createGlobalIdCardLibrary({db,bucket,now:()=>clock,policyReviewed:false,analyzer:null});
 await assert.rejects(library.schoolAction('list',{},member));
 await assert.rejects(library.developerAction('upload',{name:'Synthetic',kind:'studentId',syntheticSampleConfirmed:true,pdfBase64:syntheticProbePdf().toString('base64')},actor));
});

test('R2 enforces the 2 GB reservation before writing and does not double-count retries',async()=>{
 const {bucket,docs,objects}=fixture(true);
 const scope='global_id_card_storage/'+'1'.repeat(32);
 docs.set(scope,{reservedBytes:1_999_999_997});
 const options={metadata:{contentType:'application/pdf'}};
 const key='global-id-card-library/private/gid-'+'a'.repeat(32)+'/source.pdf';
 await bucket.file(key).save(Buffer.from('PDF'),options);
 await assert.rejects(bucket.file(key).save(Buffer.from('PDF'),options),{code:412});
 assert.equal(docs.get(scope).reservedBytes,2_000_000_000);
 const another=key.replace('a'.repeat(32),'b'.repeat(32));
 await assert.rejects(bucket.file(another).save(Buffer.from('PDF'),options),{status:507});
 assert.equal(objects.size,1);
});
test('published deletion revokes online school access and restores a verified prior family version',async()=>{
 const {library,docs,objects,actor,member}=fixture(true);
 const pdfBase64=syntheticProbePdf().toString('base64');
 async function add(previousId){
  const {template}=await library.developerAction('upload',{name:'Delete fixture',kind:'studentId',syntheticSampleConfirmed:true,pdfBase64,...(previousId?{previousId}:{})},actor);
  const row=docs.get('global_id_card_library/'+template.id);
  row.mappingState='review_required';row.analysis={pages:[{side:'front',printWidthMm:54,printHeightMm:54}]};
  await library.developerAction('publish',{id:template.id,sourceSha256:row.sourceSha256,package:pkg(template.id),reviewConfirmed:true},actor);
  return template;
 }
 const first=await add(),second=await add(first.id),third=await add(second.id);
 await assert.rejects(library.developerAction('delete',{id:third.id,confirmed:true},actor),{status:400});
 await library.developerAction('delete',{id:second.id,confirmed:true,revokePublished:true,confirmUnused:true},actor);
 const before=objects.size;
 await library.developerAction('delete',{id:third.id,confirmed:true,revokePublished:true,confirmUnused:true},actor);
 await library.developerAction('delete',{id:third.id,confirmed:true,revokePublished:true,confirmUnused:true},actor);
 assert.equal(objects.size,before);
 assert.equal((await library.developerAction('list',{},actor)).templates.some(t=>t.id===third.id),false);
 const visible=(await library.schoolAction('list',{},member)).templates;
 assert.equal(visible.find(t=>t.id===first.id).isCurrent,true);
 assert.equal(visible.some(t=>t.id===third.id||t.id===second.id),false);
 await assert.rejects(library.schoolAction('package',{id:third.id,version:3},member),{status:403});
 await assert.rejects(library.schoolAction('access',{id:third.id,version:3},member),{status:403});
 await assert.rejects(library.schoolAction('delete',{id:first.id},member),{status:400});
 const draft=(await library.developerAction('create-revision',{id:first.id},actor)).template;
 await library.developerAction('delete',{id:draft.id,confirmed:true},actor);
 assert.equal((await library.schoolAction('list',{},member)).templates.find(t=>t.id===first.id).isCurrent,true);
});

test('school selection protection prevents developer deletion and is race-safe with deletion',async()=>{
 const {library,docs,actor,member}=fixture(true);
 const {template}=await library.developerAction('upload',{name:'Protected selection',kind:'studentId',syntheticSampleConfirmed:true,pdfBase64:syntheticProbePdf().toString('base64')},actor);
 const row=docs.get('global_id_card_library/'+template.id);
 row.mappingState='review_required';row.analysis={pages:[{side:'front',printWidthMm:54,printHeightMm:54}]};
 await library.developerAction('publish',{id:template.id,sourceSha256:row.sourceSha256,package:pkg(template.id),reviewConfirmed:true},actor);
 await assert.rejects(library.developerAction('delete',{id:template.id,confirmed:true,revokePublished:true},actor),{status:400});
 await library.protectSchoolSelection('studentId',template.id);
 await assert.rejects(library.developerAction('delete',{id:template.id,confirmed:true,revokePublished:true,confirmUnused:true},actor),{status:409});
 assert.equal((await library.schoolAction('list',{},member)).templates.some(t=>t.id===template.id),true);
});


test('usage counts current verified school selections, not devices or old selections',async()=>{
 const id='gid-'+'a'.repeat(32),other='gid-'+'b'.repeat(32),key='studentId:'+id,otherKey='studentId:'+other;
 const schools=Array.from({length:6},(_,i)=>'vs-'+(i+1).toString(16).padStart(32,'0'));
 const docs=schools.map((school,i)=>({id:school,data:()=>({schoolId:school,managed:true,...(i===5?{deletedAt:1}:{})})}));
 const db={doc(path){return {id:path.split('/').at(-1)};},collection(name){assert.equal(name,'platform_schools');let after=null,n=0;return {
  orderBy(field){assert.equal(field,'__name__');return this;},
  startAfter(cursor){after=cursor.id;return this;},
  limit(value){n=value;return this;},
  async get(){return {docs:docs.filter(d=>after===null||d.id>after).slice(0,n)};}
 };}};
 const records=new Map([
  [schools[0],{studentId:'manifest:'+id,teacherId:'manifest:'+id,deviceCount:5}],
  [schools[1],{studentId:'manifest:'+id}],
  [schools[2],{studentId:'manifest:'+other}],
  [schools[3],{studentId:'manifest:'+id,_syncDeleted:true}],
 ]);
 const readSelection=async school=>{
  if(school===schools[4])throw Error('unavailable');
  assert.notEqual(school,schools[5]);
  return {success:true,schoolId:school,syncProtocol:2,pointRead:true,
   records:{document_templates:{...records.get(school),schoolId:school}}};
 };
 const first=await readSelectionUsagePage({db,readSelection});
 assert.equal(first.counts[key],2);assert.equal(first.counts[otherKey],1);
 assert.equal(first.counts['teacherId:'+id],1);
 assert.equal(first.verified,4);assert.equal(first.unverified,0);
 const second=await readSelectionUsagePage({db,readSelection,cursor:first.nextCursor});
 assert.equal(second.verified,0);assert.equal(second.unverified,1);assert.equal(second.reasons.SELECTION_READ_UNAVAILABLE,1);assert.equal(second.nextCursor,null);
 records.set(schools[0],{studentId:'manifest:'+other});
 const switched=await readSelectionUsagePage({db,readSelection});
 assert.equal(switched.counts[key],1);assert.equal(switched.counts[otherKey],2);
 await assert.rejects(readSelectionUsagePage({db,readSelection,cursor:'bad/cursor'}),{status:400});
 const invalid=await readSelectionUsagePage({db,readSelection:async school=>({
  success:true,schoolId:school,syncProtocol:2,pointRead:true,
  records:{document_templates:{schoolId:schools[5],studentId:'manifest:'+id}}
 })});
 assert.equal(invalid.verified,0);assert.equal(invalid.unverified,4);
 assert.equal(invalid.counts[key],undefined);
});


test('personal email mapping is optional, distinct from school email and persists on both sides',()=>{
 const {sanitizeMapping}=require('../global-id-card-mapping');
 const {validatePackage}=require('../global-id-card-package');
 const id='gid-'+'a'.repeat(32),p=pkg(id);
 p.backgrounds.back=front;
 const rows=[{key:'email',side:'front',kind:'text',x:10,y:40,width:220,height:20,fontSize:10},{key:'schoolEmail',side:'front',kind:'text',x:10,y:65,width:220,height:20,fontSize:10},{key:'email',side:'back',kind:'text',x:10,y:40,width:220,height:20,fontSize:10}];
 const saved=sanitizeMapping(rows,['front','back'].map(side=>({side,canvasWidth:300,canvasHeight:300})));
 assert.deepEqual(saved.map(r=>[r.key,r.side,r.kind]),rows.map(r=>[r.key,r.side,r.kind]));
 p.manifest.regions.push(...rows);
 const {clean}=validatePackage(p,id);
 assert.equal(clean.manifest.regions.filter(r=>r.key==='email').length,2);
 assert.equal(clean.manifest.regions.filter(r=>r.key==='schoolEmail').length,1);
});


test('case modes validate without changing identities or nontext regions',()=>{
 const {sanitizeMapping}=require('../global-id-card-mapping');
 const {validatePackage}=require('../global-id-card-package');
 const id='gid-case-test',pages=[{side:'front',canvasWidth:300,canvasHeight:300}];
 for(const mode of ['original','upper','lower']){
  const p=pkg(id);p.manifest.regions[0].textCase=mode;
  assert.equal(sanitizeMapping(p.manifest.regions,pages)[0].textCase??'original',mode);
  assert.equal(validatePackage(p,id).clean.manifest.regions[0].textCase??'original',mode);
 }
 for(const [key,mode] of [['name','invalid'],['confirmedUniversalStudentUid','lower'],['employeeId','upper'],['qr','upper']]){
  const p=pkg(id),r=p.manifest.regions[key==='qr'?1:0];r.key=key;r.textCase=mode;
  assert.throws(()=>sanitizeMapping(p.manifest.regions,pages));
  assert.throws(()=>validatePackage(p,id));
 }
});
