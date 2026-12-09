RED, GREEN, INK = "#c0392b", "#3f8f4e", "#1d1d1b"
STATES = [("100%", 100, None), ("72%", 72, None), ("40%", 40, None), ("14% · low", 14, None),
          ("5% · low", 5, None), ("Charging 63%", 63, "chg"), ("Charged", 100, "full"), ("Unknown", None, None)]
n = [0]
def batt(level, mode, style, scale=2, ink=INK, paper="#fff", night=False):
    n[0] += 1; cid = f"c{n[0]}"
    W, H = 40, 18
    fx, fy, fw, fh = 3.3, 3.3, 29.4, 11.4
    if level is None: fill_w, col = 0, None
    else:
        fill_w = max(1.6, fw * level / 100)
        col = GREEN if mode in ("chg", "full") else (RED if level < 15 else ink)
        if style == "tint" and col == ink: col = "#c9d8c2" if not night else "#4d5e49"
    textc_out = ink; textc_in = paper if style != "tint" else ink
    parts = [f'<svg width="{W*scale}" height="{H*scale}" viewBox="0 0 {W} {H}">',
             f'<defs><clipPath id="{cid}"><rect x="{fx}" y="{fy}" width="{fill_w:.2f}" height="{fh}" rx="2"/></clipPath></defs>',
             f'<rect x="1" y="1" width="34" height="16" rx="4.2" fill="none" stroke="{ink}" stroke-width="1.6"/>',
             f'<rect x="36.2" y="6" width="2.6" height="6" rx="1.2" fill="{ink}"/>']
    if fill_w: parts.append(f'<rect x="{fx}" y="{fy}" width="{fill_w:.2f}" height="{fh}" rx="2" fill="{col}"/>')
    label = None
    if style in ("inside", "tint", "halo"):
        label = "?" if level is None else str(level)
    bolt_path = None
    if mode == "chg" or (mode == "full"):
        if style == "icon":
            bolt_path = "M19.6 3.2 L14.6 9.6 H18.2 L16.6 14.8 L21.6 8.4 H18 Z"
        else:
            bolt_path = "M8.9 4.2 L5.6 9.4 H8.1 L7.2 13.8 L10.5 8.6 H8 Z"
    if level is None and style == "icon":
        label = "?"
    def txt(color, clip=None, halo=False):
        x = 21.6 if bolt_path and style != "icon" else 18
        c = f' clip-path="url(#{clip})"' if clip else ""
        h = f' stroke="{paper}" stroke-width="2.4" paint-order="stroke"' if halo else ""
        return (f'<text x="{x}" y="12.9" text-anchor="middle" font-family="Helvetica Neue, Arial" font-weight="700" '
                f'font-size="{10.4 if len(label)<3 else 9.4}" letter-spacing="-0.3" fill="{color}"{c}{h}>{label}</text>')
    def bolt(color, clip=None):
        c = f' clip-path="url(#{clip})"' if clip else ""
        return f'<path d="{bolt_path}" fill="{color}" stroke="{color}" stroke-width="0.6" stroke-linejoin="round"{c}/>'
    if bolt_path:
        parts.append(bolt(textc_out)); parts.append(bolt(textc_in if fill_w else textc_out, cid))
    if label:
        if style == "halo": parts.append(txt(ink, halo=True))
        else:
            parts.append(txt(textc_out))
            if fill_w: parts.append(txt(textc_in, cid))
    parts.append("</svg>")
    return "".join(parts)

def row(style, ink=INK, paper="#fff", night=False):
    cells = "".join(f'<div class="cell"><div>{batt(l, m, style, ink=ink, paper=paper, night=night)}</div><span>{t}</span></div>' for t, l, m in STATES)
    return f'<div class="row" style="background:{paper};color:{ink}">{cells}</div>'

def bar(style, level=72, mode=None):
    return (f'<div class="bar"><span class="clock">14:32</span><div class="mid">{batt(level, mode, style, scale=1.25)}'
            f'<span class="ico">⌁</span><span class="ico">ᛒ</span></div><span class="ico">☾</span></div>')

html = f"""<!doctype html><meta charset=utf-8><title>Battery proposal</title><style>
body{{font:14px/1.45 -apple-system,Helvetica;background:#f6f4ee;color:#222;margin:32px 40px;width:1080px}}
h1{{font:600 30px Georgia;margin:0 0 4px}} h2{{font:600 20px Georgia;margin:30px 0 4px}} p{{margin:4px 0 10px;max-width:880px}}
.row{{display:flex;gap:6px;padding:14px 10px;border-radius:10px;border:1px solid #ddd}}
.cell{{flex:1;display:flex;flex-direction:column;align-items:center;gap:6px}} .cell span{{font-size:11px;opacity:.75}}
.gray{{filter:grayscale(1) contrast(1.05)}} .tag{{display:inline-block;background:#3c6252;color:#fff;border-radius:6px;padding:1px 7px;font-size:12px;margin-left:6px}}
.bars{{display:flex;gap:16px}} .bar{{flex:1;display:flex;align-items:center;justify-content:space-between;background:#fff;border:1px solid #ddd;border-radius:8px;padding:8px 14px}}
.mid{{display:flex;gap:12px;align-items:center}} .ico{{font-size:18px}} .clock{{font-weight:600}} small{{opacity:.7}}
</style>
<h1>🔋 Battery indicator: proposal</h1>
<p>The separate percentage beside the icon goes away. There are two styles, chosen in Settings. The icon is redesigned as a wider, rounded battery whose fill is continuous, so it tracks the real level, not 7 steps. The fill turns <b style="color:{RED}">red below 15%</b> and <b style="color:{GREEN}">green with a bolt while charging</b>, and stays green once full on the charger.</p>

<h2>A · Icon only</h2>
<p>A clean battery with no number. While charging, the bolt sits in the middle and switches color where the fill passes under it, so it always reads.</p>
{row("icon")}

<h2>B · Percentage inside <span class="tag">recommended</span></h2>
<p><b>Split-color number:</b> the digits are black over the empty part and white over the fill, switching exactly at the fill edge. They stay readable at every level, over black, red and green fills alike. While charging, a small bolt sits before the number.</p>
{row("inside")}

<h2>Other contrast options for B</h2>
<p><b>B2 · Soft fill:</b> the fill is a light tint of the theme color and the number is always black. It's calmer, but the level is harder to see at a glance on e-ink.</p>
{row("tint")}
<p><b>B3 · Outlined number:</b> black digits with a white outline over a solid fill. It's readable, but heavier and blurrier at the real size.</p>
{row("halo")}

<h2>Grayscale e-ink (no color)</h2>
<p>Red and green become grays, so the cues are the shapes: a nearly empty fill when low, and the bolt when charging. The split number still holds.</p>
<div class="gray">{row("icon")}<div style="height:8px"></div>{row("inside")}</div>

<h2>Night mode</h2>
<p>The screen is inverted, and red and green are pre-compensated so they still show as red and green.</p>
{row("icon", ink="#eee", paper="#151515", night=True)}<div style="height:8px"></div>{row("inside", ink="#eee", paper="#151515", night=True)}

<h2>In the top bar <small>(approximate real size)</small></h2>
<div class="bars">{bar("icon")}{bar("inside")}{bar("inside", 9)}{bar("inside", 63, "chg")}</div>
"""
open(__import__("os").path.join(__import__("os").path.dirname(__file__), "..", "battery.html"), "w").write(html)
