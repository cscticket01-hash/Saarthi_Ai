'use strict';
const {onRequest} = require('firebase-functions/v2/https');
const {getApp,getApps,initializeApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore} = require('firebase-admin/firestore');
const {randomUUID} = require('node:crypto');
const {createSchoolCloud} = require('./school-cloud-core');
// Uses the managed runtime identity (ADC). No service-account JSON in clients.
exports.schoolCloudApi = onRequest({region:'asia-south1', maxInstances:3, concurrency:20, cors:false}, async (req,res) => {
  const requestId = String(req.headers['x-request-id'] || randomUUID()).slice(0, 64);
  const startMs = Date.now();
  res.set('X-Request-Id', requestId);
  res.set('Cache-Control','no-store');
  res.set('X-Content-Type-Options','nosniff');
  res.set('X-Frame-Options','DENY');
  res.set('Referrer-Policy','no-referrer');
  const origin = req.headers.origin;
  const allowed = (process.env.SAARTHI_SCHOOL_WEB_ORIGINS || '').split(',').filter(Boolean);
  if (origin && !allowed.includes(origin)) return res.status(403).json({success:false,message:'Origin is not allowed'});
  if (origin) { res.set('Access-Control-Allow-Origin',origin); res.set('Vary','Origin'); }
  if (req.method === 'OPTIONS') { res.set('Access-Control-Allow-Methods','POST');res.set('Access-Control-Allow-Headers','Authorization,Content-Type');return res.status(204).send(''); }
  try {
    const handle = createSchoolCloud({auth:getAuth(),db:getFirestore(),
      projectId:process.env.GCLOUD_PROJECT || getApp().options.projectId,
      clientIds:(process.env.SAARTHI_GOOGLE_OAUTH_CLIENT_IDS || '').split(',').filter(Boolean),
      verifyLegacy:async (projectId,token) => {
        const name = 'legacy-proof-' + projectId;
        const app = getApps().find(a=>a.name === name) || initializeApp({projectId},name);
        return getAuth(app).verifyIdToken(String(token || ''));
      }});
    const result = await handle(req);
    console.log(JSON.stringify({level:'info',requestId,action:req.body?.action || 'unknown',status:200,durationMs:Date.now()-startMs}));
    return res.json(result);
  } catch(e) {
    // No token, Google error payload, profile or credential is logged/returned.
    const status = [400,401,403,404,405,409,413,429].includes(e.status) ? e.status : 503;
    console.log(JSON.stringify({level:'warn',requestId,action:req.body?.action || 'unknown',status,durationMs:Date.now()-startMs}));
    return res.status(status).json({success:false,requestId,message:status === 503 ? 'School cloud is unavailable or developer configuration is incomplete. Retry the same school.' : e.message});
  }
});
