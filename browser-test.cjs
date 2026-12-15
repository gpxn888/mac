const {chromium}=require(process.env.HOME+'/.codex-2/tools/rea/node_modules/rea-agents/node_modules/playwright-core')
const s=require('child_process').spawn('python3',['server.py','--test'])
s.stderr.pipe(process.stderr)
s.stdout.once('data',async data=>{
 let b
 try{
 b=await chromium.launch({channel:'chrome',headless:true})
 let p=await b.newPage({ignoreHTTPSErrors:true,viewport:{width:390,height:844},isMobile:true,hasTouch:true})
 p.setDefaultTimeout(6000)
 p.on('pageerror',console.error)
 await p.goto(data.toString().trim())
 await p.locator('.app').first().waitFor();console.log(await p.evaluate(()=>apps.find(a=>a.id==='com.apple.calculator')));await p.locator('input').fill(await p.evaluate(()=>apps.find(a=>a.id==='com.apple.calculator').name))
 await p.locator('.app').first().tap()
 await p.locator('#more').tap();await p.locator('#controls').tap();await p.locator('.calc').waitFor()
 for(let label of [/清除/,/清除/,'7','加','2','等于']){
 await p.getByText(label,{exact:true}).first().tap()
 await p.waitForFunction(()=>!pending);console.log(await p.locator("#msg").innerText(),await p.locator(".calc p").first().innerText())
 }
 await p.waitForTimeout(2200);  console.log(await p.locator('.calc p').first().innerText(),await p.evaluate(()=>document.body.scrollWidth))
 if(await p.locator('.calc p').last().innerText()!=='9')throw Error('结果不匹配');await p.screenshot({path:'preview.png'})
 await p.getByText(/清除/,{exact:true}).tap()
 await p.waitForFunction(()=>!pending);console.log(await p.locator("#msg").innerText(),await p.locator(".calc p").first().innerText())
 }catch(e){console.error(e.message);process.exitCode=1}finally{if(b)await b.close();s.kill()}
})
