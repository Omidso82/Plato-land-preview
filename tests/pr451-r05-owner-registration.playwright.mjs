import { chromium } from '@playwright/test';
import { mkdir, writeFile } from 'node:fs/promises';
import { createClient } from '@supabase/supabase-js';

const base=process.env.R05_BASE_URL||'http://127.0.0.1:4173';
const fixture=JSON.parse(await (await import('node:fs/promises')).readFile(process.env.R02_FIXTURE_PATH,'utf8'));
const url=process.env.R05_SUPABASE_URL, anon=process.env.R05_ANON_KEY, service=process.env.R05_SERVICE_ROLE_KEY;
if(url!=='http://127.0.0.1:54321'||!anon||!service)throw new Error('R06 refuses non-local Supabase or incomplete credentials');
if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(fixture.manch))throw new Error('R06 fixture tournament id is invalid');
const fixtureTitle='R06 TEST ONLY — '+fixture.manch;
const output=process.env.R05_ARTIFACT_DIR||'artifacts/pr451-r05';
await mkdir(output,{recursive:true});
const report={task:'PR #451 R06 targeted public/admin parity',target:'174d146220a466d5ebb4f7e609833463192e45f5',environment:'disposable local Supabase + synthetic tournament ID '+fixture.manch,checks:[],screenshots:[],blockedExternal:[]};
const serviceClient=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
const ownerClient=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
const browser=await chromium.launch({headless:true,args:['--no-proxy-server']});
function check(name,pass,details){report.checks.push({name,pass:!!pass,...(details===undefined?{}:{details})});if(!pass)throw new Error('Failed: '+name);}
async function login(page,email,password){
 await page.goto(base+'/account?page=login');
 await page.locator('input[type="email"]').first().waitFor({state:'visible',timeout:30000});
 await page.locator('input[type="email"]').first().fill(email);
 await page.locator('input[type="password"]').first().fill(password);
 await page.getByRole('button',{name:/ورود به حساب کاربری/}).click();
 await page.waitForFunction(()=>window.location.pathname==='/',null,{timeout:30000});
}
async function setOwnerRegistration(page,title,open){
 const row=page.locator('.admin-tournament').filter({hasText:title}).first();
 await row.getByRole('button',{name:/ویرایش/}).click();
 const form=page.locator('form.form-panel').filter({hasText:'باز بودن ثبت‌نام (طبق زمان‌بندی تعیین‌شده)'});
 await form.waitFor({state:'visible',timeout:10000});
 const toggle=form.locator('label.check-row').filter({hasText:'باز بودن ثبت‌نام'}).locator('input[type="checkbox"]');
 if(await toggle.isChecked()!==open)await toggle.setChecked(open);
 await form.getByRole('button',{name:/ذخیرهٔ ویرایش/}).click();
 await page.getByText('تغییرات مسابقه در پایگاه داده ذخیره شد.',{exact:false}).waitFor({timeout:30000});
 await page.locator('.admin-tournament').filter({hasText:title}).first().getByText(open?'ثبت‌نام باز':'ثبت‌نام بسته',{exact:false}).waitFor({timeout:30000});
}
async function readLocalTournament(){
 const result=await serviceClient.from('tournaments').select('id,title,status,registration_open,registration_starts_at,registration_ends_at,starts_at').eq('id',fixture.manch).single();
 if(result.error)throw result.error;
 return result.data;
}
try{
 const before=await readLocalTournament();
 if(before.id!==fixture.manch)throw new Error('Local tournament ID mismatch');
 const renamed=await serviceClient.from('tournaments').update({title:fixtureTitle}).eq('id',fixture.manch).select('id,title').single();
 if(renamed.error)throw renamed.error;
 check('synthetic fixture is addressed by its validated UUID',renamed.data.id===fixture.manch&&renamed.data.title===fixtureTitle,{id:renamed.data.id,title:renamed.data.title,localUrl:url});
 const ownerAuth=await ownerClient.auth.signInWithPassword({email:fixture.ownerEmail,password:fixture.ownerPassword});
 if(ownerAuth.error)throw ownerAuth.error;
 const ownerRole=await ownerClient.rpc('current_user_role');
 check('owner session is available for the targeted admin interaction',!!ownerAuth.data.session&&['owner','مالک کل'].includes(ownerRole.data),ownerRole.data);
 const page=await browser.newPage({viewport:{width:390,height:844},deviceScaleFactor:3,isMobile:true,hasTouch:true});
 await page.route('**/*',async route=>{
  const target=route.request().url();
  if(target.startsWith('http://127.0.0.1:4173/')||target.startsWith('http://127.0.0.1:54321/')||target.startsWith('data:')||target.startsWith('blob:'))return route.continue();
  report.blockedExternal.push(new URL(target).origin);
  return route.abort();
 });
 page.on('pageerror',error=>report.pageErrors=[...(report.pageErrors||[]),String(error)]);
 await login(page,fixture.ownerEmail,fixture.ownerPassword);
 await page.goto(base+'/account?page=admin&section=tournaments');
 const management=page.locator('.admin-tournament').filter({hasText:fixtureTitle}).first();
 await management.waitFor({state:'visible',timeout:30000});
 async function compareState(open){
  const db=await readLocalTournament();
  const expectedAdmin=open?'ثبت‌نام باز':'ثبت‌نام بسته';
  const adminText=await page.locator('.admin-tournament').filter({hasText:fixtureTitle}).first().innerText();
  check('admin panel agrees with the exact UUID row ('+(open?'open':'closed')+')',db.registration_open===open&&adminText.includes(expectedAdmin),{id:db.id,registration_open:db.registration_open,adminText});
  await page.goto(base+'/?page=tournaments');
  await page.getByText(fixtureTitle,{exact:true}).first().waitFor({state:'visible',timeout:30000});
  const card=page.locator('.tournament-directory__card').filter({hasText:fixtureTitle}).first();
  await card.waitFor({state:'visible',timeout:30000});
  const expectedState=open?'registration':'published';
  await page.waitForFunction(({title,state})=>{
   const item=[...document.querySelectorAll('.tournament-directory__card')].find(el=>el.querySelector('h3')?.textContent?.trim()===title);
   return item?.getAttribute('data-state')===state;
  },{title:fixtureTitle,state:expectedState},{timeout:30000});
  const actualState=await card.getAttribute('data-state');
  const status=(await card.locator('.tournament-directory__status').innerText()).trim();
  const action=(await card.locator('.tournament-directory__action').innerText()).trim();
  const href=await card.locator('.tournament-directory__action').getAttribute('href');
  const publicMatches=open
   ? actualState==='registration'&&status==='ثبت‌نام باز'&&action==='ثبت‌نام'
   : actualState==='published'&&status==='منتشرشده'&&action==='مشاهدهٔ جزئیات'&&decodeURIComponent(href||'').includes(fixture.manch);
  check('public directory state matches the exact UUID row ('+(open?'open':'closed')+')',publicMatches,{id:db.id,title:fixtureTitle,expectedState,actualState,status,action,href,registration_open:db.registration_open});
  await page.screenshot({path:output+'/r06-public-'+(open?'open':'closed')+'.png',fullPage:false});
  report.screenshots.push(output+'/r06-public-'+(open?'open':'closed')+'.png');
 }
 await compareState(true);
 await page.goto(base+'/account?page=admin&section=tournaments');
 await setOwnerRegistration(page,fixtureTitle,false);
 await compareState(false);
 await page.goto(base+'/account?page=admin&section=tournaments');
 await setOwnerRegistration(page,fixtureTitle,true);
 await compareState(true);
 const finalRow=await readLocalTournament();
 check('targeted test leaves only the synthetic local row open',finalRow.registration_open===true,{id:finalRow.id,registration_open:finalRow.registration_open,localUrl:url});
 report.externalRequestsWereBlocked=true;
 report.finished=true;
 await page.close();
}catch(error){
 report.fatal=String(error?.stack||error);
}
finally{
 await writeFile(output+'/report.json',JSON.stringify(report,null,2));
 await browser.close();
 console.log(JSON.stringify(report,null,2));
 if(report.fatal||report.checks.some(c=>!c.pass))process.exitCode=1;
}
