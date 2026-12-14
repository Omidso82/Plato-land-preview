import { chromium } from '@playwright/test';
import { mkdir, writeFile } from 'node:fs/promises';
import { createClient } from '@supabase/supabase-js';

const base=process.env.R05_BASE_URL||'http://127.0.0.1:4173';
const fixture=JSON.parse(await (await import('node:fs/promises')).readFile(process.env.R02_FIXTURE_PATH,'utf8'));
const url=process.env.R05_SUPABASE_URL, anon=process.env.R05_ANON_KEY, service=process.env.R05_SERVICE_ROLE_KEY;
if(!url||!anon||!service) throw new Error('R05 local Supabase credentials are incomplete');
const output=process.env.R05_ARTIFACT_DIR||'artifacts/pr451-r05';
await mkdir(output,{recursive:true});
const report={target:'PR #451 candidate e949e48dd6916971809933c7fa128ae73e9058f4',environment:'local disposable Supabase + synthetic accounts',checks:[],screenshots:[]};
const serviceClient=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
const browser=await chromium.launch({headless:true,args:['--no-proxy-server']});
const networkDiagnostics=[];
 browser.on('requestfailed',request=>networkDiagnostics.push({url:request.url(),failure:request.failure()?.errorText||'unknown'}));
function check(name,pass,details){report.checks.push({name,pass:!!pass,...(details===undefined?{}:{details})});if(!pass)throw new Error('Failed: '+name);}
async function capture(page,name){const path=output+'/'+name+'.png';await page.screenshot({path,fullPage:false});report.screenshots.push(path);}
async function login(page,email,password){
 await page.goto(base+'/account?page=login');
 await page.locator('input[type="email"]').first().waitFor({state:'visible',timeout:30000});
 await page.locator('input[type="email"]').first().fill(email);
 await page.locator('input[type="password"]').first().fill(password);
 await page.getByRole('button',{name:/ورود به حساب کاربری/}).click();
 await page.waitForFunction(()=>window.location.pathname==='/',null,{timeout:30000});
}
const ownerClient=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
try{
 const publicGames=await createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}}).from('site_games').select('id,name,enabled').eq('enabled',true);
 check('local anon API exposes the synthetic public game catalog',!publicGames.error&&(publicGames.data||[]).some(row=>row.name==='منچ'),publicGames.error?.message||publicGames.data);
 const ownerAuth=await ownerClient.auth.signInWithPassword({email:fixture.ownerEmail,password:fixture.ownerPassword});
 if(ownerAuth.error)throw ownerAuth.error;
 const ownerRole=await ownerClient.rpc('current_user_role');
 check('owner authentication resolves a real local Supabase session and owner role',!!ownerAuth.data.session&&['owner','مالک کل'].includes(ownerRole.data),ownerRole.data);
 const playerClient=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
 const playerAuth=await playerClient.auth.signInWithPassword({email:fixture.playerEmail,password:fixture.playerPassword});
 if(playerAuth.error)throw playerAuth.error;
 const denied=await playerClient.from('tournaments').update({registration_open:false}).eq('id',fixture.manch).select('id');
 const deniedAsExpected=!!denied.error||(Array.isArray(denied.data)&&denied.data.length===0);
 const afterDenied=await serviceClient.from('tournaments').select('registration_open').eq('id',fixture.manch).single();
 if(afterDenied.error)throw afterDenied.error;
 check('authenticated non-owner cannot change registration through PostgREST/RLS and persisted value stays open',deniedAsExpected&&afterDenied.data.registration_open===true,{returnedRows:denied.data?.length||0,error:denied.error?.code||null,persisted:afterDenied.data.registration_open});
 const page=await browser.newPage({viewport:{width:390,height:844},deviceScaleFactor:3,isMobile:true,hasTouch:true});
 page.on('pageerror',error=>report.pageErrors=[...(report.pageErrors||[]),String(error)]);
 await login(page,fixture.ownerEmail,fixture.ownerPassword);
 check('owner session reaches authenticated app route',page.url().includes('page=')||page.url().endsWith('/'));
 await page.goto(base+'/account?page=admin&section=tournaments');
 const management=page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first();
 await management.waitFor({state:'visible',timeout:30000});
 check('admin panel initially shows open state',/ثبت‌نام باز/.test(await management.innerText()));
 const visuals=page.locator('.live-competition');
 await visuals.waitFor({state:'visible',timeout:30000});
 await visuals.locator('select').first().selectOption(fixture.manch);
 await page.getByText('ثبت‌نام این مسابقه هنوز بسته نشده است',{exact:false}).waitFor({timeout:30000});
 check('draw is blocked while synthetic registration is open',await visuals.getByRole('button',{name:'اجرای قرعه‌کشی حذفی'}).count()===0);
 await capture(page,'open-registration-draw-blocked');
 async function setOwnerRegistration(open){
  const row=page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first();
  await row.getByRole('button',{name:/ویرایش/}).click();
  const form=page.locator('form.form-panel').filter({hasText:'باز بودن ثبت‌نام (طبق زمان‌بندی تعیین‌شده)'});
  await form.waitFor({state:'visible',timeout:10000});
  const toggle=form.locator('label.check-row').filter({hasText:'باز بودن ثبت‌نام'}).locator('input[type="checkbox"]');
  const current=await toggle.isChecked();
  if(current!==open)await toggle.setChecked(open);
  await form.getByRole('button',{name:/ذخیرهٔ ویرایش/}).click();
  await page.getByText('تغییرات مسابقه در پایگاه داده ذخیره شد.',{exact:false}).waitFor({timeout:30000});
  await page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first().getByText(open?'ثبت‌نام باز':'ثبت‌نام بسته',{exact:false}).waitFor({timeout:30000});
 }
 await setOwnerRegistration(false);
 await visuals.getByRole('button',{name:'اجرای قرعه‌کشی حذفی'}).waitFor({state:'visible',timeout:30000});
 check('owner closes registration and draw control becomes available only after closure',true);
 await capture(page,'owner-closed-draw-available');
 await page.reload();
 await page.goto(base+'/account?page=admin&section=tournaments');
 await page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first().getByText('ثبت‌نام بسته',{exact:false}).waitFor({timeout:30000});
 check('closed status persists after a full page reload in the management panel',true);
 async function publicStatus(open){
  await page.goto(base+'/?page=tournaments');
  try{await page.locator('.game-catalog-grid, .selected-game-banner').first().waitFor({state:'visible',timeout:30000});}catch(error){report.publicPage={url:page.url(),cards:await page.locator('.game-catalog-card').count(),banner:await page.locator('.selected-game-banner').count(),body:(await page.locator('body').innerText()).slice(0,2000),networkDiagnostics};throw error;}
  const gameCard=page.locator('.game-catalog-card').filter({hasText:'منچ'}).first();
  if(await gameCard.count())await gameCard.click();
  else if(await page.locator('.selected-game-banner').count()){}
  else { report.publicPage={url:page.url(),cards:await page.locator('.game-catalog-card').count(),banner:await page.locator('.selected-game-banner').count(),body:(await page.locator('body').innerText()).slice(0,3000)}; throw new Error('Public games catalog or selected-game banner not rendered'); }
  await page.getByRole('tab',{name:/مسابقات آینده/}).click();
  const card=page.locator('article.tournament-card').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first();
  await card.waitFor({state:'visible',timeout:30000});
  await card.getByRole('button',{name:open?'ثبت‌نام در این مسابقه':'ثبت‌نام غیرفعال'}).waitFor({state:'visible',timeout:30000});
  check('public tournament card reflects '+(open?'open':'closed')+' registration',await card.getByRole('button',{name:open?'ثبت‌نام در این مسابقه':'ثبت‌نام غیرفعال'}).isDisabled()===!open);
 }
 await publicStatus(false);
 await capture(page,'public-registration-closed');
 await page.goto(base+'/account?page=admin&section=tournaments');
 await page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first().waitFor({state:'visible',timeout:30000});
 await setOwnerRegistration(true);
 await page.reload();
 await page.goto(base+'/account?page=admin&section=tournaments');
 await page.locator('.admin-tournament').filter({hasText:'R05 TEST ONLY — منچ انفرادی'}).first().getByText('ثبت‌نام باز',{exact:false}).waitFor({timeout:30000});
 check('owner reopens registration and open state persists after reload',true);
 await publicStatus(true);
 await capture(page,'public-registration-open');
 const afterOwner=await serviceClient.from('tournaments').select('status,registration_open').eq('id',fixture.manch).single();
 if(afterOwner.error)throw afterOwner.error;
 check('local database final state matches open status; no production endpoint configured',afterOwner.data.status==='published'&&afterOwner.data.registration_open===true,{status:afterOwner.data.status,registration_open:afterOwner.data.registration_open,localUrl:url});
 const nonownerPage=await browser.newPage({viewport:{width:390,height:844}});
 await login(nonownerPage,fixture.playerEmail,fixture.playerPassword);
 await nonownerPage.goto(base+'/account?page=admin&section=tournaments');
 check('non-owner has no editable registration toggle in admin interface',await nonownerPage.getByText('باز بودن ثبت‌نام (طبق زمان‌بندی تعیین‌شده)',{exact:false}).count()===0);
 report.finished=true;
 await nonownerPage.close();
 await page.close();
}catch(error){report.fatal=String(error?.stack||error);report.networkDiagnostics=networkDiagnostics;}
finally{
 await writeFile(output+'/report.json',JSON.stringify(report,null,2));
 await browser.close();
 console.log(JSON.stringify(report,null,2));
 if(report.fatal||report.checks.some(c=>!c.pass))process.exitCode=1;
}
