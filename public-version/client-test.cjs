'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'index.html'),'utf8');
const app=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].at(-1)[1];
const oldURL='https://ornjkxqrxuvkubmwamsb.supabase.co';
const dummyConfig={enabled:true,signupEnabled:true,url:'https://ulkajxnkjtmjsqetmhlx.supabase.co',publishableKey:'sb_publishable_mockonly'};
function makeContext(config,signupSession=null){
 const nodes=new Map(),calls=[],u={id:'test-user',email:'test@example.invalid'};
 const get=id=>{
  if(!nodes.has(id))nodes.set(id,{id,value:'',textContent:'',hidden:false,disabled:false,listeners:{},
   classList:{add(){},remove(){},toggle(){}},addEventListener(type,fn){this.listeners[type]=fn},querySelectorAll(){return[]},removeAttribute(){},close(){}});
  return nodes.get(id);
 };
 const query=(table)=>{const obj={
  select(){return obj},eq(...args){calls.push(['eq',...args]);return obj},in(...args){calls.push(['in',...args]);return obj},
  order(){return obj},range(start){return Promise.resolve({data:start===0&&table==='kp_cashboxes'?[{id:'a',name:'أ'},{id:'b',name:'ب'},{id:'c',name:'ج'}]:[],error:null})},
  maybeSingle(){return Promise.resolve({data:{user_id:u.id,company_id:u.id,role:'manager'},error:null})}
 };return obj};
 const mockDb={ auth:{
  onAuthStateChange(){},getSession:async()=>({data:{session:null},error:null}),
  signUp:async data=>{calls.push(['signup',data]);return{data:{user:u,session:signupSession},error:null}},
  signInWithPassword:async data=>{calls.push(['login',data]);return{data:{user:u},error:null}}
 },rpc:async(name,p)=>{calls.push(['rpc',name,p]);return{data:null,error:null}},from:table=>{calls.push(['from',table]);return query(table)}};
 const window={KHEZENTY_PUBLIC_CONFIG:config,
  supabase:{createClient:(url,key,opts)=>{calls.push(['client',url,key,opts]);return mockDb}},addEventListener(){}};
 const ctx=vm.createContext({window,document:{getElementById:get,querySelectorAll(){return[]},addEventListener(){},body:{classList:{remove(){}}}},
  location:{href:'https://example.invalid/public-version/',protocol:'https:'},navigator:{onLine:true},
  console,URL,Date,Intl,Map,Set,TextEncoder,AbortController,
  setInterval(){},setTimeout(){},clearTimeout(){},localStorage:{getItem(){return null},setItem(){}},confirm:()=>true});
 vm.runInContext(app,ctx);
 return {ctx,calls,get,run:code=>vm.runInContext(code,ctx)};
}
(async()=>{
 for(const c of [{},{...dummyConfig,enabled:false},{...dummyConfig,url:oldURL},{...dummyConfig,url:'https://wrongproject.supabase.co'},{...dummyConfig,publishableKey:'sb_secret_mock'}]){
  const t=makeContext(c);
  assert.equal(t.calls.length,0);
  assert.equal(t.get('loginBtn').disabled,true);
  assert.equal(t.get('signupToggle').disabled,true);
 }
 const loginOnly=makeContext({...dummyConfig,signupEnabled:false});
 assert.equal(loginOnly.calls[0][0],'client');
 assert.equal(loginOnly.get('loginBtn').disabled,false);
 assert.equal(loginOnly.get('signupToggle').disabled,true);
 loginOnly.get('signupToggle').listeners.click();
 assert.equal(loginOnly.get('authTitle').textContent,'تسجيل الدخول');
 loginOnly.run('signupMode=true');
 await loginOnly.get('loginForm').listeners.submit({preventDefault(){}});
 assert.equal(loginOnly.calls.filter(x=>x[0]==='signup').length,0);
 console.log('PASS: login-only mode blocks signup handler and refuses unrelated Supabase projects.');
 const t=makeContext(dummyConfig);
 assert.equal(t.calls[0][0],'client');
 assert.match(t.calls[0][3].auth.storageKey,/khezenty-public-v6-auth/);
 t.get('signupToggle').listeners.click();
 assert.equal(t.get('authTitle').textContent,'إنشاء حساب جديد');
 assert.equal(t.get('passwordConfirm').required,true);
 t.get('email').value='test@example.invalid';
 t.get('password').value='12345678';
 t.get('passwordConfirm').value='wrong';
 await t.get('loginForm').listeners.submit({preventDefault(){}});
 assert.equal(t.calls.filter(x=>x[0]==='signup').length,0);
 t.get('passwordConfirm').value='12345678';
 await t.get('loginForm').listeners.submit({preventDefault(){}});
 const signup=t.calls.find(x=>x[0]==='signup');
 assert.equal(signup[1].email,'test@example.invalid');
 assert.equal(signup[1].options.emailRedirectTo,'https://example.invalid/public-version/');
 assert.equal(t.get('password').value,'');
 assert.match(t.get('authNotice').textContent,/تأكيد/);
 t.run("user={id:'test-user',email:'test@example.invalid'}");
 const d=await t.run('readData()');
 assert.equal(d.bs.length,3);assert.equal(d.all.length,0);
 assert(t.calls.some(x=>x[0]==='rpc'&&x[1]==='kp_initialize'));
 assert(t.calls.some(x=>x[0]==='eq'&&x[1]==='company_id'&&x[2]==='test-user'));
 assert(!t.calls.some(x=>x[0]==='from'&&!x[1].startsWith('kp_')));
 t.run("boxes=[{id:'a',name:'أ'},{id:'b',name:'ب'},{id:'c',name:'ج'}]; transactions=[];");
 for(const b of ['a','b','c']){
  t.get('origin').value=b;
  t.run("fillDestination()");
  const v=t.get('destination').innerHTML;
  assert(!v.includes('value="'+b+'"'));
  assert.equal((v.match(/<option /g)||[]).length,3);
  assert.equal(t.run("balance('"+b+"')"),0);
 }
 assert.equal(t.run('net([{amount:50,type:"income",transfer_id:"T"},{amount:50,type:"expense",transfer_id:"T"}])'),0);
 assert(!/sb_publishable__Y2nXXNfGviRCExkLy0Nrg_q3WQgHtj/.test(html));
 // Exercise the real submitTx handler with fake ledger rows and mocked RPC.
 t.ctx.FormData=class {constructor(f){this.values=f.values}get(name){return this.values[name]??null}};
 t.run("ready=true; lastError=''; refreshing=false; profile={role:'manager'}; refresh=async()=>true; transactions=boxes.map(b=>({cashbox_id:b.id,type:'income',amount:100}));");
 const submit=(from,to,amount)=>{
  t.ctx.testForm={dataset:{id:''},values:{type:'transfer',amount:String(amount),date:'2026-01-01',cashbox:from,to,description:'اختبار'}};
  return t.run('submitTx(testForm)');
 };
 const transfers=()=>t.calls.filter(c=>c[0]==='rpc'&&c[1]==='kp_create_transfer');
 for(const from of ['a','b','c'])for(const to of ['a','b','c'])if(from!==to){
  await submit(from,to,12.34);
  assert.equal(transfers().at(-1)[2].p_from_cashbox,from);
  assert.equal(transfers().at(-1)[2].p_to_cashbox,to);
  assert.equal(transfers().at(-1)[2].p_amount,12.34);
  assert.equal(transfers().at(-1)[2].p_date,'2026-01-01');
  assert.equal(transfers().at(-1)[2].p_description,'اختبار');
 }
 assert.equal(transfers().length,6);
 await submit('a','a',1);
 await submit('a','b',101);
 await submit('a','b',0);
 await submit('a','foreign',1);
 assert.equal(transfers().length,6);
 console.log('PASS: all six submit directions with exact RPC payload; invalid, foreign, same-box and insufficient-balance submissions rejected.');
 console.log('PASS: fail-closed configuration, independent auth, signup validation and redirect, isolated table reads, empty boxes, six menu directions, transfer net.');
})().catch(e=>{console.error(e);process.exitCode=1});
