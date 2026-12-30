// Offline test of the actual application logic. No production data or requests.
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const file=process.argv[2]||path.join(__dirname,'..','index.html');
const html=fs.readFileSync(file,'utf8');
const js=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].find(s=>s[1].includes('async function submitTx('))?.[1];
if(!js)throw Error('Application script missing');
new vm.Script(js);
const end=js.indexOf("$('loginForm').addEventListener");
if(end<0)throw Error('Application entry point missing');
const cells={txResults:{innerHTML:''}};
const ctx={fillRect(){},fillText(){},measureText:s=>({width:[...String(s)].length*12})};
const document={getElementById:id=>cells[id],createElement:()=>({getContext:()=>ctx,toDataURL:()=> 'data:image/jpeg;base64,AA=='})};
const results=vm.runInNewContext(js.slice(0,end)+`
(()=>{
 const result=[],check=(x,m)=>{if(!x)throw Error(m)},equal=(a,b,m)=>check(JSON.stringify(a)===JSON.stringify(b),m+': '+JSON.stringify(a));
 const date='2024-03-01';
 equal(periodRange('today',date,[]),['2024-03-01','2024-03-01'],'today');
 equal(periodRange('week',date,[]),['2024-02-24','2024-03-01'],'seven days spanning leap day');
 equal(periodRange('previous',date,[]),['2024-02-01','2024-02-29'],'previous leap month');
 equal(periodRange('previous','2025-01-03',[]),['2024-12-01','2024-12-31'],'previous year');
 equal(periodRange('month','2025-01-03',[]),['2025-01-01','2025-01-03'],'month');
 equal(periodRange('year','2025-12-03',[]),['2025-01-01','2025-12-03'],'year');
 equal(periodRange('all',date,[{transaction_date:'2023-09-05'},{transaction_date:'2025-01-02'},{transaction_date:'bad'}]),['2023-09-05','2025-01-02'],'all periods');
 result.push('PASS: date presets including leap months and year boundaries');
 boxes=[{id:'a',name:'الرئيسية'},{id:'b',name:'الفرع'},{id:'c',name:'المكتب'}];
 profile={role:'manager'};
 const row=(id,cashbox_id,type,amount,transaction_date,transfer_id=null,document_no=null)=>({id,cashbox_id,type,amount,transaction_date,transfer_id,document_no,description:id,category:'أخرى',created_at:transaction_date+'T12:00:00Z'});
 transactions=[
  row('open','a','income',100,'2024-02-29'),
  row('open-b','b','income',50,'2024-02-29'),
  row('a-sales','a','income',30.25,'2024-03-01'),
  row('b-spend','a','expense',10.15,'2024-03-01'),
  row('out','a','expense',20,'2024-03-02','pair'),
  row('in','b','income',20,'2024-03-02','pair')
 ];
 fromDate='2024-03-01';toDate='2024-03-02';reportWallet='a';
 const base=reportData(),r=runningBalances(base.rows,base.opening);
 equal([base.opening,base.income,base.expense,base.incoming,base.outgoing,base.closing],[10000,3025,1015,0,2000,10010],'selected wallet summary');
 equal([...r.entries()],[['a-sales',13025],['b-spend',12010],['out',10010]],'running balance chronological');
 const model=makeReportModel();
 check(model.colTitles.length===7&&model.rows.length===3&&model.rows.at(-1).at(-1)==='100.10','report model running balance');
 check(reports().includes('الرصيد بعد الحركة')&&reports().includes('data-period="previous"'),'report UI');
 check(previewMarkup(model).includes('الرصيد بعد الحركة')&&previewMarkup(model).includes('100.10'),'preview column');
 check(csvText(model.txs,model.running).includes('الرصيد بعد الحركة')&&csvText(model.txs,model.running).includes('"100.10"'),'CSV column');
 check(canvasPages(model).length>0,'PDF layout logic smoke test (mock canvas)');
 reportWallet='all';const all=reportData(),allModel=makeReportModel();
 equal([all.opening,all.income,all.expense,all.incoming,all.outgoing,all.closing],[15000,3025,1015,2000,2000,17010],'combined report unchanged');
 check(allModel.running===null&&allModel.colTitles.length===6&&!csvText(allModel.txs).includes('الرصيد بعد الحركة'),'all-wallet export unchanged');
 check(canvasPages(allModel).length>0,'combined report PDF layout smoke');
 check(canvasPages(makeVoucherModel(transactions[2])).length>0,'voucher PDF layout smoke');
 result.push('PASS: selected wallet running balance, all-wallet totals, report UI/CSV/PDF model');
 const original=JSON.stringify(transactions);
 let integrity=inspectIntegrity(transactions,boxes);
 equal([integrity.transferCount,integrity.incomplete,integrity.duplicates,integrity.negative,integrity.issues.length],[1,0,0,0,0],'healthy');
 check(JSON.stringify(transactions)===original,'audit must not change data');
 const flawed=[...transactions,
  row('only-out','a','expense',2,'2024-03-03','missing'),
  row('bad-out','a','expense',4,'2024-03-03','wrong-amount'),
  row('bad-in','b','income',3,'2024-03-03','wrong-amount'),
  row('same-out','a','expense',1,'2024-03-03','same-box'),
  row('same-in','a','income',1,'2024-03-03','same-box'),
  row('dated-out','a','expense',1,'2024-03-03','wrong-date'),
  row('dated-in','b','income',1,'2024-03-04','wrong-date'),
  row('duplicate-1','b','income',1,'2024-03-03',null,'DOC-77'),
  row('duplicate-2','b','income',1,'2024-03-03',null,'doc-77'),
  row('negative','c','expense',10,'2024-03-03')
 ];
 integrity=inspectIntegrity(flawed,boxes);
 equal([integrity.transferCount,integrity.incomplete,integrity.duplicates,integrity.negative,integrity.issues.length],[5,4,1,1,6],'problem cases');
 transactions=flawed;check(integrityPanel().includes('تكرار محتمل للمستند')&&integrityTeaser().includes('ملاحظات'),'manager review UI');
 const L=ledger();check(L.accs.some(x=>x.code==='9999'),'invalid transfer goes to suspense');
 check(audit().includes('فحص سلامة البيانات'),'audit view');
 check(home().includes('سلامة البيانات'),'manager home');
 profile.role='data_entry';check(!home().includes('سلامة البيانات'),'review not shown to data entry');
 profile.role='manager';lastError='offline';check(integrityPanel().includes('المزامنة غير مكتملة'),'stale warning');lastError='';
 result.push('PASS: integrity checks, no mutation, permissions display, stale warning, suspense');
 transactions=JSON.parse(original);typeFilter='transfer';walletFilter='all';search='';
 renderTxResults();check($('txResults').innerHTML.includes('صافي الحركات المحددة')&&$('txResults').innerHTML.includes('تحويلات واردة'),'filtered totals');
 check(net(filtered())===0&&business(filtered(),'income')===0&&business(filtered(),'expense')===0,'internal transfers excluded from operating amounts');
 check(transactionsPage().includes('data-action="reset-filters"')&&transactionsPage().includes('data-period="week"'),'filter UI');
 result.push('PASS: transfer-filter totals and quick filter markup');
 return result;
})()
`,{window:{},document,console,atob,Uint8Array,TextEncoder});
console.log(results.join('\n'));
