# Pure-Julia lossless FLAC encoder: 4096-sample blocks, fixed and LPC predictors,
# partitioned Rice coding, left/right or mid/side stereo.

const FLACBLOCK = 4096
const LPC_ORDER = 10
const LPC_PREC = 14

mutable struct BitWriter
    out::Vector{UInt8}
    acc::UInt64
    n::Int              # bits waiting in acc (always < 8 between calls)
end
BitWriter() = BitWriter(UInt8[], 0, 0)
@inline function _put(w::BitWriter, v::Integer, n::Int)      # n <= 48
    w.acc = (w.acc << n) | ((v % UInt64) & ((UInt64(1) << n) - 1)); w.n += n
    while w.n >= 8; w.n -= 8; push!(w.out, (w.acc >> w.n) % UInt8); end
end
@inline function _put_unary(w::BitWriter, q::Int)
    while q >= 32; _put(w, 0, 32); q -= 32; end
    _put(w, 1, q + 1)
end
_align(w::BitWriter) = w.n > 0 && _put(w, 0, 8 - w.n)

function _crc_table(T, poly)
    top = one(T) << (8sizeof(T) - 1)
    map(0:255) do i
        c = T(i) << (8sizeof(T) - 8)
        for _ in 1:8; c = c & top != 0 ? xor(c << 1, poly) : c << 1; end
        c
    end
end
const _CRC8 = _crc_table(UInt8, 0x07)
const _CRC16 = _crc_table(UInt16, 0x8005)
_crc8(b) = foldl((c, x) -> _CRC8[xor(c, x)+1], b; init=0x00)
_crc16(b) = foldl((c, x) -> xor(c << 8, _CRC16[xor((c >> 8) % UInt8, x)+1]), b; init=0x0000)

struct SubframePlan
    kind::Symbol                 # :constant, :verbatim, :fixed or :lpc
    coef::Vector{Int}
    shift::Int
    res::Vector{Int}             # residual, zigzag-coded; entries 1:order unused
    porder::Int
    params::Vector{Int}
    bits::Int                    # estimated size
end

# Best Rice partitioning of zigzag residual `z` after `o` warm-up samples.
function _rice(z, o)
    n = length(z); pmax = 0
    while pmax < 6 && n % (2 << pmax) == 0 && n >> (pmax + 1) > o; pmax += 1; end
    P = 1 << pmax; len = n >> pmax; sums = zeros(Int, P)
    @inbounds for p in 1:P, i in max((p - 1) * len, o)+1:p*len; sums[p] += z[i]; end
    best = typemax(Int); bp = 0; bk = Int[]
    for po in pmax:-1:0
        m = n >> po; ks = Vector{Int}(undef, length(sums)); bits = 0
        for (p, s) in enumerate(sums)
            c = m - (p == 1 ? o : 0); k = 0
            while k < 30 && s >> k > c; k += 1; end
            f(q) = c * (q + 1) + s >> q
            k > 0 && f(k - 1) < f(k) && (k -= 1)
            ks[p] = k; bits += f(k) + 5
        end
        bits < best && (best = bits; bp = po; bk = ks)
        po > 0 && (sums = [sums[2i-1] + sums[2i] for i in 1:length(sums)÷2])
    end
    best, bp, bk
end

function _zigzag_residual(s, c, shift)
    o = length(c); z = zeros(Int, length(s)); ok = true
    @inbounds for i in o+1:length(s)
        a = 0
        for j in 1:o; a += c[j] * s[i-j]; end
        r = s[i] - (a >> shift); ok &= abs(r) < 1 << 30
        z[i] = xor(r << 1, r >> 63)
    end
    z, ok
end

function _lpc(s, win)
    n = length(s); x = s .* win; R = zeros(LPC_ORDER + 1)
    @inbounds for l in 0:LPC_ORDER
        v = 0.0
        @simd for i in l+1:n; v += x[i] * x[i-l]; end
        R[l+1] = v
    end
    R[1] > 0 || return nothing
    R[1] *= 1 + 1e-10; a = zeros(LPC_ORDER); e = R[1]
    for i in 1:LPC_ORDER              # Levinson-Durbin
        k = R[i+1]; for j in 1:i-1; k -= a[j] * R[i-j+1]; end
        k /= e; b = copy(a); a[i] = k
        for j in 1:i-1; a[j] = b[j] - k * b[i-j]; end
        e *= 1 - k^2; e > 0 || return nothing
    end
    m = maximum(abs, a); (isfinite(m) && m > 0) || return nothing
    sh = clamp(LPC_PREC - 2 - exponent(m), 0, 15); lim = 1 << (LPC_PREC - 1); q = zeros(Int, LPC_ORDER); err = 0.0
    for j in 1:LPC_ORDER
        v = a[j] * 2.0^sh + err; q[j] = clamp(round(Int, v), -lim, lim - 1); err = v - q[j]
    end
    q, sh
end

function _plan(s::Vector{Int}, bps, win)
    n = length(s)
    all(==(s[1]), s) && return SubframePlan(:constant, Int[], 0, s, 0, Int[], bps)
    best = SubframePlan(:verbatim, Int[], 0, s, 0, Int[], n * bps)
    n <= 32 && return best
    # Cheapest fixed predictor by total absolute residual.
    d = copy(s); bo = 0; bs = typemax(Int)
    for o in 0:4
        t = 0; @inbounds for i in 5:n; t += abs(d[i]); end
        t < bs && (bs = t; bo = o)
        @inbounds for i in n:-1:o+2; d[i] -= d[i-1]; end
    end
    z, ok = _zigzag_residual(s, _FIXED[bo+1], 0)
    if ok
        b, po, ks = _rice(z, bo); b += bo * bps + 6
        b < best.bits && (best = SubframePlan(:fixed, _FIXED[bo+1], 0, z, po, ks, b))
    end
    l = _lpc(s, win)
    if l !== nothing
        z, ok = _zigzag_residual(s, l...)
        if ok
            b, po, ks = _rice(z, LPC_ORDER); b += LPC_ORDER * (bps + LPC_PREC) + 15
            b < best.bits && (best = SubframePlan(:lpc, l[1], l[2], z, po, ks, b))
        end
    end
    best
end

function _write_subframe(w, p::SubframePlan, s, bps)
    o = length(p.coef)
    ty = p.kind == :constant ? 0 : p.kind == :verbatim ? 1 : p.kind == :fixed ? 8 + o : 31 + o
    _put(w, ty << 1, 8)
    p.kind == :constant && return _put(w, s[1], bps)
    p.kind == :verbatim && return foreach(v -> _put(w, v, bps), s)
    for i in 1:o; _put(w, s[i], bps); end
    if p.kind == :lpc
        _put(w, LPC_PREC - 1, 4); _put(w, p.shift, 5); foreach(c -> _put(w, c, LPC_PREC), p.coef)
    end
    wide = any(>(14), p.params); _put(w, wide, 2); _put(w, p.porder, 4); len = length(s) >> p.porder
    for (q, k) in enumerate(p.params)
        _put(w, k, wide ? 5 : 4)
        @inbounds for i in max((q - 1) * len, o)+1:q*len
            _put_unary(w, p.res[i] >> k); _put(w, p.res[i], k)
        end
    end
end

function _put_utf8(w, v)
    v < 0x80 && return _put(w, v, 8)
    n = 2; while v >= 1 << (5n + 1); n += 1; end         # n bytes hold 5n+1 bits
    _put(w, (0xff << (8 - n)) & 0xff | (v >> (6(n - 1))), 8)
    for k in n-2:-1:0; _put(w, 0x80 | ((v >> 6k) & 0x3f), 8); end
end

function _frame(a::Audio, idx, r, win)
    ch = [Int.(view(c, r)) for c in a.ch]; bps = a.bits; n = length(r)
    length(r) == length(win) || (win = _window(n))
    code = length(ch) - 1; plans = [_plan(c, bps, win) for c in ch]; depth = fill(bps, length(ch))
    if length(ch) == 2
        M = (ch[1] .+ ch[2]) .>> 1; S = ch[1] .- ch[2]; pm = _plan(M, bps, win); ps = _plan(S, bps + 1, win)
        L, R = plans; cost = [L.bits + R.bits, L.bits + ps.bits, ps.bits + R.bits, pm.bits + ps.bits]
        k = argmin(cost)
        if k > 1
            code = 6 + k             # 8 left/side, 9 side/right, 10 mid/side
            ch, plans, depth = k == 2 ? ([ch[1], S], [L, ps], [bps, bps + 1]) :
                               k == 3 ? ([S, ch[2]], [ps, R], [bps + 1, bps]) : ([M, S], [pm, ps], [bps, bps + 1])
        end
    end
    w = BitWriter(); rc = get(Dict(88200 => 1, 176400 => 2, 192000 => 3, 48000 => 10, 44100 => 9, 96000 => 11), a.rate, 0)
    _put(w, 0xfff8, 16); _put(w, n == FLACBLOCK ? 12 : 7, 4); _put(w, rc, 4); _put(w, code, 4); _put(w, bps == 16 ? 4 : 6, 3); _put(w, 0, 1)
    _put_utf8(w, idx); n == FLACBLOCK || _put(w, n - 1, 16); _put(w, _crc8(w.out), 8)
    for k in eachindex(ch); _write_subframe(w, plans[k], ch[k], depth[k]); end
    _align(w); _put(w, _crc16(w.out), 16)
    w.out
end
_window(n) = [0.5 - 0.5cospi(2(i - 0.5) / n) for i in 1:n]

_le32(x) = collect(reinterpret(UInt8, [htol(UInt32(x))]))
# Keep every original tag as it was; only the "written by" string changes.
function _own_vendor(b)
    n = _le(b, 1, 4); [_le32(12); codeunits("WowFilter.jl"); b[5+n:end]]
end

"Encode 16- or 24-bit audio as FLAC, keeping any tags and pictures it carries."
function flac_bytes(a::Audio)
    a.bits in (16, 24) || error("FLAC output must be 16 or 24 bit")
    1 <= length(a.ch) <= 8 && 0 < length(a) < 2^36 || error("FLAC: unsupported channel count or length")
    0 < a.rate < 2^20 || error("FLAC: unsupported sample rate")
    starts = 1:FLACBLOCK:length(a); frames = Vector{Vector{UInt8}}(undef, length(starts)); win = _window(FLACBLOCK)
    Threads.@threads for i in eachindex(starts)
        frames[i] = _frame(a, i - 1, starts[i]:min(starts[i] + FLACBLOCK - 1, length(a)), win)
    end
    w = BitWriter(); _put(w, FLACBLOCK, 16); _put(w, FLACBLOCK, 16)
    lo, hi = extrema(length, frames); _put(w, lo, 24); _put(w, hi, 24)
    _put(w, a.rate, 20); _put(w, length(a.ch) - 1, 3); _put(w, a.bits - 1, 5); _put(w, length(a), 36)
    append!(w.out, hex2bytes(audio_md5(a)))
    meta = [(t, t == 4 ? _own_vendor(b) : b) for (t, b) in a.meta]
    any(m -> m[1] == 4, meta) || push!(meta, (4, comment_block(sort!(collect(a.tags)))))
    out = Vector{UInt8}(codeunits("fLaC")); blocks = [(0, w.out); meta]
    for (i, (t, b)) in enumerate(blocks)
        push!(out, UInt8(t) | (i == length(blocks) ? 0x80 : 0x00), (length(b) >> 16) % UInt8, (length(b) >> 8) % UInt8, length(b) % UInt8)
        append!(out, b)
    end
    sizehint!(out, length(out) + sum(length, frames)); foreach(f -> append!(out, f), frames)
    out
end
