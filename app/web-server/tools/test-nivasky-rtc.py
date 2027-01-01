"""Local smoke test with two isolated Chromium contexts and synthetic A/V only."""
import asyncio
import os
from pathlib import Path
from playwright.async_api import async_playwright

source = (Path(__file__).resolve().parents[1] / 'web/src/nivasky_rtc.js').read_text(encoding='utf-8')

async def check(browser, video, android_first):
    signals = {}
    users = {}
    def rpc(uid, message):
        if message['op'] == 'signal':
            signals[message['peer']] = {uid:message['description']}
        elif message['op'] == 'leave':
            users.pop(uid,None)
        else:
            users[uid] = 'Tester ' + uid
        return dict(me=uid,id='test',video=video,ended=False,
                    peers={k:v for k,v in users.items() if k!=uid},signals=signals.get(uid,{}))
    pages=[]
    portal=os.getenv("NIVASKY_TEST_PORTAL")
    for uid in ['1','2']:
        page=await browser.new_page()
        pages.append(page)
        android = (uid == "1") == android_first
        if portal and not android:
            response=await page.goto(portal + '/login/')
            assert response.ok and response.url.startswith('https://')
            assert await page.evaluate("window.isSecureContext && !!navigator.mediaDevices?.getUserMedia")
        else:
            await page.route('http://localhost:8765/**',lambda route: route.fulfill(content_type='text/html',body='<body></body>'))
            await page.goto('http://localhost:8765/')
        await page.expose_function('send',lambda msg,uid=uid:rpc(uid,msg))
        initial={'video':video, 'op':'start' if uid=='1' else 'answer'}
        if uid=='2':
            initial['id']='test'
        if android:
            await page.evaluate("""initial => {
              window.NivaskyHost = {
                initial: () => JSON.stringify(initial),
                request: async (id, text) => window.nvReply(id,{result:"success",...await window.send(JSON.parse(text))}),
                close: () => {}
              };
            }""", initial)
        await page.evaluate(source)
        if not android:
            await page.evaluate("initial=>{void nvRTC.start(initial,window.send)}",initial)
        for _ in range(50):
            if uid in users: break
            await asyncio.sleep(0.1)
        assert uid in users
    for page in pages:
        try:
            await page.wait_for_function("""v=>document.body.innerText.includes('Connected') &&
                [...document.querySelectorAll('video')].some(el=>!el.muted && el.srcObject?.getAudioTracks()[0]?.readyState==='live' &&
                (!v || el.videoWidth>0))""",arg=video,timeout=22000)
        except Exception:
            print(await page.locator('body').inner_text())
            raise
        await page.get_by_text("Mute",exact=True).click()
        await page.get_by_text("Unmute",exact=True).click()
    await pages[0].get_by_text("End call",exact=True).click()
    for page in pages: await page.close()
    print("PASS Android bridge to browser" if android_first else "PASS browser to Android bridge", "video" if video else "voice")

async def main():
    async with async_playwright() as pw:
        browser=await pw.chromium.launch(channel="chrome", headless=True,
            args=['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream','--autoplay-policy=no-user-gesture-required'])
        try:
            for video in (False,True):
                for android_first in (True,False): await check(browser,video,android_first)
        finally:
            await browser.close()

asyncio.run(main())
