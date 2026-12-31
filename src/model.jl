"""
Speed of the groove under the stylus, relative to its average:

    v(u) = 1 + Re( z(u) * exp(i*W*u) ),   z(u) = sum(c[k+1] * s^k),  s = (u - mid)/half

`u` is time in the recording (seconds), `W` the platter rate (rad/s). |z| is the
wow depth and arg(z) its phase; both change slowly as the groove radius shrinks.
"""
struct WowModel
    W::Float64
    mid::Float64
    half::Float64
    c::Vector{ComplexF64}
    g::Vector{ComplexF64}     # same form, for the integral of the wow
    D0::Float64
    stretch::Float64          # 1, or measured/nominal rpm when correcting speed too
end
function WowModel(W, mid, half, c; stretch=1.0)
    g = Vector{ComplexF64}(undef, length(c))
    for k in length(c):-1:1       # exact integral of polynomial * exp(iWu)
        g[k] = (c[k] - (k < length(c) ? k / half * g[k+1] : 0)) / (im * W)
    end
    m = WowModel(W, mid, half, collect(ComplexF64, c), g, 0.0, stretch)
    WowModel(W, mid, half, m.c, g, _osc(g, m, 0.0), stretch)
end
@inline function _poly(c, m::WowModel, u)
    s = (u - m.mid) / m.half; z = c[end]
    @inbounds for k in length(c)-1:-1:1; z = muladd(z, s, c[k]); end
    z
end
@inline _osc(c, m::WowModel, u) = real(_poly(c, m, u) * cis(m.W * u))

rpm(m::WowModel) = m.W * 60 / 2π
depth(m::WowModel, u) = abs(_poly(m.c, m, u))
phase(m::WowModel, u) = angle(_poly(m.c, m, u))
speed(m::WowModel, u) = 1 + _osc(m.c, m, u)
"Corrected (true) time for recording time `u`."
@inline true_time(m::WowModel, u) = m.stretch * (u + _osc(m.g, m, u) - m.D0)
"Recording time at which the corrected time is `t` (Newton; converges in 2-3 steps)."
@inline function record_time(m::WowModel, t)
    t0 = t / m.stretch + m.D0; u = t0 - _osc(m.g, m, t0)
    for _ in 1:3; u -= (u + _osc(m.g, m, u) - t0) / speed(m, u); end
    u
end
