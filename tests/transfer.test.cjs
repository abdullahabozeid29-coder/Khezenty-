// Run from the repository with Node.js: node tests/transfer.test.cjs
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const filename = process.argv[2] || path.join(__dirname, '..', 'index.html');
const html = fs.readFileSync(filename, 'utf8');
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
const js = scripts.find(s => s[1].includes('async function submitTx('))?.[1];
if (!js) throw new Error('Application script not found');
// This test supplies an in-memory DOM and RPC stub. It never contacts Supabase.
new vm.Script(js);
const blocks=[
 js.slice(js.indexOf('function txForm('),js.indexOf('function passwordForm(')),
 js.slice(js.indexOf('async function submitTx('),js.indexOf('async function deleteTx('))
].join('\n');
const run=vm.runInNewContext(`(async()=>{
 const results=[];
 const boxes=[{id:'a',name:'رئيسية'},{id:'b',name:'فرع'},{id:'c',name:'مكتب'}];
 const transactions=boxes.map(b=>({id:'opening-'+b.id,cashbox_id:b.id,type:'income',amount:1000}));
 let mutating=false, allowConfirm=true, serverFail=false, calls=[], errors=[], dialogs=0,lastHTML='';
 const el=()=>({value:'',textContent:'',disabled:false,classes:new Set(),get classList(){return {toggle:(k,v)=>v?this.classes.add(k):this.classes.delete(k),add:k=>this.classes.add(k)}}});
 const elements={};for(const id of ['movementType','origin','destination','originLabel','originField','destinationField','transferHint','categoryField','documentField','txCategory','txDocument','categoryList','formError','submit'])elements[id]=el();
 const form={dataset:{id:''},querySelector:()=>elements.submit,values:{}};
 elements.txForm=form;
 const $=id=>elements[id],esc=v=>String(v??''), field=(label,input)=>label+input,formFoot=()=>'<button type="submit">حفظ</button>';
 const walletOptions=origin=>boxes.map(b=>'<option value="'+b.id+'">'+b.name+'</option>').join('');
 const today=()=> '2026-12-15', isTransfer=t=>Boolean(t.transfer_id), amount=t=>Math.round(Number(t.amount)*100);
 const net=rows=>rows.reduce((s,t)=>s+(t.type==='income'?1:-1)*amount(t),0),balance=id=>net(transactions.filter(t=>t.cashbox_id===id));
 const guard=()=>true,toast=()=>{},money=x=>String(x),boxName=id=>boxes.find(b=>b.id===id)?.name;
 const formError=x=>errors.push(x),confirm=()=>allowConfirm, unwrap=async p=>{const r=await p;if(r.error)throw r.error;return r.data};
 const dialogOpen=(title,h)=>{dialogs++;lastHTML=h;elements.origin.value='a';elements.destination.value=''};
 class FormData{constructor(f){this.f=f}get(k){return this.f.values[k]??null}}
 const perform=async cb=>{try{await cb()}catch(e){formError(e.message)}};
 const db={rpc:async(name,args)=>{calls.push({name,args});if(serverFail)return {error:new Error('mock error')};const common={amount:args.p_amount,transfer_id:'fake'+calls.length};transactions.push({...common,cashbox_id:args.p_from_cashbox,type:'expense'},{...common,cashbox_id:args.p_to_cashbox,type:'income'});return {data:true}}};
 ${blocks}
 const check=(state,msg)=>{if(!state)throw Error(msg)};
 const choices=()=>Array.from(elements.destination.innerHTML.matchAll(/<option value="([^"]*)">/g),m=>m[1]).join(',');
 txForm('transfer');
 check(lastHTML.includes('id="origin"')&&lastHTML.includes('id="destination"'),'required selects');
 check(elements.originLabel.textContent==='من خزينة'&&elements.destination.value==='','label / required destination');
 for(const from of ['a','b','c']){elements.origin.value=from;fillDestination();check(choices()===['',...['a','b','c'].filter(x=>x!==from)].join(','),'destination exclusion '+from)}
 elements.origin.value='a';elements.destination.value='b';elements.txCategory.value='cat';elements.txDocument.value='doc';form.values.amount='10';form.values.date='2026-12-15';form.values.description='test';
 elements.movementType.value='income';applyMovementType();check(elements.destination.disabled&&elements.destinationField.classes.has('hidden')&&!elements.txCategory.disabled,'income fields');
 elements.movementType.value='transfer';applyMovementType();check(!elements.destination.disabled&&elements.destination.value==='b'&&elements.txCategory.disabled&&elements.txDocument.disabled,'transfer fields');
 check(dialogs===1&&form.values.amount==='10'&&form.values.date==='2026-12-15'&&form.values.description==='test','no rerender');
 elements.movementType.value='expense';applyMovementType();check(elements.txCategory.value==='cat'&&elements.txDocument.value==='doc','category kept');
 elements.origin.value='b';fillDestination('b');check(elements.destination.value==='','stale destination cleared');
 results.push('PASS: 3 destination lists, no self selection, explicit destination, form preservation and field visibility logic');
 const transfer=async(from,to,raw)=>{form.values={type:'transfer',cashbox:from,to,amount:raw,date:'2026-12-15',description:'test'};await submitTx(form)};
 for(const from of ['a','b','c'])for(const to of ['a','b','c'].filter(x=>x!==from)){
  const prev=net(transactions),src=balance(from),dest=balance(to),n=calls.length;await transfer(from,to,'12.34');
  check(calls.length===n+1&&net(transactions)===prev&&balance(from)===src-1234&&balance(to)===dest+1234,'pair/balance');
  const last=calls.at(-1);check(last.name==='create_cash_transfer'&&last.args.p_from_cashbox===from&&last.args.p_to_cashbox===to&&last.args.p_amount===12.34&&last.args.p_date==='2026-12-15'&&last.args.p_description==='test','RPC exact args');
 }
 results.push('PASS: 6 directions; single mock RPC each; balances conserved');
 await transfer('a','','1');await transfer('a','a','1');await transfer('a','z','1');await transfer('a','b','99999');await transfer('a','b','0');await transfer('a','b','1.234');
 check(calls.length===6&&errors.length===6,'reject invalid input');
 allowConfirm=false;await transfer('a','b','1');check(calls.length===6,'cancel');
 allowConfirm=true;serverFail=true;const prev=net(transactions),src=balance('a'),dest=balance('b');await transfer('a','b','1');check(errors.at(-1)==='mock error'&&net(transactions)===prev&&balance('a')===src&&balance('b')===dest,'RPC error');
 results.push('PASS: missing/same/unknown destination, insufficient balance, invalid amount, cancellation, simulated RPC error');
 boxes.splice(1);txForm('income');check(!lastHTML.includes('value="transfer"'),'single wallet');results.push('PASS: single wallet cannot select transfer');
 return results;
})()`,{});
run.then(r=>console.log(r.join('\n'))).catch(e=>{console.error(e);process.exit(1)});
