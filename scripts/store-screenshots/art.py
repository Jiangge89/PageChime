"""Draws the made-up picture books in the App Store and website screenshots.

Writes art/<language>/*.png to the current folder (needs rsvg-convert), one
folder for each language in books.json, or only for those named as arguments.
Each also gets story.json: what the scripted reader says, and the names of the
buttons PageChimeUITests/StoreScreenshots.swift presses in that language.
The drawings and stories are ours, so no real book appears in the store.
"""
import json
import os
import re
import sys
import math,random,subprocess
HERE=os.path.dirname(os.path.abspath(__file__))
BOOKS=json.load(open(os.path.join(HERE,'books.json'),encoding='utf-8'))
CATALOG=json.load(open(os.path.join(HERE,'../../PageChime/Localizable.xcstrings'),encoding='utf-8'))['strings']
W,H=1240,1754
def stars(n,seed,ymax,c="#FFF3D6"):
    r=random.Random(seed); return ''.join(f'<circle cx="{r.randint(20,W-20)}" cy="{r.randint(20,ymax)}" r="{r.choice([3,4,5,7])}" fill="{c}" opacity="{r.uniform(.4,1):.2f}"/>' for _ in range(n))
def rain(n,seed,c="#BFD3F2"):
    r=random.Random(seed); o=''
    for _ in range(n):
        x,y=r.randint(0,W),r.randint(300,H-500); o+=f'<line x1="{x}" y1="{y}" x2="{x-14}" y2="{y+52}" stroke="{c}" stroke-width="5" stroke-linecap="round" opacity=".55"/>'
    return o
def title(lines,y,size=118,c="#FFF6E3"):
    return ''.join(f'<text x="{W/2}" y="{y+i*size*1.12}" text-anchor="middle" font-family="{FONT}" font-weight="bold" font-size="{size}" fill="{c}">{t}</text>' for i,t in enumerate(lines))
def hill(y,a,c,ph=0): 
    p=' '.join(f'L{x},{y+a*math.sin(x/260+ph):.0f}' for x in range(0,W+20,20)); return f'<path d="M0,{H} {p} L{W},{H} Z" fill="{c}"/>'
def tree(x,y,s,c,t="#4A2F27"): return f'<g transform="translate({x},{y}) scale({s})"><rect x="-14" y="0" width="28" height="120" fill="{t}"/><path d="M0,-260 L110,20 L-110,20 Z" fill="{c}"/><path d="M0,-340 L85,-110 L-85,-110 Z" fill="{c}"/></g>'
def cloud(x,y,s,c): return f'<g transform="translate({x},{y}) scale({s})" fill="{c}"><circle cx="0" cy="0" r="90"/><circle cx="110" cy="-40" r="120"/><circle cx="240" cy="0" r="95"/><rect x="0" y="0" width="240" height="94"/></g>'
def bolt(x,y,s): return f'<path transform="translate({x},{y}) scale({s})" d="M60,0 L-20,170 L40,170 L-10,330 L130,120 L62,120 L120,0 Z" fill="#FFD76A"/>'
def fox(x,y,s): return f'''<g transform="translate({x},{y}) scale({s})">
<g transform="translate(0,-48)"><path d="M150,150 C330,160 380,20 300,-60 C400,60 330,260 140,240 Z" fill="#E2702E"/><path d="M300,-60 C320,-30 330,0 322,30 C300,10 290,-20 300,-60Z" fill="#FFF3E0"/>
<ellipse cx="60" cy="170" rx="130" ry="105" fill="#E2702E"/><ellipse cx="10" cy="195" rx="62" ry="72" fill="#FFF3E0"/><rect x="-30" y="235" width="34" height="50" rx="14" fill="#5A2A1B"/><rect x="100" y="235" width="34" height="50" rx="14" fill="#5A2A1B"/></g>
<path d="M-150,-110 L-120,-240 L-40,-150 Z M70,-110 L50,-240 L-30,-150Z" fill="#E2702E"/><path d="M-128,-140 L-113,-205 L-72,-155Z M50,-140 L40,-205 L0,-155Z" fill="#5A2A1B"/>
<path d="M-160,-100 C-140,-190 60,-190 80,-100 C80,-20 0,60 -40,70 C-80,60 -160,-20 -160,-100Z" fill="#E2702E"/><path d="M-160,-90 C-110,-60 -70,-20 -40,70 C-90,60 -160,-20 -160,-90Z M80,-90 C30,-60 -10,-20 -40,70 C10,60 80,-20 80,-90Z" fill="#FFF3E0"/>
<circle cx="-85" cy="-75" r="13" fill="#2A1A14"/><circle cx="5" cy="-75" r="13" fill="#2A1A14"/><ellipse cx="-40" cy="58" rx="18" ry="13" fill="#2A1A14"/></g>'''
def house(x,y,s,wall="#C98A5A",roof="#7A3B34"): return f'''<g transform="translate({x},{y}) scale({s})"><rect x="-130" y="-40" width="260" height="220" fill="{wall}"/><path d="M-170,-40 L0,-190 L170,-40Z" fill="{roof}"/><rect x="-35" y="60" width="70" height="120" rx="8" fill="#5B3527"/><circle cx="20" cy="122" r="6" fill="#FFD76A"/><rect x="55" y="0" width="52" height="52" fill="#FFE29A"/><rect x="-107" y="0" width="52" height="52" fill="#FFE29A"/></g>'''
def boat(x,y,s,c="#D9534A"): return f'''<g transform="translate({x},{y}) scale({s})"><path d="M-190,0 L190,0 L130,95 L-130,95Z" fill="{c}"/><rect x="-6" y="-280" width="12" height="280" fill="#6B4635"/><path d="M14,-270 L160,-30 L14,-30Z" fill="#FFF3DC"/><path d="M-14,-230 L-130,-30 L-14,-30Z" fill="#F4C97B"/></g>'''
def light(x,y,s): return f'''<g transform="translate({x},{y}) scale({s})"><path d="M0,-470 L-900,-640 L-900,-300Z" fill="#FFE9A8" opacity=".28"/><path d="M-70,0 L-45,-430 L45,-430 L70,0Z" fill="#FFF3E6"/><path d="M-62,-130 L-54,-250 L54,-250 L62,-130Z" fill="#D9534A"/><rect x="-55" y="-500" width="110" height="70" fill="#FFDD80"/><path d="M-70,-500 L0,-570 L70,-500Z" fill="#8E2F2B"/></g>'''
def waves(y,c): 
    p=f'M0,{y} '+' '.join(f'q31,-36 62,0 t62,0' for _ in range(11)); return f'<path d="{p} L{W+200},{H} L0,{H}Z" fill="{c}"/>'
def rooster(x,y,s): return f'''<g transform="translate({x},{y}) scale({s})"><path d="M120,0 C260,-40 270,-220 200,-280 C190,-180 150,-140 90,-120Z" fill="#2F6B62"/><path d="M130,20 C300,20 330,-130 290,-190 C260,-100 200,-80 110,-70Z" fill="#D9534A"/><ellipse cx="40" cy="0" rx="150" ry="115" fill="#F7E9CF"/><path d="M-110,-20 C-120,-160 -90,-230 -40,-240 C20,-240 40,-160 60,-60Z" fill="#F7E9CF"/><path d="M-85,-225 C-90,-290 -60,-290 -50,-250 C-45,-300 -10,-300 -10,-250 C5,-285 30,-270 15,-225Z" fill="#D9534A"/><path d="M-100,-190 L-165,-165 L-98,-150Z" fill="#F2A33A"/><circle cx="-60" cy="-185" r="11" fill="#2A1A14"/><path d="M-92,-148 C-110,-110 -80,-95 -70,-140Z" fill="#D9534A"/><path d="M10,110 L10,175 M80,110 L80,175" stroke="#F2A33A" stroke-width="14" stroke-linecap="round"/></g>'''
def owl(x,y,s): return f'''<g transform="translate({x},{y}) scale({s})"><path d="M-120,-120 L-105,-200 L-40,-150 L40,-150 L105,-200 L120,-120Z" fill="#7B5AA6"/><ellipse cx="0" cy="0" rx="140" ry="175" fill="#7B5AA6"/><ellipse cx="0" cy="50" rx="90" ry="110" fill="#E9D9F5"/><circle cx="-55" cy="-70" r="50" fill="#FFF6E3"/><circle cx="55" cy="-70" r="50" fill="#FFF6E3"/><circle cx="-48" cy="-66" r="22" fill="#241A36"/><circle cx="48" cy="-66" r="22" fill="#241A36"/><path d="M0,-45 L-18,-15 L18,-15Z" fill="#F2A33A"/></g>'''
def train(x,y,s): 
    w=lambda a,b,r=44:f'<circle cx="{a}" cy="{b}" r="{r}" fill="#23304F"/><circle cx="{a}" cy="{b}" r="{r*.45}" fill="#F2B45A"/>'
    return f'''<g transform="translate({x},{y}) scale({s})"><g fill="#F4EFE4" opacity=".8"><circle cx="-250" cy="-330" r="46"/><circle cx="-190" cy="-400" r="60"/><circle cx="-90" cy="-450" r="74"/></g><rect x="-275" y="-260" width="56" height="110" fill="#23304F"/><rect x="-340" y="-150" width="330" height="170" rx="60" fill="#C6483F"/><rect x="-60" y="-260" width="200" height="280" rx="14" fill="#A7372F"/><rect x="-20" y="-215" width="120" height="100" rx="10" fill="#FFE29A"/><rect x="180" y="-170" width="330" height="190" rx="18" fill="#2F6B62"/><rect x="215" y="-130" width="75" height="75" rx="8" fill="#FFE29A"/><rect x="310" y="-130" width="75" height="75" rx="8" fill="#FFE29A"/><rect x="405" y="-130" width="75" height="75" rx="8" fill="#FFE29A"/><rect x="140" y="-10" width="44" height="14" fill="#23304F"/>{w(-270,30)}{w(-160,30)}{w(40,20,56)}{w(250,30)}{w(440,30)}</g>'''
def svg(name,body,bg):
    s=f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}"><defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{bg[0]}"/><stop offset="1" stop-color="{bg[1]}"/></linearGradient></defs><rect width="{W}" height="{H}" fill="url(#g)"/>{body}</svg>'
    subprocess.run(['rsvg-convert','-o',f'art/{LANG}/{name}.png'],input=s.encode(),check=True)
def page(name,lines,pic,bg=("#FFFBF1","#FFF6E3"),y=1130):
    t=''.join(f'<text x="110" y="{y+i*76}" font-family="{FONT}" font-size="50" fill="#2A2418">{l}</text>' for i,l in enumerate(lines)); svg(name,pic+t,bg)
clip=lambda b,c1,c2:f'<g><clipPath id="c"><rect x="70" y="70" width="{W-140}" height="950" rx="40"/></clipPath><g clip-path="url(#c)"><rect width="{W}" height="1100" fill="{c1}"/>{b}</g></g>'
for LANG in sys.argv[1:] or BOOKS:
    BOOK=BOOKS[LANG]; FONT=BOOK['font']; os.makedirs(f'art/{LANG}',exist_ok=True)
    svg('fox-cover',cloud(170,820,1.5,"#4B5C8F")+cloud(760,730,1.3,"#5E70A6")+bolt(560,860,1.15)+rain(90,3)+hill(1330,40,"#2C5148")+tree(170,1340,1.2,"#1F4039")+tree(1080,1330,1.35,"#1F4039")+hill(1480,30,"#3B6B57",1)+fox(620,1330,1.15)+title(BOOK['fox'],260),("#26305E","#50639B"))
    page('fox-1',BOOK['fox-1'],clip(cloud(150,300,1.2,"#4B5C8F")+cloud(720,250,1.1,"#5E70A6")+bolt(560,330,.9)+rain(80,5)+f'<g transform="translate(0,-620)">{hill(1460,30,"#3B6B57")}</g>'+tree(180,800,1,"#1F4039")+fox(700,780,.8),"#3A4880",""))
    page('fox-2',BOOK['fox-2'],clip(rain(60,8)+f'<rect y="860" width="{W}" height="240" fill="#3B6B57"/>'+house(760,700,2.1)+fox(330,800,.8),"#2F3B70",""))
    page('fox-3',BOOK['fox-3'],clip(stars(50,4,700)+'<circle cx="930" cy="280" r="110" fill="#FFE9A8"/>'+f'<rect y="860" width="{W}" height="240" fill="#2C5148"/>'+house(420,720,1.8),"#1D2550",""))
    svg('harbor-cover',stars(70,9,800)+'<circle cx="260" cy="760" r="100" fill="#FFE9A8"/>'+light(990,1330,1.25)+'<ellipse cx="1010" cy="1340" rx="260" ry="70" fill="#2B3A55"/>'+waves(1330,"#2F6E8E")+boat(430,1370,1.3)+waves(1480,"#245772")+title(BOOK['harbor'],290),("#14224A","#3A6A93"))
    page('harbor-1',BOOK['harbor-1'],clip(stars(40,2,500)+f'<g transform="translate(0,-520)">{waves(1330,"#2F6E8E")}</g>'+boat(560,820,1.1),"#1D3261",""))
    svg('farm-cover','<circle cx="940" cy="800" r="150" fill="#FFD76A"/>'+hill(1150,40,"#8DB45A")+house(290,1180,1.7,"#C8463C","#6E2A26")+hill(1340,30,"#6E9A45",1.4)+rooster(730,1370,1.35)+title(BOOK['farm'],310,140,"#4A2A1A"),("#F9C98A","#FCE9C4"))
    page('farm-1',BOOK['farm-1'],clip('<circle cx="960" cy="250" r="110" fill="#FFD76A"/>'+f'<rect y="800" width="{W}" height="300" fill="#8DB45A"/>'+rooster(600,800,1.2),"#FBD9A4",""))
    svg('owl-cover',stars(90,11,1100)+'<circle cx="980" cy="760" r="90" fill="#FFF0C2"/>'+hill(1280,50,"#2A2450")+train(600,1430,1.12)+f'<rect y="1500" width="{W}" height="14" fill="#8C7A64"/><rect y="1514" width="{W}" height="240" fill="#1B1738"/>'+owl(690,1010,.75)+title(BOOK['owl'],300),("#1A1440","#4A3A80"))
    page('owl-1',BOOK['owl-1'],clip(stars(50,6,600)+train(620,860,1),"#2A2458",""))
    # Chinese and Japanese are written without spaces between lines.
    joined=('' if LANG in ('zh-Hans','zh-Hant','ja') else ' ').join(BOOK['fox-1']+BOOK['fox-2']+BOOK['fox-3'])
    def label(key,count=None):
        entry=CATALOG[key].get('localizations',{}).get(LANG)
        if entry is None: return key
        if 'variations' in entry: entry=entry['variations']['plural']['other']
        return entry['stringUnit']['value']
    json.dump({'story':re.sub('[“”„«»「」]','',joined),'labels':{k:label(k) for k in ['%lld pages ready','Back','Start reading','Stop reading','The end.','Settings']}},
        open(f'art/{LANG}/story.json','w',encoding='utf-8'),ensure_ascii=False,indent=1)
    print(LANG)
