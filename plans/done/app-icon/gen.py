HEAD='''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
<filter id="shadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000" flood-opacity="0.35"/></filter>
<filter id="glow" x="-10%" y="-10%" width="120%" height="120%"><feGaussianBlur stdDeviation="7" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
<clipPath id="tile"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
<linearGradient id="gloss" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.13"/><stop offset="0.45" stop-color="#fff" stop-opacity="0"/></linearGradient>
{defs}
</defs>
<g filter="url(#shadow)"><rect x="100" y="100" width="824" height="824" rx="185" fill="{bg}"/></g>
<g clip-path="url(#tile)">
{body}
<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#gloss)"/>
</g>
<rect x="100.5" y="100.5" width="823" height="823" rx="184.5" fill="none" stroke="#fff" stroke-opacity="0.16" stroke-width="2"/>
</svg>'''
MONO="font-family=\"SF Mono, Menlo, monospace\" font-weight=\"700\""

def trace(levels, x0, yhi, ylo):
    """levels: list of (t_start, level) with t in px; last entry is end."""
    pts=[]
    for i,(t,l) in enumerate(levels[:-1]):
        y = yhi if l else ylo
        if pts and pts[-1][1]!=y: pts.append((t,y if False else pts[-1][1])); pts.append((t,y))
        elif not pts: pts.append((t,y))
        nt=levels[i+1][0]
        pts.append((nt,y))
    d="M"+" L".join(f"{a:.1f},{b:.1f}" for a,b in pts)
    return d

def levels_from_bits(x0, cell, bits, idle_before=1, idle_after=1, lead=0, tail=0):
    ev=[(x0-lead, idle_before)]
    t=x0
    for b in bits:
        ev.append((t,b)); t+=cell
    ev.append((t, idle_after)); ev.append((t+tail, idle_after))
    # merge equal consecutive
    out=[ev[0]]
    for e in ev[1:]:
        if e[1]!=out[-1][1] or e is ev[-1]: out.append(e)
    return out

def path(d, color, w, glow=False, extra=""):
    g=' filter="url(#glow)"' if glow else ''
    return f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}" stroke-linejoin="round" stroke-linecap="round"{g} {extra}/>'

def bubble(x1,x2,yc,h,fill,stroke,text,tcol,fs):
    p=h/2.6
    d=f"M{x1},{yc} L{x1+p},{yc-h/2} L{x2-p},{yc-h/2} L{x2},{yc} L{x2-p},{yc+h/2} L{x1+p},{yc+h/2} Z"
    return (f'<path d="{d}" fill="{fill}" stroke="{stroke}" stroke-width="5" stroke-linejoin="round"/>'
            f'<text x="{(x1+x2)/2}" y="{yc+fs*0.36}" text-anchor="middle" font-size="{fs}" {MONO} fill="{tcol}">{text}</text>')

def i2c(x0, cell, byte, scl_hi, scl_lo, sda_hi, sda_lo):
    """Start condition, 8 data bits MSB first, ACK, stop. Returns (scl_d, sda_d, byte_span)."""
    bits=[(byte>>(7-i))&1 for i in range(8)]+[0]  # + ACK low
    q=cell/4
    scl=[(x0-cell,1),(x0+q*2,0)]
    sda=[(x0-cell,1),(x0,0)]          # start: SDA falls while SCL high
    t=x0+q*2
    for i,b in enumerate(bits):
        sda.append((t+q*0.5,b))        # change while SCL low
        scl.append((t+q*2,1)); scl.append((t+q*4,0))
        t+=cell
    # stop: SDA low, SCL rises, then SDA rises
    sda.append((t+q*0.5,0)); scl.append((t+q*2,1)); sda.append((t+q*3,1))
    end=t+cell*0.9
    scl.append((end,1)); sda.append((end,1))
    def clean(ev):
        out=[ev[0]]
        for e in ev[1:-1]:
            if e[1]!=out[-1][1]: out.append(e)
        out.append(ev[-1]); return out
    return trace(clean(scl),0,scl_hi,scl_lo), trace(clean(sda),0,sda_hi,sda_lo), (x0+q*2, x0+q*2+cell*8)

icons={}
# 1 — I2C frame on dark tile, decoded address bubble (0x3C) — the app's decoder lane
defs='<linearGradient id="bg1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2a2f37"/><stop offset="1" stop-color="#121418"/></linearGradient>'
body='<g stroke="#fff" stroke-opacity="0.045" stroke-width="2">'+"".join(f'<line x1="{x}" y1="100" x2="{x}" y2="924"/>' for x in range(170,924,64))+'</g>'
scl,sda,span=i2c(205,64,0x3C<<1,330,420,520,610)
body+=f'<text x="150" y="388" font-size="34" {MONO} fill="#7ff0cf" fill-opacity="0.55">SCL</text>' if False else ''
body+=path(scl,"#7ff0cf",17,True)+path(sda,"#5fd6f0",17,True)
body+=bubble(span[0]+4,span[1]-4,725,96,"#5b4fc4","#b4a9ff","0x3C","#fff",58)
body+=f'<line x1="{span[0]+4}" y1="660" x2="{span[0]+4}" y2="790" stroke="#b4a9ff" stroke-opacity="0.0"/>'
icons["1-i2c"]=(defs,"url(#bg1)",body)

# 2 — UART byte 'A' with bit cells, decoded 'A' on blue gradient
defs='<linearGradient id="bg2" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2f7bff"/><stop offset="1" stop-color="#6a35e8"/></linearGradient>'
cell=62; x0=200
bits=[0]+[(0x41>>i)&1 for i in range(8)]+[1]   # start, LSB-first data, stop
ev=levels_from_bits(x0,cell,bits,lead=90,tail=40)
d=trace(ev,0,420,560)
body=''.join(f'<line x1="{x0+i*cell}" y1="380" x2="{x0+i*cell}" y2="600" stroke="#fff" stroke-opacity="0.22" stroke-width="3" stroke-dasharray="8 10"/>' for i in range(11))
body+=path(d,"#000",30,extra='stroke-opacity="0.18" transform="translate(0,10)"')+path(d,"#ffffff",30)
lbl=["S"]+[str(b) for b in bits[1:9]]+["P"]
body+=''.join(f'<text x="{x0+i*cell+cell/2}" y="350" text-anchor="middle" font-size="34" {MONO} fill="#fff" fill-opacity="{0.55 if l in "SP" else 0.9}">{l}</text>' for i,l in enumerate(lbl))
body+=bubble(x0+cell, x0+cell*9, 700, 120, "#ffffff", "#ffffff", "'A' 0x41", "#4a3fd6", 60)
icons["2-uart"]=(defs,"url(#bg2)",body)

# 3 — SPI: CS, CLK, MOSI with decoded bytes, on amber; "probe" feel
defs='<linearGradient id="bg3" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffbf55"/><stop offset="1" stop-color="#ee7a1c"/></linearGradient><linearGradient id="scr3" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#22252b"/><stop offset="1" stop-color="#15171b"/></linearGradient>'
body='<rect x="160" y="190" width="704" height="644" rx="64" fill="url(#scr3)"/>'
xs=230; cellw=68; n=8
cs=[(xs-50,1),(xs-20,0),(xs+cellw*n+20,1),(xs+cellw*n+60,1)]
clk=[(xs-50,0)]
for i in range(n):
    clk+= [(xs+i*cellw+cellw/2,1),(xs+i*cellw+cellw,0)]
clk.append((xs+cellw*n+60,0))
mosi_bits=[(0xA5>>(7-i))&1 for i in range(8)]
mosi=levels_from_bits(xs,cellw,mosi_bits,idle_before=0,idle_after=0,lead=50,tail=60)
body+=path(trace(cs,0,270,320),"#ff6b8b",13)
body+=path(trace(clk,0,380,450),"#ffc061",13)
body+=path(trace(mosi,0,510,580),"#7ff0cf",13)
for i,(lab,y) in enumerate([("CS",305),("CLK",425),("MOSI",555)]):
    pass
body+=bubble(xs,xs+cellw*n,690,104,"#2d6f62","#7ff0cf","0xA5","#e9fff9",60)
icons["3-spi"]=(defs,"url(#bg3)",body)

# 4 — Loupe over an unknown signal revealing the hex — reverse engineering
defs='<linearGradient id="bg4" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1f2a33"/><stop offset="1" stop-color="#0d1318"/></linearGradient><clipPath id="lens"><circle cx="600" cy="470" r="190"/></clipPath><radialGradient id="glass" cx="0.35" cy="0.3" r="0.8"><stop offset="0" stop-color="#fff" stop-opacity="0.18"/><stop offset="1" stop-color="#fff" stop-opacity="0.02"/></radialGradient>'
ub=[1,0,1,1,0,0,1,0,1,0,0,1,1,1,0,1,0,0,1,1,0,1,0,1]
ev=levels_from_bits(150,30,ub,idle_before=1,idle_after=1,lead=60,tail=60)
d=trace(ev,0,400,540)
body=path(d,"#7ff0cf",12,extra='stroke-opacity="0.35"')
body+='<g clip-path="url(#lens)"><rect x="380" y="250" width="440" height="440" fill="#0b1a1f"/>'
body+=path(trace(levels_from_bits(150,30,ub,lead=60,tail=60),0,400,540),"#7ff0cf",16,True)
body+=bubble(455,745,565,80,"#5b4fc4","#b4a9ff","DE AD","#fff",48)
body+='</g><circle cx="600" cy="470" r="190" fill="url(#glass)" stroke="#e8edf3" stroke-width="30"/>'
body+='<line x1="738" y1="608" x2="850" y2="720" stroke="#e8edf3" stroke-width="56" stroke-linecap="round"/><line x1="790" y1="660" x2="850" y2="720" stroke="#9aa4b1" stroke-width="56" stroke-linecap="round"/>'
icons["4-loupe"]=(defs,"url(#bg4)",body)

# 5 — Signal → bytes: UART trace flows into a hex row, on mint
defs='<linearGradient id="bg5" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1fd1a5"/><stop offset="1" stop-color="#087f82"/></linearGradient>'
bits=[0]+[(0x4C>>i)&1 for i in range(8)]+[1]
ev=levels_from_bits(190,56,bits,lead=50,tail=0)
d=trace(ev,0,300,420)
body=path(d,"#000",26,extra='stroke-opacity="0.18" transform="translate(0,10)"')+path(d,"#fff",26)
cells=["4C","6F","67","69","63"]
for i,c in enumerate(cells):
    x=190+i*132
    op=1.0-i*0.17
    body+=f'<rect x="{x}" y="560" width="116" height="116" rx="26" fill="#fff" fill-opacity="{op:.2f}"/><text x="{x+58}" y="{560+58+19}" text-anchor="middle" font-size="54" {MONO} fill="#087f82">{c}</text>'
body+=f'<path d="M 470 470 L 470 520 M 450 500 L 470 525 L 490 500" stroke="#fff" stroke-width="12" fill="none" stroke-linecap="round" stroke-linejoin="round"/>'
body+=f'<text x="190" y="780" font-size="44" {MONO} fill="#fff" fill-opacity="0.85">"Logic"</text>'
icons["5-bytes"]=(defs,"url(#bg5)",body)

for k,(df,bg,b) in icons.items():
    open(f"{k}.svg","w").write(HEAD.format(defs=df,bg=bg,body=b))
