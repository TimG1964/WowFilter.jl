# Audio container, WAV reading/writing, and the self-checking load/save paths.

"Integer PCM audio: one Int32 vector per channel, `bits` significant bits."
struct Audio
    ch::Vector{Vector{Int32}}
    rate::Int
    bits::Int
    tags::Dict{String,String}
    meta::Vector{Tuple{Int,Vector{UInt8}}}    # FLAC tag and picture blocks, verbatim
end
Audio(ch, rate, bits, tags) = Audio(ch, rate, bits, tags, Tuple{Int,Vector{UInt8}}[])
Base.length(a::Audio) = length(a.ch[1])

"A suspected hardware fault was seen. Never hidden: warns now, and kept in `FAULTS`."
const FAULTS = String[]
const _LOCK = ReentrantLock()
function fault!(stage)
    msg = string(Dates.format(now(), "yyyy-mm-dd HH:MM:SS"), "  ", stage)
    lock(() -> push!(FAULTS, msg), _LOCK)
    @warn "Suspected memory fault: $msg"
end
# Tests replace this to corrupt data on purpose.
const _INJECT = Ref{Any}(nothing)
_inject(stage, data) = _INJECT[] === nothing ? nothing : _INJECT[](stage, data)

"Interleaved little-endian PCM bytes for samples `r`."
function pcm_bytes(ch::Vector{Vector{Int32}}, bits::Int, r=eachindex(ch[1]))
    B = (bits + 7) ÷ 8; out = Vector{UInt8}(undef, length(r) * length(ch) * B); i = 0
    @inbounds for n in r, c in eachindex(ch)
        v = ch[c][n]
        for k in 0:B-1; i += 1; out[i] = (v >> (8k)) % UInt8; end
    end
    out
end
function audio_md5(a::Audio)
    ctx = MD5.MD5_CTX()
    for s in 1:1_000_000:length(a)
        MD5.update!(ctx, pcm_bytes(a.ch, a.bits, s:min(s + 999_999, length(a))))
    end
    bytes2hex(MD5.digest!(ctx))
end

_le(r, p, n) = sum(Int(r[p+k]) << (8k) for k in 0:n-1)

# Tags from a WAV: the ID3 chunk holds everything, LIST/INFO just the basics.
const _INFO = (("INAM", "TITLE"), ("IART", "ARTIST"), ("IPRD", "ALBUM"), ("ICRD", "DATE"), ("ITRK", "TRACKNUMBER"))
function wav_tags(r)
    tags = Dict{String,String}(); meta = Tuple{Int,Vector{UInt8}}[]; p = 13
    while p + 7 <= length(r)
        id = r[p:p+3]; len = _le(r, p + 4, 4); q = p + 8; stop = min(q + len - 1, length(r))
        if id == b"LIST" && len >= 4 && q + 3 <= stop && r[q:q+3] == b"INFO"
            i = q + 4
            while i + 7 <= stop
                n = _le(r, i + 4, 4); v = r[i+8:min(i + 7 + n, stop)]; k = findfirst(==(0x00), v)
                k === nothing || (v = v[1:k-1])
                for (a, b) in _INFO; codeunits(a) == r[i:i+3] && (tags[b] = isvalid(String, v) ? String(v) : String(Char.(v))); end
                i += 8 + n + isodd(n)
            end
        end
        id in (b"id3 ", b"ID3 ") && (meta = id3_read(r[q:stop]))
        p = q + len + isodd(len)
    end
    foreach(((k, v),) -> tags[k] = v, comments(meta))      # the full set wins
    tags, meta
end

function decode_wav(r::Vector{UInt8})
    length(r) > 44 && r[1:4] == b"RIFF" && r[9:12] == b"WAVE" || error("not a WAV file")
    p = 13; fmt = nch = rate = bits = 0
    while p + 7 <= length(r)
        id = String(r[p:p+3]); len = _le(r, p + 4, 4); q = p + 8
        if id == "fmt "
            fmt = _le(r, q, 2); nch = _le(r, q + 2, 2); rate = _le(r, q + 4, 4); bits = _le(r, q + 14, 2)
            fmt == 0xfffe && (fmt = _le(r, q + 24, 2))
        elseif id == "data"
            nch > 0 || error("WAV: no format chunk")
            len = min(len, length(r) - q + 1); B = bits ÷ 8; n = len ÷ (B * nch)
            ch = [Vector{Int32}(undef, n) for _ in 1:nch]
            if fmt == 1 && bits in (16, 24, 32)
                sh = 32 - bits
                @inbounds for i in 1:n, c in 1:nch
                    o = q + ((i - 1) * nch + c - 1) * B; v = UInt32(0)
                    for k in 0:B-1; v |= UInt32(r[o+k]) << (8k); end
                    ch[c][i] = reinterpret(Int32, v << sh) >> sh
                end
                return Audio(ch, rate, bits, wav_tags(r)...)
            elseif fmt == 3 && bits == 32
                x = reinterpret(Float32, r[q:q+4n*nch-1])
                m = maximum(abs, x; init=0f0); m <= 1 || error("WAV: float samples exceed full scale ($m)")
                for i in 1:n, c in 1:nch
                    ch[c][i] = clamp(round(Int, Float64(x[(i-1)*nch+c]) * 2^23), -2^23, 2^23 - 1)
                end
                return Audio(ch, rate, 24, wav_tags(r)...)
            end
            error("WAV: unsupported format (code $fmt, $bits bit)")
        end
        p = q + len + isodd(len)
    end
    error("WAV: no audio data")
end

"""
Read a FLAC or WAV and prove it was read correctly. FLAC is checked against its
own MD5; without one, the file is read twice and compared. Returns (audio, md5).
"""
function load_audio(path; tries=3)
    for k in 1:tries
        try
            raw = read(path)
            if raw[1:min(4, end)] == b"fLaC"
                a, want = decode_flac(raw)
            else
                a, want = decode_wav(raw), ""
            end
            _inject(:decode, a.ch[1])
            got = audio_md5(a)
            if want == ""
                r2 = read(path); want = audio_md5(r2[1:4] == b"fLaC" ? decode_flac(r2)[1] : decode_wav(r2))
            end
            got == want && return a, got
            fault!("reading $(basename(path)): checksum mismatch, attempt $k")
        catch e
            (e isa InterruptException || k == tries) && rethrow()
            fault!("reading $(basename(path)): $(sprint(showerror, e)), attempt $k")
        end
    end
    error("$path failed its checksum $tries times. The file may be damaged; nothing was written.")
end

const CRCBLOCK = 1 << 16
# Julia 1.10 needs a plain byte array here.
_crc(v) = crc32c(collect(reinterpret(UInt8, v)))
block_crcs(ch) = [_crc(c[s:min(s + CRCBLOCK - 1, end)]) for c in ch for s in 1:CRCBLOCK:length(c)]

function wav_bytes(a::Audio)
    pcm = pcm_bytes(a.ch, a.bits); B = a.bits ÷ 8; nch = length(a.ch)
    info = IOBuffer()
    for (id, key) in _INFO
        haskey(a.tags, key) || continue
        s = codeunits(a.tags[key] * "\0"); write(info, id, htol(UInt32(length(s))), s)
        isodd(length(s)) && write(info, 0x00)
    end
    inf = take!(info); pad = isodd(length(pcm))
    id3 = id3_write(a); isodd(length(id3)) && push!(id3, 0x00)
    size = 4 + 24 + 8 + length(pcm) + pad + (isempty(id3) ? 0 : 8 + length(id3)) + (isempty(inf) ? 0 : 12 + length(inf))
    size < 2^32 || error("output too large for a WAV file")
    io = IOBuffer(; sizehint=size + 8)
    u4(x) = write(io, htol(UInt32(x))); u2(x) = write(io, htol(UInt16(x)))
    write(io, "RIFF"); u4(size); write(io, "WAVEfmt "); u4(16); u2(1); u2(nch); u4(a.rate)
    u4(a.rate * nch * B); u2(nch * B); u2(a.bits)
    if !isempty(inf); write(io, "LIST"); u4(4 + length(inf)); write(io, "INFO", inf); end
    write(io, "data"); u4(length(pcm)); write(io, pcm); pad && write(io, 0x00)
    if !isempty(id3); write(io, "id3 "); u4(length(id3)); write(io, id3); end
    take!(io)
end

is_flac_name(path) = lowercase(splitext(path)[2]) == ".flac"
function _reads_back(bytes, crcs)
    bytes[1:4] == b"fLaC" || return block_crcs(decode_wav(bytes).ch) == crcs
    a, md = decode_flac(bytes); block_crcs(a.ch) == crcs && audio_md5(a) == md
end

"""
Write a WAV or FLAC (by extension) through a temporary file, read it back, and compare with `crcs`
(computed when the samples were verified) before giving it its final name.
Returns the file's SHA-256.
"""
function save_audio(path, a::Audio, crcs=block_crcs(a.ch); overwrite=false, tries=3)
    ispath(path) && !overwrite && error("$path already exists (use overwrite=true)")
    tmp = path * ".part"; encode = is_flac_name(path) ? flac_bytes : wav_bytes
    for k in 1:tries
        write(tmp, encode(a)); _inject(:file, tmp)
        back = read(tmp)
        good = try; _reads_back(back, crcs); catch; false; end
        if good
            sha = bytes2hex(sha256(back)); mv(tmp, path; force=overwrite); return sha
        end
        fault!("writing $(basename(path)): read-back differs, attempt $k")
        block_crcs(a.ch) == crcs || (rm(tmp); error("the corrected audio in memory was corrupted; run again"))
    end
    rm(tmp); error("could not write a verified copy of $path")
end
