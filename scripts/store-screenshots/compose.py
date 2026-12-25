"""Puts captions around the screenshots StoreScreenshots took.

Reads raw-iphone/*.png and raw-ipad/*.png in the current folder and writes
final/*.jpg (6.9-inch iPhone, 13-inch iPad). Needs Google Chrome and sips.
"""
import subprocess,os
from concurrent.futures import ThreadPoolExecutor
C="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; S=os.getcwd(); os.makedirs('final',exist_ok=True)
slides=[("1-thunder","reading-2","Read aloud.<br>Hear the story.","Thunder rolls right as you say it"),
("2-shelf","home","Bedtime books<br>that make sounds","Your own printed books, on one shelf"),
("3-pages","pages","Photograph it once","The sounds are ready before you read"),
("4-door","reading-8","The right sound,<br>right on the word","Pages follow your reading by themselves"),
("5-recap","recap","Better every night","One tap on Wrong, and it won’t play there again")]
dev={"iphone":(1320,2868,1060,150,56,122,48,92),"ipad":(2064,2752,1560,150,60,150,62,44)}
def go(a):
    d,(n,src,h,s)=a; W,H,w,top,gap,fs,ss,r=dev[d]
    html=f'''<html><meta charset="utf-8"><body style="margin:0;width:{W}px;height:{H}px;overflow:hidden;background:radial-gradient(ellipse at 50% 38%,#33418A 0%,#1A2148 48%,#0B0F26 100%);text-align:center;color:#F4EFE4">
<div style="height:{int(fs*1.1*2+top+ss*2.1)}px;box-sizing:border-box;padding-top:{top}px;display:flex;flex-direction:column;justify-content:center">
<div style="font:600 {fs}px/1.08 ui-serif,'New York',Georgia">{h}</div>
<div style="font:500 {ss}px/1.3 system-ui,'Helvetica Neue',Helvetica;color:#F2B45A;margin-top:{int(ss*.55)}px">{s}</div></div>
<img src="raw-{d}/{src}.png" style="margin-top:{gap}px;width:{w}px;border-radius:{r}px;border:10px solid #3A4684;box-shadow:0 40px 120px rgba(0,0,0,.6)"></body></html>'''
    f=f"{S}/c-{d}-{n}.html"; open(f,"w").write(html); p=f"{S}/final/{d}-{n}.png"
    subprocess.run([C,"--headless=new",f"--user-data-dir={S}/ct-{d}-{n}",f"--screenshot={p}",f"--window-size={W},{H}","--force-device-scale-factor=1","--hide-scrollbars","file://"+f],capture_output=True,timeout=50)
    subprocess.run(["sips","-s","format","jpeg","-s","formatOptions","92",p,"--out",p[:-3]+"jpg"],capture_output=True); os.remove(p)
with ThreadPoolExecutor(3) as e: list(e.map(go,[(d,s) for d in dev for s in slides]))
o='<body style="margin:0;background:#777;display:flex;flex-wrap:wrap;gap:8px;width:1560px">'+''.join(f'<img src="final/{d}-{s[0]}.jpg" width=304>' for d in dev for s in slides)
open("sheet-final.html","w").write(o)
subprocess.run([C,"--headless=new",f"--user-data-dir={S}/ct-sheet",f"--screenshot={S}/sheet-final.png","--window-size=1560,1080","--hide-scrollbars",f"file://{S}/sheet-final.html"],capture_output=True)
