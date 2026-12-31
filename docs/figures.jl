# Draws the figures in docs/src/images. They are kept in the repository, so this is needed only
# when the algorithm changes:   julia -t 2 --project=docs docs/figures.jl
using WowFilter, Printf
const F = WowFilter
const OUT = joinpath(@__DIR__, "src", "images")
const INK, INK2, GRID, AXIS, BLUE, ORANGE = "#191919", "#666666", "#e7e7e7", "#c2c2c2", "#257de0", "#f47230"

text(x, y, s; anchor="start", fill=INK2, size=13, extra="") =
    """<text x="$x" y="$y" text-anchor="$anchor" fill="$fill" font-size="$size" $extra>$s</text>\n"""
line(x1, y1, x2, y2; stroke=GRID, width=1, extra="") =
    """<line x1="$x1" y1="$y1" x2="$x2" y2="$y2" stroke="$stroke" stroke-width="$width" $extra/>\n"""
path(xs, ys, colour) = "<path fill=\"none\" stroke=\"$colour\" stroke-width=\"2\" stroke-linejoin=\"round\" stroke-linecap=\"round\" d=\"M" *
    join((@sprintf("%.1f,%.1f", x, y) for (x, y) in zip(xs, ys)), "L") * "\"/>\n"
svg(name, w, h, title, body) = write(joinpath(OUT, name),
    """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $w $h" width="$w" height="$h" role="img" aria-label="$title" font-family="system-ui, -apple-system, 'Segoe UI', sans-serif">\n""" *
    """<rect width="$w" height="$h" rx="6" fill="#ffffff"/>\n""" * body * "</svg>\n")

# A plot area with a linear scale each way, grid lines and axis titles.
function plot_area(x0, x1, y0, y1, xt, yt, xlab, ylab; w=720, h=360, fy=string)
    L, R, T, B = 70, w - 24, 52, h - 54
    X(v) = L + (v - x0) / (x1 - x0) * (R - L); Y(v) = B - (v - y0) / (y1 - y0) * (B - T)
    s = ""
    for v in yt; s *= line(L, Y(v), R, Y(v); stroke=v == y0 ? AXIS : GRID) * text(L - 8, Y(v) + 4, fy(v); anchor="end", size=12); end
    for v in xt; s *= text(X(v), B + 20, string(v); anchor="middle", size=12); end
    s *= text((L + R) / 2, h - 12, xlab; anchor="middle") * text(L - 50, 28, ylab)
    X, Y, s
end

# 1. Geometry of an off-centre record, with the offset exaggerated.
function geometry()
    cx, cy, e, s = 190, 180, 34, ""
    for r in (138, 112, 86, 60); s *= """<circle cx="$(cx + e)" cy="$cy" r="$r" fill="none" stroke="$(r == 112 ? BLUE : AXIS)" stroke-width="$(r == 112 ? 2 : 1)"/>\n"""; end
    px, py = cx + e + 112cos(-0.95), cy + 112sin(-0.95)
    s *= line(cx, cy, cx + e, cy; stroke=ORANGE, width=3)
    s *= line(cx + e, cy, px, py; stroke=INK2) * line(cx, cy, px, py; stroke=INK2, extra="stroke-dasharray=\"6 4\"")
    for (x, y, c) in ((cx, cy, INK), (cx + e, cy, ORANGE), (px, py, BLUE)); s *= """<circle cx="$x" cy="$y" r="5" fill="$c" stroke="#ffffff" stroke-width="2"/>\n"""; end
    it = "font-style=\"italic\""
    s *= text(cx - 10, cy + 20, "O"; anchor="end", fill=INK) * text(cx + e + 9, cy + 18, "C"; fill=INK) * text(px + 10, py - 4, "P"; fill=INK)
    s *= text(cx + e / 2, cy + 22, "e"; anchor="middle", fill=INK, extra=it)
    s *= text((cx + e + px) / 2 + 9, (cy + py) / 2 + 8, "r"; fill=INK, extra=it) * text((cx + px) / 2 - 9, (cy + py) / 2, "ρ"; anchor="end", fill=INK, extra=it)
    key = ("O: centre of rotation (the spindle)", "C: centre of the groove spiral", "P: stylus", "e: offset between the two centres", "r: radius of the groove, about C", "ρ: distance of the stylus from O")
    for (i, t) in enumerate(key); s *= text(410, 82 + 28i, t; fill=INK, size=14); end
    svg("geometry.svg", 720, 360, "An off-centre record: the platter turns about O, but the groove is a circle about C, a distance e away", s)
end

const RATE = 11025.0
music(d) = F.synth_music(180, F.sine_wow(d, 0.7, 33.5); vibrato=0.01, snr=30, seed=2)

# 2. Depth found at each trial platter rate, with wow and without.
function rate_figure()
    rs = collect(20:0.05:96)
    a = 100 .* F.rate_scan(F.find_links(music(0.003), RATE), rs); b = 100 .* F.rate_scan(F.find_links(music(0.0), RATE), rs)
    X, Y, s = plot_area(20, 96, 0, 0.32, 20:10:90, 0:0.1:0.3, "Trial platter rate (rpm)", "Depth found (% of speed)")
    k = argmax(a)
    s *= path(X.(rs), Y.(b), ORANGE) * path(X.(rs), Y.(a), BLUE)
    s *= text(X(rs[k]) + 12, Y(a[k]) + 6, @sprintf("%.2f%% at %.1f rpm", a[k], rs[k]); fill=INK)
    for (i, (c, t)) in enumerate(((BLUE, "0.3% wow at 33.5 rpm"), (ORANGE, "no wow"))); y = 66 + 22i; s *= line(500, y, 524, y; stroke=c, width=2) * text(532, y + 4, t; fill=INK); end
    svg("rate-scan.svg", 720, 360, "Depth found at each trial rate in synthetic music: a sharp peak at 33.5 rpm when wow is present, and only a low background when it is not", s)
    @printf("scan: peak %.3f%% at %.2f rpm; without wow at most %.3f%%\n", a[k], rs[k], maximum(b))
end

# 3. Measured changes in pitch against platter angle, with the fitted curve.
function regression_figure()
    W = 2π * 33.5 / 60; l = F.find_links(music(0.01), RATE); b, _, _ = F._solve(F._design(l, W, 0.0, 1.0, 0), l.y)
    ang = rad2deg.(mod2pi.(W .* l.t1)); n = 0
    X, Y, s = plot_area(0, 360, -1.5, 1.5, 0:60:360, -1.5:0.5:1.5, "Platter angle at the start of the measurement (degrees)", "Change in pitch over 0.14 s (%)"; fy=v -> @sprintf("%.1f", v))
    for i in 1:max(1, length(l.y) ÷ 1500):length(l.y)
        abs(100l.y[i]) < 1.5 || continue
        n += 1; s *= @sprintf("<circle cx=\"%.1f\" cy=\"%.1f\" r=\"1.6\" fill=\"%s\" fill-opacity=\"0.45\"/>\n", X(ang[i]), Y(100l.y[i]), INK2)
    end
    th = 0:2:360; t = deg2rad.(th) ./ W; D = F._design(F.Links(zero(t), t, t .+ (l.t2[1] - l.t1[1])), W, 0.0, 1.0, 0)
    s *= path(X.(th), Y.(100 .* (D * b)), BLUE) * line(450, 24, 474, 24; stroke=BLUE, width=2) * text(482, 28, "robust fit"; fill=INK)
    s *= """<circle cx="580" cy="24" r="3" fill="$INK2"/>\n""" * text(590, 28, "one steady tone"; fill=INK)
    svg("regression.svg", 720, 360, "Change in pitch of each tracked tone against platter angle in synthetic music with 1% wow, and the sinusoid fitted to it", s)
    @printf("fit: depth %.3f%% from %d links, %d drawn\n", 100hypot(b...), length(l.y), n)
end

geometry(); rate_figure(); regression_figure()
