# Band-limited interpolation at arbitrary, slowly varying positions.
# 128-tap Kaiser-windowed sinc, tabulated at 4096 sub-sample phases and linearly
# interpolated between them. At whole-sample positions it is exactly the identity.

const TAPS = 128
const PHASES = 4096
const BETA = 12.5

function _i0(x)
    s = t = 1.0; k = 0
    while t > 1e-17s; k += 1; t *= (x / 2k)^2; s += t; end
    s
end
function sinc_table()
    H = TAPS ÷ 2; T = Matrix{Float64}(undef, TAPS, PHASES + 1); d = _i0(BETA)
    for p in 0:PHASES, k in 1:TAPS
        q = (k - H) - p / PHASES; w = 1 - (q / H)^2
        T[k, p+1] = w <= 0 ? 0.0 : (q == 0 ? 1.0 : sinpi(q) / (π * q)) * _i0(BETA * sqrt(w)) / d
    end
    T
end

"Value of `x` at 0-based fractional sample position `pos` (silence outside the ends)."
@inline function interp(x::AbstractVector, T::Matrix{Float64}, pos::Float64)
    i = floor(Int, pos); f = (pos - i) * PHASES; p = min(floor(Int, f), PHASES - 1); f -= p
    H = TAPS ÷ 2; o = i + 1 - H; N = length(x); v = 0.0; a = p * TAPS; b = a + TAPS
    if o >= 0 && o + TAPS <= N
        @inbounds @simd for k in 1:TAPS
            h = T[a+k] + f * (T[b+k] - T[a+k]); v += h * Float64(x[o+k])
        end
    else
        @inbounds for k in max(1, 1 - o):min(TAPS, N - o)
            h = T[a+k] + f * (T[b+k] - T[a+k]); v += h * Float64(x[o+k])
        end
    end
    v
end

"Correct a Float64 signal (used on the low-rate analysis copy)."
function correct(x::Vector{Float64}, rate, m::WowModel, T=sinc_table())
    y = Vector{Float64}(undef, floor(Int, true_time(m, length(x) / rate) * rate))
    Threads.@threads for n in eachindex(y)
        y[n] = interp(x, T, record_time(m, (n - 1) / rate) * rate)
    end
    y
end

# One block of output samples (0-based range r); returns clipped-sample count.
function _block!(buf, ch, rate, m, T, r, scale, top, dither)
    rng = Xoshiro(first(r)); clipped = 0
    for (j, n) in enumerate(r)
        pos = record_time(m, n / rate) * rate
        for c in eachindex(ch)
            v = interp(ch[c], T, pos) * scale
            dither && (v += rand(rng) - rand(rng))
            q = round(Int, v); k = clamp(q, -top, top - 1); clipped += k != q
            @inbounds buf[j, c] = k
        end
    end
    clipped
end

"""
Corrected samples for output range `r` (0-based) of audio `a`, at `bits` bits.
Every block is computed twice, with separately built tables, and must agree
exactly. Returns (channels, block CRCs, clipped samples).
"""
function correct_range(a::Audio, m::WowModel, r::UnitRange{Int}; bits=24, tables=(sinc_table(), sinc_table()))
    nch = length(a.ch); scale = 2.0^(bits - a.bits); top = 1 << (bits - 1)
    # Undithered output is right when no bits are lost, or at 24 bits, where
    # rounding error is already far below any record's noise.
    dither = bits < a.bits || (bits == 16 && !all(iszero, m.c))
    out = [Vector{Int32}(undef, length(r)) for _ in 1:nch]
    starts = 1:CRCBLOCK:length(r); crcs = Matrix{UInt32}(undef, length(starts), nch)
    clipped = Threads.Atomic{Int}(0)
    Threads.@threads for b in eachindex(starts)
        s = starts[b]:min(starts[b] + CRCBLOCK - 1, length(r)); rr = (first(r) + first(s) - 1):(first(r) + last(s) - 1)
        A = Matrix{Int32}(undef, length(s), nch); B = similar(A); ok = false
        for k in 1:4
            n = _block!(A, a.ch, a.rate, m, tables[1], rr, scale, top, dither)
            _inject(:block, A)
            _block!(B, a.ch, a.rate, m, tables[2], rr, scale, top, dither)
            if A == B; Threads.atomic_add!(clipped, n); ok = true; break; end
            fault!("resampling at $(round(first(rr)/a.rate, digits=1)) s: two calculations differ, attempt $k")
        end
        ok || error("resampling will not repeat reliably; nothing was written for this track")
        for c in 1:nch
            out[c][s] = view(A, :, c)
            crcs[b, c] = _crc(B[:, c])
        end
    end
    out, vec(crcs), clipped[]
end
