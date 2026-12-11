import { chromium } from '@playwright/test';
import { mkdir, readFile, writeFile } from 'node:fs/promises';

const base=process.env.R02_BASE_URL||'http://127.0.0.1:4173';
const fixture=JSON.parse(await readFile(process.env.R02_FIXTURE_PATH,'utf8'));
const out=process.env.R02_ARTIFACT_DIR||'artifacts/work9-r02-iphone';
await mkdir(out,{recursive:true});
const report={viewport:{width:390,height:844,deviceScaleFactor:3},checks:[],screenshots:[]};
const browserDiagnostics=[];
const browser=await chromium.launch({headless:true,args:['--no-proxy-server']});
async function login(email,password){
 const context=await browser.newContext({viewport:{width:390,height:844},deviceScaleFactor:3,isMobile:true,hasTouch:true});
 const page=await context.newPage();
 page.on('pageerror',error=>browserDiagnostics.push({type:'pageerror',message:String(error)}));
 page.on('console',message=>{if(message.type()==='error')browserDiagnostics.push({type:'console',message:message.text()})});
 page.on('requestfailed',request=>browserDiagnostics.push({type:'requestfailed',url:request.url(),error:request.failure()?.errorText}));
 await page.goto(`${base}/account?page=login`);
 const emailInput=page.locator('input[type="email"]').first();
 await emailInput.waitFor({state:'visible',timeout:30000}).catch(async error=>{
  report.loginDiagnostics={url:page.url(),title:await page.title(),body:(await page.locator('body').innerText().catch(()=>'' )).slice(0,2000),inputs:await page.locator('input').evaluateAll(nodes=>nodes.map(node=>({type:node.type,placeholder:node.placeholder,ariaLabel:node.getAttribute('aria-label')}))),scripts:await page.locator('script').evaluateAll(nodes=>nodes.map(node=>node.src)),browserDiagnostics};
  await capture(page,'login-failure-390x844').catch(()=>{});
  throw error;
 });
 await emailInput.fill(email);
 await page.locator('input[type="password"]').first().fill(password);
 await page.getByRole('button',{name:/ورود به حساب کاربری/}).click();
 await page.waitForFunction(()=>window.location.pathname==='/',null,{timeout:30000}).catch(async error=>{report.loginDiagnostics={url:page.url(),body:(await page.locator('body').innerText().catch(()=>'' )).slice(0,1200),browserDiagnostics};await capture(page,'login-failure-390x844').catch(()=>{});throw error});
 await page.waitForTimeout(500);
 return {context,page};
}
function check(name,ok,details){report.checks.push({name,pass:!!ok,...(details===undefined?{}:{details})});if(!ok)throw new Error(`Failed: ${name}`)}
async function capture(page,name){const path=`${out}/${name}.png`;await page.screenshot({path,fullPage:false});report.screenshots.push(path)}
try{
 const player=await login(fixture.playerEmail,fixture.playerPassword);
 await player.page.goto(`${base}/account?page=register`);
 const tournament=player.page.locator('select[required]').first();await tournament.waitFor({timeout:30000});
 await tournament.selectOption(fixture.manch);
 await player.page.locator('input[maxlength="60"]').fill('R02 QA Player One');
 await player.page.locator('input[maxlength="80"]').fill('R02QAPlayerOne');
 await player.page.locator('input[type="checkbox"]').first().check({force:true});
 const formText=await player.page.locator('body').innerText();
 const platoId=await player.page.locator('input[maxlength="80"]').inputValue();
 check('registration form contains the selected tournament, identity and accepted rules control',formText.includes('R02 TEST ONLY — سری اول حذفی منچ انفرادی')&&platoId==='R02QAPlayerOne'&&formText.includes('قوانین همین مسابقه را خوانده‌ام و می‌پذیرم')&&await player.page.locator('input[type="checkbox"]').first().isChecked(),formText.slice(0,350));
 check('registration form fits the 390px iPhone viewport',await player.page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
 await capture(player.page,'registration-form-390x844');
 await player.page.locator('form button[type="submit"]').last().click();
 await player.page.getByText('درخواست شما با موفقیت ثبت شد و در انتظار بررسی است',{exact:false}).waitFor({timeout:30000});
 check('registration success confirmation appears',true);
 await capture(player.page,'registration-success-390x844');
 await tournament.selectOption(fixture.manch);
 await player.page.locator('input[maxlength="60"]').fill('R02 QA Player One');
 await player.page.locator('input[maxlength="80"]').fill('R02QAPlayerOne');
 await player.page.locator('input[type="checkbox"]').first().check({force:true});
 await player.page.locator('form button[type="submit"]').last().click();
 await player.page.getByText('ثبت‌نام دوباره مجاز نیست',{exact:false}).waitFor({timeout:30000});
 check('duplicate registration receives an explicit server rejection',true);
 await player.context.close();

 const second=await login(fixture.rejectEmail,fixture.rejectPassword);
 await second.page.goto(`${base}/account?page=register`);
 await second.page.locator('select[required]').first().waitFor({timeout:30000});
 await second.page.locator('select[required]').first().selectOption(fixture.reject);
 await second.page.locator('input[maxlength="60"]').fill('R02 QA Player Two');
 await second.page.locator('input[maxlength="80"]').fill('R02QAPlayerTwo');
 await second.page.locator('input[type="checkbox"]').first().check({force:true});
 await second.page.locator('form button[type="submit"]').last().click();
 await second.page.getByText('درخواست شما با موفقیت ثبت شد و در انتظار بررسی است',{exact:false}).waitFor({timeout:30000});
 await second.context.close();

 const owner=await login(fixture.ownerEmail,fixture.ownerPassword);
 await owner.page.goto(`${base}/account?page=admin`);
 await owner.page.locator('.admin-section-nav').getByRole('button',{name:/درخواست‌ها/}).waitFor({state:'visible',timeout:30000});
 await owner.page.locator('.admin-section-nav').getByRole('button',{name:/درخواست‌ها/}).click();
 await owner.page.getByText('درخواست‌های ثبت‌نام همه مسابقات',{exact:false}).waitFor({timeout:30000});
 const panel=owner.page.locator('.manager-dashboard');
 await panel.getByText('R02 QA Player One',{exact:false}).waitFor({timeout:30000});
 const text=await panel.innerText();
 check('owner sees requests grouped by the two separate test tournaments',text.includes('R02 TEST ONLY — سری اول حذفی منچ انفرادی')&&text.includes('R02 TEST ONLY — QA دوم')&&text.includes('R02QAPlayerOne')&&text.includes('R02QAPlayerTwo'));
 check('management panel fits the 390px iPhone viewport',await owner.page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
 await capture(owner.page,'management-panel-390x844');
 const manch=panel.locator('section').filter({hasText:'R02 QA Player One'}).first();
 await manch.getByRole('button',{name:'تأیید'}).click();
 await panel.getByText('تأیید شده',{exact:false}).waitFor({timeout:30000});
 const secondRow=panel.locator('section').filter({hasText:'R02 QA Player Two'}).first();
 await secondRow.getByRole('button',{name:'رد'}).click();
 await panel.getByText('رد شده',{exact:false}).waitFor({timeout:30000});
 check('owner can approve and reject requests; statuses update on the page',true);
 const predictions=await browser.newContext({viewport:{width:390,height:844},deviceScaleFactor:3,isMobile:true,hasTouch:true});
 const predictionPage=await predictions.newPage();
 await predictionPage.goto(`${base}/series4-predictions/`);
 await predictionPage.getByRole('heading',{name:/پیش‌بینی‌های سری چهارم/}).waitFor({timeout:30000});
 const predictionId=predictionPage.locator('input[maxlength="80"]');
 const answer=predictionPage.locator('select[required]').first();
 await predictionId.fill('R02QAPredictionOne');
 await answer.selectOption('Player A');
 const submit=predictionPage.getByRole('button',{name:'ثبت پیش‌بینی'});
 const colors=await submit.evaluate(el=>({foreground:getComputedStyle(el).color,background:getComputedStyle(el).backgroundColor}));
 const rgb=x=>x.match(/[\d.]+/g).slice(0,3).map(Number).map(v=>{v/=255;return v<=.04045?v/12.92:((v+.055)/1.055)**2.4});
 const lum=c=>{const [r,g,b]=rgb(c);return .2126*r+.7152*g+.0722*b};
 const contrast=(a,b)=>{const [x,y]=[lum(a),lum(b)].sort((m,n)=>n-m);return (x+.05)/(y+.05)};
 check('prediction button foreground contrast meets WCAG AA for normal text',contrast(colors.foreground,colors.background)>=4.5,colors);
 await capture(predictionPage,'series4-prediction-form-390x844');
 await submit.click();
 await predictionPage.getByText('پیش‌بینی شما با موفقیت ثبت شد',{exact:false}).waitFor({timeout:30000});
 check('isolated Series 4 prediction submits through the local Edge Function and shows Persian success feedback',true);
 await predictionId.fill('R02QAPredictionOne');
 await answer.selectOption('Player A');
 await submit.click();
 await predictionPage.getByText('قبلاً در این پیش‌بینی شرکت کرده است',{exact:false}).waitFor({timeout:30000});
 check('isolated Edge Function rejects a duplicate prediction with Persian error feedback',true);
 await capture(predictionPage,'series4-prediction-duplicate-390x844');
 await predictions.close();
 report.finished=true;
}catch(error){report.fatal=String(error?.stack||error)}finally{
 await writeFile(`${out}/report.json`,JSON.stringify(report,null,2));
 await browser.close();
 console.log(JSON.stringify(report,null,2));
 if(report.fatal||report.checks.some(c=>!c.pass))process.exitCode=1;
}
