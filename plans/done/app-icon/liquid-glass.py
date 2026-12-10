# LogicFlow app icon, Liquid Glass (Icon Composer). One serial line runs across the icon;
# a loupe right of center shows it bright and decoded ("DE AD"). Canvas 1024, full bleed.
import json, os, subprocess
CX,CY,R=616,462,206            # lens center and visible radius
RING=38                        # ring width (R .. R+RING)
HW=68; HEND=R+RING+150         # handle width and far end (distance from lens center, 45°)
CELL=37; YHI,YLO=378,548       # bit cell and signal levels
MONO='font-family="Menlo" font-weight="700"'
def svg(body): return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>'
def frame(b): return [0]+[(b>>i)&1 for i in range(8)]+[1]           # UART 8N1, LSB first
# stream: idle, 0xDE, 0xAD framed so DE is centered in the lens, more traffic around it
bits=[1,1]+frame(0x4C)+[1]+frame(0x46)+frame(0xDE)+frame(0xAD)+[1]+frame(0x21)+[1,1,1]
de_start=2+10+1+10                       # index of DE's start bit
x0=CX-(de_start+5)*CELL                  # center of DE frame on the lens center
def path(bits):
    pts=[(x0-200,YHI)];cur=1;t=x0
    for b in bits:
        if b!=cur: pts+=[(t,YHI if cur else YLO),(t,YHI if b else YLO)]; cur=b
        t+=CELL
    pts.append((t+400,YHI if cur else YLO))
    return "M"+" L".join(f"{a:.1f},{b:.1f}" for a,b in pts)
D=path(bits)
os.makedirs("LogicFlow.icon/Assets",exist_ok=True); A="LogicFlow.icon/Assets/"
# dim line across the whole icon
open(A+"traffic.svg","w").write(svg(f'<path d="{D}" fill="none" stroke="#7FF0CF" stroke-opacity="0.45" stroke-width="20" stroke-linejoin="round"/>'))
# bright line, only inside the lens (clipped, rasterized so the clip is exact)
open("signal-src.svg","w").write(svg(f'<defs><clipPath id="c"><circle cx="{CX}" cy="{CY}" r="{R}"/></clipPath></defs>'
    f'<g clip-path="url(#c)"><path d="{D}" fill="none" stroke="#8FFFE0" stroke-width="22" stroke-linejoin="round"/></g>'))
subprocess.run(["rsvg-convert","-w","1024","-h","1024","signal-src.svg","-o",A+"signal.png"],check=True)
# decoded label, fully inside the lens
bw,bh,by=290,80,CY+118
x1,x2=CX-bw/2,CX+bw/2; p=bh/2.4
d=f"M{x1},{by} L{x1+p},{by-bh/2} L{x2-p},{by-bh/2} L{x2},{by} L{x2-p},{by+bh/2} L{x1+p},{by+bh/2} Z"
open("bytes-text.svg","w").write(svg(f'<path d="{d}" fill="#6655E0"/><text x="{CX}" y="{by+19}" text-anchor="middle" font-size="54" {MONO} fill="#FFFFFF">DE AD</text>'))
subprocess.run(["inkscape","bytes-text.svg","--export-text-to-path","--export-plain-svg","--export-filename="+A+"bytes.svg"],check=True,capture_output=True)
# lens disc (glass)
open(A+"lens.svg","w").write(svg(f'<circle cx="{CX}" cy="{CY}" r="{R}" fill="#06151B"/>'))
# ring + handle; the handle starts inside the ring band with a square end, never inside the glass
h=HW/2; d0=R+RING*0.5
handle=(f'<path d="M{d0},{-h} L{HEND-h},{-h} A{h},{h} 0 0 1 {HEND-h},{h} L{d0},{h} Z" '
        f'transform="translate({CX} {CY}) rotate(45)" fill="#E8EEF4"/>')
open(A+"loupe.svg","w").write(svg(f'<circle cx="{CX}" cy="{CY}" r="{R+RING/2}" fill="none" stroke="#E8EEF4" stroke-width="{RING}"/>'+handle))
icon={
 "fill":{"linear-gradient":["extended-srgb:0.13333,0.18824,0.22745,1.00000","extended-srgb:0.04314,0.06667,0.08627,1.00000"]},
 "groups":[
  {"name":"Loupe","layers":[{"name":"loupe","image-name":"loupe.svg","glass":True}],
   "lighting":"combined","specular":True,"shadow":{"kind":"neutral","opacity":0.5},"translucency":{"enabled":True,"value":0.15}},
  {"name":"Decode","layers":[{"name":"bytes","image-name":"bytes.svg","glass":False},{"name":"signal","image-name":"signal.png","glass":False}],
   "specular":False,"shadow":{"kind":"layer-color","opacity":0.4}},
  {"name":"Lens","layers":[{"name":"lens","image-name":"lens.svg","glass":True}],
   "lighting":"combined","specular":True,"shadow":{"kind":"neutral","opacity":0.35},"translucency":{"enabled":True,"value":0.35}},
  {"name":"Traffic","layers":[{"name":"traffic","image-name":"traffic.svg","glass":False}],
   "specular":False,"shadow":{"kind":"none","opacity":0}}
 ],
 "supported-platforms":{"squares":"shared"}
}
json.dump(icon,open("LogicFlow.icon/icon.json","w"),indent=2)
