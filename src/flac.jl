# Pure-Julia FLAC decoder. Correctness is proved per file by the MD5 of the
# original audio, which every normal FLAC file carries in its header.

mutable struct BitReader
    data::Vector{UInt8}
    pos::Int            # in bits
end

@inline function _peek(b::BitReader)
    i = (b.pos >> 3) + 1
    i + 7 <= length(b.data) || error("FLAC: unexpected end of file")
    GC.@preserve b ntoh(unsafe_load(Ptr{UInt64}(pointer(b.data, i)))) << (b.pos & 7)
end
@inline function _bits(b::BitReader, n::Int)
    n == 0 && return 0
    v = Int(_peek(b) >> (64 - n)); b.pos += n; v
end
@inline function _signed(b::BitReader, n::Int)
    n == 0 && return 0
    v = _bits(b, n); (v >> (n - 1)) & 1 == 1 ? v - (1 << n) : v
end
@inline function _unary(b::BitReader)
    c = 0
    while true
        z = leading_zeros(_peek(b))
        z < 57 && (b.pos += z + 1; return c + z)
        b.pos += 57; c += 57
    end
end

# Where the FLAC data starts, after any ID3v2 tags that other programs put first; `nothing` if not FLAC.
function _flac_start(io)
    at = 0
    while true
        seek(io, at); h = read(io, 10)
        length(h) >= 4 && h[1:4] == b"fLaC" && return at
        length(h) == 10 && h[1:3] == b"ID3" || return nothing
        at += 10 + _unsync(h, 7) + (h[6] & 0x10 != 0 ? 10 : 0)
    end
end
_is_flac(raw::Vector{UInt8}) = _flac_start(IOBuffer(raw)) !== nothing

const _FIXED = [Int[], [1], [2, -1], [3, -3, 1], [4, -6, 4, -1]]

function _residual!(b, s, bs, ord)
    m = _bits(b, 2); m < 2 || error("FLAC: bad residual coding")
    pb = m == 0 ? 4 : 5; po = _bits(b, 4); i = ord + 1
    for q in 0:(1 << po)-1
        cnt = (bs >> po) - (q == 0 ? ord : 0)
        (cnt >= 0 && i + cnt - 1 <= bs) || error("FLAC: bad partition")
        k = _bits(b, pb)
        if k == (1 << pb) - 1
            w = _bits(b, 5)
            for _ in 1:cnt; s[i] = _signed(b, w); i += 1; end
        else
            for _ in 1:cnt
                u = _unary(b); v = (u << k) | _bits(b, k)
                s[i] = xor(v >> 1, -(v & 1)); i += 1
            end
        end
    end
end

function _subframe(b, bs, bps)
    _bits(b, 1); ty = _bits(b, 6)
    wasted = _bits(b, 1) == 1 ? _unary(b) + 1 : 0
    bps -= wasted; s = zeros(Int, bs)
    if ty == 0
        fill!(s, _signed(b, bps))
    elseif ty == 1
        for i in 1:bs; s[i] = _signed(b, bps); end
    elseif 8 <= ty <= 12 || ty >= 32
        lpc = ty >= 32; o = lpc ? ty - 31 : ty - 8
        o <= bs || error("FLAC: bad predictor order")
        for i in 1:o; s[i] = _signed(b, bps); end
        shift = 0; c = _FIXED[1]
        if lpc
            prec = _bits(b, 4) + 1; shift = _signed(b, 5)
            c = Int[_signed(b, prec) for _ in 1:o]
        else
            c = _FIXED[o+1]
        end
        _residual!(b, s, bs, o)
        _predict!(s, c, shift)
    else
        error("FLAC: unknown subframe type $ty")
    end
    wasted > 0 ? s .<< wasted : s
end
function _predict!(s, c, shift)
    o = length(c)
    @inbounds for i in o+1:length(s)
        a = 0
        for j in 1:o; a += c[j] * s[i-j]; end
        s[i] += a >> shift
    end
end

# Decode the frame at the reader's position, leaving it at the next frame.
function _frame_samples(b, nch, bps)
    _bits(b, 14) == 0x3ffe || error("FLAC: lost sync")
    _bits(b, 2); bc = _bits(b, 4); rc = _bits(b, 4); ca = _bits(b, 4); _bits(b, 4)
    z = leading_ones(UInt8(_bits(b, 8))); z > 1 && (b.pos += 8(z - 1))
    bs = bc == 1 ? 192 : 2 <= bc <= 5 ? 576 << (bc - 2) : bc == 6 ? _bits(b, 8) + 1 :
         bc == 7 ? _bits(b, 16) + 1 : bc >= 8 ? 256 << (bc - 8) : error("FLAC: bad block size")
    rc == 12 ? _bits(b, 8) : rc in (13, 14) ? _bits(b, 16) : 0
    _bits(b, 8)
    side = ca == 8 || ca == 10 ? 2 : ca == 9 ? 1 : 0
    f = [_subframe(b, bs, bps + (c == side)) for c in 1:nch]
    if ca == 8
        f[2] .= f[1] .- f[2]
    elseif ca == 9
        f[1] .+= f[2]
    elseif ca == 10
        m = (f[1] .<< 1) .| (f[2] .& 1); s = f[2]
        f = [(m .+ s) .>> 1, (m .- s) .>> 1]
    end
    b.pos = ((b.pos + 7) >> 3) << 3; b.pos += 16
    f
end

"Decode FLAC bytes. Returns (audio, stored MD5 as hex; empty if the encoder left it blank)."
function decode_flac(raw::Vector{UInt8})
    at = _flac_start(IOBuffer(raw)); at === nothing && error("not a FLAC file")
    at > 0 && (raw = raw[at+1:end]); n = length(raw)
    n > 42 || error("not a FLAC file")
    b = BitReader(vcat(raw, zeros(UInt8, 16)), 32)
    rate = nch = bps = total = 0; md = ""; tags = Dict{String,String}()
    meta = Tuple{Int,Vector{UInt8}}[]
    while true
        last = _bits(b, 1); ty = _bits(b, 7); len = _bits(b, 24); st = b.pos
        if ty == 0
            b.pos += 80; rate = _bits(b, 20); nch = _bits(b, 3) + 1; bps = _bits(b, 5) + 1
            total = (_bits(b, 4) << 32) | _bits(b, 32)
            d = b.data[(b.pos>>3)+1:(b.pos>>3)+16]
            md = all(iszero, d) ? "" : bytes2hex(d)
        elseif ty == 4
            le(p) = Int(raw[p+1]) | Int(raw[p+2]) << 8 | Int(raw[p+3]) << 16 | Int(raw[p+4]) << 24
            p = st >> 3; p += 4 + le(p); cnt = le(p); p += 4
            for _ in 1:cnt
                l = le(p); kv = split(String(raw[p+5:p+4+l]), '='; limit=2); p += 4 + l
                length(kv) == 2 && (tags[uppercase(kv[1])] = kv[2])
            end
        end
        ty in (4, 6) && push!(meta, (ty, b.data[(st>>3)+1:(st>>3)+len]))
        b.pos = st + 8len
        last == 1 && break
    end
    total == 0 && n > 128 && raw[n-127:n-125] == b"TAG" && (n -= 128)     # an ID3v1 tag after the audio
    ch = [Int32[] for _ in 1:nch]; foreach(c -> sizehint!(c, total), ch)
    while (b.pos >> 3) < n - 8 && (total == 0 || length(ch[1]) < total)
        f = _frame_samples(b, nch, bps)
        for c in 1:nch; append!(ch[c], f[c] .% Int32); end
    end
    total == 0 || length(ch[1]) == total || error("FLAC: decoded length is wrong")
    Audio(ch, rate, bps, tags, meta), md
end
