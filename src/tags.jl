# Tags travel as FLAC metadata blocks: (4, comments) and (6, picture). WAV files
# carry the same information in an ID3v2.4 chunk.

const Meta = Vector{Tuple{Int,Vector{UInt8}}}
_be32(x) = collect(reinterpret(UInt8, [hton(UInt32(x))]))
_rbe(b, i, n) = foldl((v, k) -> v << 8 | Int(b[i+k]), 0:n-1; init=0)
_text(b) = isvalid(String, b) ? String(b) : String(Char.(b))

"All text tags as (NAME => value) pairs, repeats included, from FLAC metadata."
function comments(meta)
    out = Pair{String,String}[]; i = findfirst(m -> m[1] == 4, meta); i === nothing && return out
    b = meta[i][2]; p = 4 + _le(b, 1, 4); n = _le(b, p + 1, 4); p += 4
    for _ in 1:n
        l = _le(b, p + 1, 4); kv = split(_text(b[p+5:p+4+l]), '='; limit=2); p += 4 + l
        length(kv) == 2 && push!(out, uppercase(kv[1]) => String(kv[2]))
    end
    out
end
function comment_block(tags)
    b = [_le32(12); codeunits("WowFilter.jl"); _le32(length(tags))]
    for (k, v) in tags; s = codeunits(k * "=" * v); append!(b, _le32(length(s)), s); end
    b
end

const _ID3 = ("TITLE" => "TIT2", "ARTIST" => "TPE1", "ALBUM" => "TALB", "ALBUMARTIST" => "TPE2", "DATE" => "TDRC",
    "GENRE" => "TCON", "COMPOSER" => "TCOM", "TRACKNUMBER" => "TRCK", "DISCNUMBER" => "TPOS")
_sync(n) = UInt8[(n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f]
_unsync(b, i) = foldl((v, k) -> v << 7 | Int(b[i+k] & 0x7f), 0:3; init=0)

# Every length inside the block must fit it.
function _good_picture(b)
    p = 5
    for fixed in (0, 0, 16)
        p += fixed; length(b) >= p + 3 || return false
        p += 4 + _rbe(b, p, 4)
    end
    p == length(b) + 1
end

"ID3v2.4 bytes holding every tag and picture of `a`; empty if it has none."
function id3_write(a)
    tags = any(m -> m[1] == 4, a.meta) ? comments(a.meta) : sort!([k => v for (k, v) in a.tags])
    pics = [b for (t, b) in a.meta if t == 6]
    isempty(tags) && isempty(pics) && return UInt8[]
    body = UInt8[]; frame(id, d) = append!(body, codeunits(id), _sync(length(d)), (0x00, 0x00), d)
    for k in unique(first.(tags))
        v = join([v for (q, v) in tags if q == k], "\0"); i = findfirst(p -> p[1] == k, _ID3)
        i === nothing ? frame("TXXX", [0x03; codeunits(k * "\0" * v)]) : frame(_ID3[i][2], [0x03; codeunits(v)])
    end
    for b in pics
        _good_picture(b) || (@warn "skipped a damaged cover picture"; continue)
        l = _rbe(b, 5, 4); mime = b[9:8+l]; p = 9 + l; d = _rbe(b, p, 4); desc = b[p+4:p+3+d]; p += 4 + d + 16
        n = _rbe(b, p, 4); frame("APIC", [0x03; mime; 0x00; b[4]; desc; 0x00; b[p+4:p+3+n]])
    end
    [codeunits("ID3"); 0x04; 0x00; 0x00; _sync(length(body)); body]
end

function _id3_string(enc, b)
    if enc in (0x01, 0x02)
        big = enc == 0x02; length(b) >= 2 && b[1:2] == [0xfe, 0xff] && (big = true)
        u = [big ? UInt16(b[i]) << 8 | b[i+1] : UInt16(b[i+1]) << 8 | b[i] for i in 1:2:length(b)-1]
        return replace(transcode(String, u), "\ufeff" => "")
    end
    enc == 0x03 ? _text(b) : String(Char.(b))
end
function _id3_split(enc, b)              # up to and after the first terminator
    w = enc in (0x01, 0x02) ? 2 : 1
    for i in 1:w:length(b)-w+1; all(iszero, b[i:i+w-1]) && return b[1:i-1], b[i+w:end]; end
    b, UInt8[]
end

"Read an ID3v2.3 or 2.4 block into FLAC metadata form. Damaged tags are ignored."
function id3_read(b)
    out = Meta(); (length(b) > 20 && b[1:3] == b"ID3" && b[4] in (0x03, 0x04) && b[6] & 0x80 == 0) || return out
    tags = Pair{String,String}[]; stop = min(10 + _unsync(b, 7), length(b)); p = 11
    try
        b[6] & 0x40 != 0 && (p += b[4] == 0x04 ? _unsync(b, 11) : 4 + _rbe(b, 11, 4))
        while p + 10 <= stop && b[p] != 0x00
            id = String(b[p:p+3]); n = b[4] == 0x04 ? _unsync(b, p + 4) : _rbe(b, p + 4, 4)
            d = b[p+10:min(p + 9 + n, stop)]; p += 10 + n; isempty(d) && continue; enc = d[1]
            if id == "APIC"
                mime, r = _id3_split(0x00, d[2:end]); desc, img = _id3_split(enc, r[2:end]); ds = codeunits(_id3_string(enc, desc))
                push!(out, (6, [_be32(r[1]); _be32(length(mime)); mime; _be32(length(ds)); ds; zeros(UInt8, 16); _be32(length(img)); img]))
            elseif id[1] == 'T'
                k = id; v = d[2:end]
                if id == "TXXX"; kb, v = _id3_split(enc, v); k = uppercase(_id3_string(enc, kb))
                else i = findfirst(q -> q[2] == id || (id == "TYER" && q[1] == "DATE"), _ID3); i === nothing || (k = _ID3[i][1]); end
                foreach(q -> push!(tags, k => String(q)), split(rstrip(_id3_string(enc, v), '\0'), '\0'))
            end
        end
    catch
        return Meta()
    end
    isempty(tags) || pushfirst!(out, (4, comment_block(tags)))
    out
end

"Tags for one file holding a whole side: what all its tracks share, and the cover."
function shared_tags(s, label)
    all_ = [isempty(comments(m)) ? collect(t) : comments(m) for (t, m) in zip(s.tags, s.metas)]
    per = r"^(TITLE|TRACK.*|REPLAYGAIN_TRACK.*|ISRC|MUSICBRAINZ_.*TRACK.*)$"
    keep = [kv for kv in all_[1] if !occursin(per, kv[1]) && all(t -> kv in t, all_)]
    album = something(findfirst(kv -> kv[1] == "ALBUM", keep), 0)
    title = album > 0 && label != "" ? keep[album][2] * ", " * label : label
    title == "" || pushfirst!(keep, "TITLE" => title)
    pics = [m for m in s.metas[1] if m[1] == 6]
    meta = isempty(keep) ? Meta(pics) : Meta([(4, comment_block(keep)); pics])
    Dict{String,String}(keep), meta
end
