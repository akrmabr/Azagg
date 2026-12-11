/* ===== طبقة البيانات: Supabase عبر REST، أو تخزين محلي عند عدم الإعداد ===== */
const API=(()=>{
const U=(CFG.URL||'').replace(/\/$/,''),K=CFG.KEY||'',remote=!!(U&&K);
if(remote)delete SC.user; /* المستخدمون يُدارون من Supabase Auth */
const PUB=['set','dest','pkg','offer','hotel','blog','gal','faq','why','rev'],PW=['book','visa','msg','sub','rev'];
let tok=null,auth=null,snap={},mode='pub',q=Promise.resolve();
const J=JSON.stringify,kk=(k,o)=>k+'/'+(k=='set'?'main':o.id);
const H=x=>({apikey:K,Authorization:'Bearer '+(tok||K),'Content-Type':'application/json',...x});
function keep(j){tok=j.access_token;auth={t:j.access_token,r:j.refresh_token,e:Date.now()+j.expires_in*1e3,u:j.user.id,m:j.user.email};localStorage.setItem('athq_auth',J(auth))}
async function fresh(){if(!auth||auth.e-Date.now()>6e4)return;const r=await fetch(U+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:K,'Content-Type':'application/json'},body:J({refresh_token:auth.r})});if(!r.ok){logout();throw new Error('انتهت الجلسة، سجّل الدخول من جديد')}keep(await r.json())}
async function rq(p,o={}){await fresh();const r=await fetch(U+p,{...o,headers:H(o.headers)});if(!r.ok){let m=await r.text();try{m=JSON.parse(m).message||m}catch(e){}throw new Error(String(m).slice(0,160))}if(r.status==204)return null;const t=await r.text();return t?JSON.parse(t):null}
const norm=()=>{Object.keys(SC).forEach(k=>DB[k]=DB[k]||[]);DB.set=DB.set||{...SDEF}};
function snapshot(){snap={};for(const k in DB){if(k!='set'&&!SC[k])continue;(k=='set'?[DB.set]:DB[k]).forEach(o=>snap[kk(k,o)]=J(o))}}
async function load(pub){
 if(!remote){let d=null;try{d=JSON.parse(localStorage.getItem('athq'))}catch(e){}if(!d||!d.set)d=seed();DB=d;norm();snapshot();return DB}
 let rows=[],f=0;const flt=pub?'&collection=in.('+PUB.join(',')+')':'';
 for(;;){const r=await rq('/rest/v1/athq_records?select=collection,data&order=created_at'+flt,{headers:{'Range-Unit':'items',Range:f+'-'+(f+999)}});rows=rows.concat(r||[]);if(!r||r.length<1000)break;f+=1000}
 DB={};norm();api.empty=!rows.some(r=>r.collection=='set');
 rows.forEach(r=>{if(r.collection=='set')DB.set=r.data;else if(DB[r.collection])DB[r.collection].push(r.data)});
 DB.set={...SDEF,...DB.set};
 api.empty=!rows.some(r=>r.collection=='set');
 snapshot();
 if(api.empty)delete snap['set/main'];
 return DB}
async function run(){
 if(!remote){localStorage.setItem('athq',J(DB));return}
 const cur={},up={},del={};
 for(const k in DB){if(k!='set'&&!SC[k])continue;if(mode=='pub'&&!PW.includes(k))continue;(k=='set'?[DB.set]:DB[k]).forEach(o=>{const y=kk(k,o);cur[y]=1;if(snap[y]!==J(o))(up[k]=up[k]||[]).push(o)})}
 if(mode=='adm')for(const y in snap)if(!cur[y]){const i=y.indexOf('/');(del[y.slice(0,i)]=del[y.slice(0,i)]||[]).push(y.slice(i+1))}
 const adm=mode=='adm';
 for(const k in up){await rq('/rest/v1/athq_records'+(adm?'?on_conflict=collection,id':''),{method:'POST',headers:{Prefer:(adm?'resolution=merge-duplicates,':'')+'return=minimal'},body:J(up[k].map(o=>({collection:k,id:k=='set'?'main':o.id,data:o})))});up[k].forEach(o=>snap[kk(k,o)]=J(o))}
 for(const k in del){await rq('/rest/v1/athq_records?collection=eq.'+k+'&id=in.('+del[k].map(encodeURIComponent).join(',')+')',{method:'DELETE'});del[k].forEach(i=>delete snap[k+'/'+i])}}
const save=()=>q=q.then(run,run);
async function login(e,p){const r=await fetch(U+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:K,'Content-Type':'application/json'},body:J({email:e,password:p})});const j=await r.json().catch(()=>({}));if(!r.ok)throw new Error('البريد الإلكتروني أو كلمة المرور غير صحيحة');keep(j)}
async function restore(){try{auth=JSON.parse(localStorage.getItem('athq_auth')||'null')}catch(e){}if(!auth)return false;tok=auth.t;try{await fresh();return true}catch(e){return false}}
async function role(){const r=await rq('/rest/v1/athq_staff?select=role&user_id=eq.'+auth.u);return r&&r[0]?r[0].role:null}
function logout(){tok=null;auth=null;try{localStorage.removeItem('athq_auth')}catch(e){}}
const setPassword=p=>rq('/auth/v1/user',{method:'PUT',body:J({password:p})});
async function upload(f){
 if(!f || !/^image\/(jpeg|png|webp|gif)$/.test(f.type))throw new Error('صيغة الصورة غير مدعومة. استخدم JPG أو PNG أو WEBP أو GIF');
 if(f.size>3e6)throw new Error('حجم الصورة يتجاوز 3MB');
 if(!remote)return new Promise(r=>{const x=new FileReader();x.onload=()=>r(x.result);x.readAsDataURL(f)});
 await fresh();const n=Date.now().toString(36)+Math.random().toString(36).slice(2,6)+'.'+((f.name.split('.').pop()||'jpg').replace(/\W/g,'')||'jpg');
 const r=await fetch(U+'/storage/v1/object/athq-media/'+n,{method:'POST',headers:{apikey:K,Authorization:'Bearer '+tok,'Content-Type':f.type||'application/octet-stream'},body:f});
 if(!r.ok)throw new Error('فشل رفع الصورة (تحقق من صلاحيات المدير ومن إنشاء الـ bucket)');return U+'/storage/v1/object/public/athq-media/'+n}
async function uploadBooking(f){if(!remote)throw new Error('Supabase غير مربوط');if(!f||!['image/jpeg','image/png','image/webp','application/pdf'].includes(f.type))throw new Error('صيغة الملف غير مدعومة');if(f.size>5*1024*1024)throw new Error('الحد الأقصى 5MB');const ext=({ 'image/jpeg':'jpg','image/png':'png','image/webp':'webp','application/pdf':'pdf'})[f.type],path='booking-inbox/'+Date.now().toString(36)+'-'+Math.random().toString(36).slice(2,10)+'.'+ext;const r=await fetch(U+'/storage/v1/object/athq-booking-private/'+path,{method:'POST',headers:{apikey:K,Authorization:'Bearer '+(tok||K),'Content-Type':f.type,'x-upsert':'false'},body:f});if(!r.ok)throw new Error('فشل رفع مستند الحجز؛ تحقق من تشغيل SQL وسياسات Storage');return {path,name:f.name,type:f.type,size:f.size}}
async function signedBooking(path){await fresh();const r=await fetch(U+'/storage/v1/object/sign/athq-booking-private/'+path,{method:'POST',headers:H(),body:J({expiresIn:900})});if(!r.ok)throw new Error('تعذر فتح مستند الحجز');const j=await r.json();return U+'/storage/v1'+j.signedURL}
const api={remote,empty:false,load,save,login,restore,role,logout,setPassword,upload,uploadBooking,signedBooking,setMode:m=>mode=m,get uid(){return auth&&auth.u},get email(){return auth&&auth.m}};
return api})();
