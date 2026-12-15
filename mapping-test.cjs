const {chromium}=require(process.env.HOME+'/.codex-2/tools/rea/node_modules/rea-agents/node_modules/playwright-core')
const {spawn,execFileSync}=require('child_process'),fs=require('fs'),assert=require('assert')
const tmp=fs.mkdtempSync(require('os').tmpdir()+'/map-')+'/PalmMap.app/Contents'
fs.mkdirSync(tmp+'/MacOS',{recursive:true})
fs.writeFileSync(tmp+'/Info.plist','<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.palm.mapping</string><key>CFBundleExecutable</key><string>PalmMap</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>')
execFileSync('swiftc',['Mapping.swift','-o',tmp+'/MacOS/PalmMap'])
let app=spawn(tmp+'/MacOS/PalmMap'),s=spawn('python3',['server.py','--test']),hits=''
app.stdout.on('data',d=>hits+=d)
s.stderr.pipe(process.stderr)
s.stdout.once('data',async data=>{
 let b
 try{
 b=await chromium.launch({channel:'chrome',headless:true})
 let p=await b.newPage({ignoreHTTPSErrors:true,viewport:{width:390,height:844},isMobile:true,hasTouch:true})
 p.setDefaultTimeout(3000)
 p.on('pageerror',e=>console.error(e.message))
 p.on("response",async r=>{try{const d=await r.json();if(d.error)console.log(d.error);}catch{}})
 await p.waitForTimeout(650)
 await p.goto(data.toString().trim())
 await p.waitForTimeout(750);if(!await p.locator(".app").filter({hasText:"PalmMap"}).count()){console.log(await p.locator("#msg").innerText());await p.locator("#refresh").tap()}
 await p.locator('.app').filter({hasText:'PalmMap'}).first().tap()
 await p.waitForTimeout(1200);console.log(await p.locator("#notice").innerText())
 await p.locator('#surface').waitFor({state:'visible'})
 for(let [width,height,turn] of [[390,844],[390,844,true],[1280,800]]){
 await p.setViewportSize({width,height});await p.waitForTimeout(550)
 if(turn){await p.locator('#turn').tap();await p.waitForTimeout(200)}
 let box=await p.locator('#surface').boundingBox()
 console.log(box)
 assert(Math.abs((turn?box.height/box.width:box.width/box.height)-1.6)<0.002)
 for(let [x,y] of [[40,40],[760,40],[400,250],[40,460],[760,460]]){
 await p.touchscreen.tap(box.x+box.width*(turn?1-y/500:x/800),box.y+box.height*(turn?x/800:y/500))
 await p.waitForTimeout(180)
 }
 }
 await p.waitForTimeout(600);console.log(hits)
 let coords=hits.trim().split('\n').map(r=>r.split(' ').map(Number))
 assert(coords.length===15)
 coords.forEach(([x,y],i)=>assert(Math.abs(x-[40,760,400,40,760][i%5])<=3&&Math.abs(y-[40,40,250,460,460][i%5])<=3))
 }catch(e){console.error(e);process.exitCode=1}finally{if(b)await b.close();s.kill();app.kill()}
})
