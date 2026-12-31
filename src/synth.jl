"""
Synthetic four-voice music with vibrato and noise, for testing. `truetime(u)`
maps recording time to true time, so any speed error can be applied exactly.
"""
function synth_music(secs, truetime; rate=11025, vibrato=0.0, snr=40, seed=1)
    rng = Xoshiro(seed); N = round(Int, secs * rate); x = zeros(N); g = [truetime((i - 1) / rate) for i in 1:N]
    for _ in 1:4
        t0 = 0.0
        while t0 < g[end]
            dur = 0.25 + rand(rng); f = 110 * 2^(rand(rng, 0:36) / 12)
            vr = 5 + rand(rng); vd = vibrato * rand(rng); p0 = 2π * rand(rng)
            for i in searchsortedfirst(g, t0):N
                t = g[i] - t0; t > dur && break
                env = min(1, t / 0.01) * exp(-2t) * min(1, (dur - t) / 0.02)
                b = 2π * f * (t - vd / (2π * vr) * cos(2π * vr * t)) + p0
                s1, c1 = sincos(b); s, c = s1, c1
                for h in 1:6; x[i] += env / h * s; s, c = s * c1 + c * s1, c * c1 - s * s1; end
            end
            t0 += dur
        end
    end
    x .+= sqrt(sum(abs2, x) / N) * 10^(-snr / 20) .* randn(rng, N)
    x ./ (1.2 * maximum(abs, x))
end
"True time for a constant sinusoidal wow: depth `d`, phase `ph`, platter `rpm`."
sine_wow(d, ph, rpm) = (W = 2π * rpm / 60; u -> u + d / W * (sin(W * u + ph) - sin(ph)))
