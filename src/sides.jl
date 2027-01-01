# Finding which tracks belong to one continuous record side.

"""
    probe(file)

Format, length, size and tags, read from the header only.
"""
function probe(path)
    open(path) do io
        size = filesize(io); at = _flac_start(io); seek(io, something(at, 0))
        id = read(io, 4); meta = Meta(); tags = Dict{String,String}()
        if id == b"fLaC"
            rate = nch = bits = n = 0; stored = false
            while true
                h = read(io, 4); len = _rbe(h, 2, 3); ty = Int(h[1] & 0x7f)
                if ty in (0, 4, 6)
                    b = read(io, len)
                    if ty == 0
                        v = _rbe(b, 11, 8); rate = (v >> 44) & 0xfffff; nch = ((v >> 41) & 7) + 1
                        bits = ((v >> 36) & 31) + 1; n = v & (1 << 36 - 1); stored = !all(iszero, b[19:34])
                    else push!(meta, (ty, b)); end
                else seek(io, position(io) + len); end
                h[1] & 0x80 != 0 && break
            end
            tags = Dict(comments(meta))
            return (; path, kind="FLAC", rate, channels=nch, bits, seconds=n / max(rate, 1), size, stored_md5=stored, tags, meta, data=position(io))
        elseif id == b"RIFF"
            read(io, 8); rate = nch = bits = 0; secs = 0.0; data = 0
            while position(io) + 8 <= size
                c = read(io, 4); len = Int(ltoh(read(io, UInt32))); at = position(io)
                if c == b"fmt "; b = read(io, len); nch = _le(b, 3, 2); rate = _le(b, 5, 4); bits = _le(b, 15, 2)
                elseif c == b"data"; secs = min(len, size - at) / max(1, nch * rate * bits ÷ 8); data = at
                elseif c == b"id3 " || c == b"ID3 "; meta = id3_read(read(io, len))
                elseif c == b"LIST"; merge!(tags, wav_tags([zeros(UInt8, 12); c; _le32(len); read(io, len)])[1]); end
                seek(io, at + len + isodd(len))
            end
            merge!(tags, Dict(comments(meta)))
            return (; path, kind="WAV", rate, channels=nch, bits, seconds=secs, size, stored_md5=false, tags, meta, data)
        end
        error("$(basename(path)) is not a FLAC or WAV file")
    end
end

const EDGE = 4096

# First and last EDGE samples of each channel, without decoding the whole file.
function _edges(p)
    whole() = (a = load_audio(p.path)[1]; ([c[1:min(EDGE, end)] for c in a.ch], [c[max(1, end - EDGE + 1):end] for c in a.ch]))
    (p.kind == "FLAC" && p.size - p.data > 1 << 20) || return whole()
    try
        a, z = open(p.path) do io
            seek(io, p.data); h = read(io, 1 << 18); seek(io, p.size - 128)
            stop = p.size - (read(io, 3) == b"TAG" ? 128 : 0)      # leave out an ID3v1 tag
            seek(io, stop - 1 << 18); h, read(io, stop - position(io))
        end
        take(b, stop) = begin
            ch = [Int32[] for _ in 1:p.channels]
            while (b.pos >> 3) < stop
                s = b.pos >> 3; f = _frame_samples(b, p.channels, p.bits)
                _crc16(view(b.data, s+1:(b.pos>>3))) == 0 || error("bad frame")
                foreach((c, x) -> append!(c, x .% Int32), ch, f)
                stop < length(b.data) - 100 && length(ch[1]) >= EDGE && break
            end
            ch
        end
        head = take(BitReader([a; zeros(UInt8, 16)], 0), length(a) - 1000)
        # Try each sync mark near the end; the right one decodes, CRCs intact, to the last byte.
        for i in 1:length(z)-16
            z[i] == 0xff && z[i+1] & 0xfe == 0xf8 || continue
            tail = try; b = BitReader([z; zeros(UInt8, 16)], 8(i - 1)); c = take(b, length(z)); (b.pos >> 3) == length(z) ? c : nothing; catch; nothing; end
            tail !== nothing && length(tail[1]) >= EDGE && length(head[1]) >= EDGE &&
                return [c[1:EDGE] for c in head], [c[end-EDGE+1:end] for c in tail]
        end
    catch e
        e isa InterruptException && rethrow()
    end
    whole()
end

# Error in predicting the sample just after `a` from `a`, relative to normal, and
# how large that error would typically be if `b` were unrelated.
function _predict_join(a, b)
    o = 24; x = a[max(1, end - 3999):end]; n = length(x); n > 200 || return 0.0, 0.0
    A = reduce(hcat, [x[o+1-j:n-j] for j in 1:o]); t = x[o+1:n]; G = A'A
    c = (G + 1e-6 * tr(G) / o * I + 1e-9I) \ (A' * t); res = std(t .- A * c) + 0.5
    near = sqrt((mean(abs2, @view x[end-199:end]) + mean(abs2, @view b[1:min(200, end)])) / 2)
    abs(b[1] - dot(c, x[end:-1:end-o+1])) / res, near / res
end

"""
How well the audio carries on from one file to the next: the prediction error `score`, the score
`power` that an unrelated join would typically have, and the `verdict`: `:continuous`, `:break` or
`:unsure`.
"""
struct Join
    score::Float64           # prediction error at the join, times normal
    power::Float64           # what an unrelated join would typically score
    verdict::Symbol          # :continuous, :break or :unsure
end
function _join(p, q, ep, eq)
    (p.rate, p.bits, p.channels) == (q.rate, q.bits, q.channels) || return Join(Inf, Inf, :break)
    (ep === nothing || eq === nothing) && return Join(NaN, 0.0, :unsure)
    k = 2.0^(16 - p.bits); s = 0.0; pw = 0.0
    for c in 1:p.channels
        a = ep[2][c] .* k; b = eq[1][c] .* k
        s1, p1 = _predict_join(a, b); s2, p2 = _predict_join(reverse(b), reverse(a))     # both directions
        s = max(s, s1, s2); pw = max(pw, p1, p2)
    end
    Join(s, pw, s > 20 ? :break : s < 5 && pw > 12 ? :continuous : :unsure)
end

_name_number(f) = (m = match(r"^(?:(\d)[-.])?(\d{1,3})(?!\d)", basename(f)); m === nothing ? nothing :
    (m[1] === nothing ? 0 : parse(Int, m[1]), parse(Int, m[2])))
_int(s) = something(tryparse(Int, strip(first(split(s, '/')))), 0)
_tag_number(p) = haskey(p.tags, "TRACKNUMBER") ? (_int(get(p.tags, "DISCNUMBER", "0")), _int(p.tags["TRACKNUMBER"])) : nothing

"""
    track_order(probes; by=:name)

Playing order. `:name` trusts leading numbers in file names, falling back to
tags, then names. `:tag` trusts disc and track tags. `:given` keeps the order.
Returns the ordered probes and any warnings.
"""
function track_order(ps; by=:name)
    by in (:name, :tag, :given) || error("order must be :name, :tag or :given")
    by == :given && return collect(ps), String[]
    names = [_name_number(p.path) for p in ps]; tags = [_tag_number(p) for p in ps]; warn = String[]
    ok(v) = all(!isnothing, v) && allunique(v)
    key, used = by == :name && ok(names) ? (names, :name) : ok(tags) ? (tags, :tag) : ok(names) ? (names, :name) : (nothing, :text)
    used == :text && push!(warn, "no usable track numbers; sorted by file name")
    used != by && used != :text && push!(warn, "ordered by $(used == :tag ? "tags" : "file names") because the $(by == :tag ? "tags" : "names") are not fully numbered")
    if used == :name && all(!isnothing, tags) && any(n[2] != t[2] for (n, t) in zip(names, tags))
        push!(warn, "file name numbers and track tags disagree; following the names")
    end
    i = key === nothing ? sortperm([lowercase(basename(p.path)) for p in ps]) : sortperm(key)
    collect(ps)[i], warn
end

"""
One folder's files in playing order, as [`detect_sides`](@ref) returns them. `files[sides[1]]` are
the files of the first side. `joins[k]` is the [`WowFilter.Join`](@ref) between files `k` and `k+1`,
`seconds` their lengths, and `warnings` anything to check by hand.
"""
struct Album
    folder::String
    files::Vector{String}
    seconds::Vector{Float64}
    joins::Vector{Join}              # joins[k] is between files k and k+1
    sides::Vector{UnitRange{Int}}
    warnings::Vector{String}
end

# Break at every definite break; then split sides that are implausibly long at the
# most central unsure join.
function _split_sides(secs, joins; longest=35 * 60)
    n = length(secs); cuts = [k for k in 1:n-1 if joins[k].verdict == :break]; guessed = Int[]
    while true
        e = [0; sort(cuts); n]; r = [e[i]+1:e[i+1] for i in 1:length(e)-1]; found = false
        for s in r
            sum(secs[s]) > longest || continue
            c = [k for k in s[1:end-1] if joins[k].verdict == :unsure]; isempty(c) && continue
            k = c[argmin([abs(sum(secs[first(s):k]) - sum(secs[s]) / 2) for k in c])]
            push!(cuts, k); push!(guessed, k); found = true; break
        end
        found || return r, guessed
    end
end

"""
    detect_sides(files; order=:name, progress)

Group files into record sides. Each folder is taken as one album whose numbered
files are in order (see `track_order` for `order`). Returns one `Album` per folder.
"""
function detect_sides(files; order=:name, progress=_quiet, together=false)
    out = Album[]; dirs = together ? [dirname(first(files))] : unique(dirname.(files)); n = length(files); done = 0
    for d in dirs
        ps, warn = track_order([probe(f) for f in files if together || dirname(f) == d]; by=order)
        ed = map(ps) do p
            progress(:sides, done / n, p.path); done += 1
            try; _edges(p)
            catch e
                e isa InterruptException && rethrow()
                push!(warn, "$(basename(p.path)) could not be read properly: " * sprint(showerror, e)); nothing
            end
        end
        joins = [_join(ps[k], ps[k+1], ed[k], ed[k+1]) for k in 1:length(ps)-1]; secs = [p.seconds for p in ps]
        sides, guessed = _split_sides(secs, joins)
        isempty(guessed) || push!(warn, "a side was split by its length alone; please check it")
        any(s -> sum(secs[s]) > 35 * 60, sides) && push!(warn, "a side is over 35 minutes; this may not be from a record")
        push!(out, Album(d, [p.path for p in ps], secs, joins, sides, warn))
    end
    progress(:sides, 1.0, ""); out
end
# Does the wow carry on smoothly over each join? 0 is the same depth and phase on
# both sides; near 1 is opposite. NaN when there is too little to go on.
function _join_wow(s::Side, rep; win=45.0)
    x, r = analysis_copy(s.audio); e = cumsum(s.lens)[1:end-1] ./ s.audio.rate
    map(e) do t
        l = find_links(x[max(1, round(Int, (t - win) * r)):min(end, round(Int, (t + win) * r))], r); t0 = min(t, win)
        a = l.t1 .< t0 - 0.2; b = l.t1 .> t0; (sum(a) < 300 || sum(b) < 300) && return NaN
        z(k) = _complex(_solve(_design(l[findall(k)], rep.model.W, 0.0, 1.0, 0), l.y[k])[1])[1]
        za, zb = z(a), z(b); abs(za - zb) / (abs(za) + abs(zb))
    end
end

Base.show(io::IO, ::MIME"text/plain", a::Album) = begin
    println(io, basename(a.folder), ": ", length(a.files), " tracks, ", length(a.sides), " side(s)")
    for (k, s) in enumerate(a.sides); @printf(io, "  side %d: tracks %d-%d, %.1f min\n", k, first(s), last(s), sum(a.seconds[s]) / 60); end
    foreach(w -> println(io, "  note: ", w), a.warnings)
end

# Up to `n` of the longer tracks, spread evenly through an album.
function _pick(ps, n)
    third = cld(length(ps), min(n, length(ps)))
    [q[argmax([p.seconds for p in q])] for q in Iterators.partition(ps, third)]
end

# Strongest wow-like rate in one track and its links, or `nothing` if too short or with too few steady tones.
function _track_wow(p, rpm)
    p.seconds < 30 && return nothing
    l = find_links(analysis_copy(load_audio(p.path)[1])...); length(l.y) < 200 && return nothing
    near = rpm*0.96:0.02:rpm*1.04; S = rate_scan(l, near); i = argmax(S)
    far = [r for r in range(0.6rpm, 2.9rpm; length=300) if all(h -> abs(r / (h * rpm) - 1) > 0.07, 1:2)]
    (rpm=near[i], depth=S[i], ratio=S[i] / median(rate_scan(l, far))), l
end

# To limit memory use, only so many tracks are in progress at once, and only one of over 15 minutes.
_slots() = (n = min(4, Threads.nthreads()); (; n, any=Base.Semaphore(n), long=Base.Semaphore(1)))

# Start measuring tracks. Each task gives what `_track_wow` does, or the exception if that failed.
function _start_tracks(ps, rpm, slots)
    map(ps) do p
        Threads.@spawn begin
            look() = Base.acquire(slots.any) do
                try; _track_wow(p, rpm); catch e; e; end
            end
            p.seconds > 900 ? Base.acquire(look, slots.long) : look()
        end
    end
end

"""
    scan(files; rpm=100/3, progress)

Quick check for wow in an album, using up to three of its longer tracks. Returns
`(verdict, rpm, depth, ratio)`; verdict is `:wow`, `:possible` or `:none`.
To compare many albums, use [`scan_library`](@ref).
"""
function scan(files; rpm=100 / 3, progress=_quiet)
    pick = _pick([probe(f) for f in files], 3); hits = NamedTuple[]
    for (k, task) in enumerate(_start_tracks(pick, rpm, _slots()))
        progress(:scanning, (k - 1) / length(pick), pick[k].path)
        t = fetch(task); t isa Exception && throw(t)
        t === nothing || push!(hits, t[1])
    end
    progress(:scanning, 1.0, ""); isempty(hits) && return (verdict=:none, rpm=NaN, depth=0.0, ratio=0.0)
    good = [h for h in hits if h.ratio > 5]; best = hits[argmax([h.ratio for h in hits])]
    agree = length(good) >= 2 && maximum(h.rpm for h in good) - minimum(h.rpm for h in good) < 0.15
    v = agree || (length(hits) == 1 && !isempty(good)) ? :wow : isempty(good) ? :none : :possible
    (verdict=v, best...)
end

# Typical depth at `rpm` over windows of about `win` seconds. A break in the audio can change the phase
# of the wow, which would partly cancel in a fit to the whole track; here it spoils one window at most.
function _window_depth(l::Links, rpm; win=45.0)
    e = maximum(l.t2); n = max(1, round(Int, e / win)); k = clamp.(floor.(Int, l.t1 .* (n / e)) .+ 1, 1, n)
    d = [rate_scan(l[findall(==(j), k)], [rpm])[1] for j in 1:n if count(==(j), k) >= 200]
    isempty(d) ? rate_scan(l, [rpm])[1] : median(d)
end

# One folder of `scan_library`. Some tracks are screened first, and all measured only if any shows wow.
function _scan_album(folder, files, rpm, slots)
    notes = String[]; ps = NamedTuple[]; hits = NamedTuple[]
    function note(e, path)
        e isa InterruptException && throw(e)
        m = first(split(sprint(showerror, e), '\n')); n = basename(path)
        push!(notes, startswith(m, n) ? m : "$n: $m")
    end
    for f in files; try; push!(ps, probe(f)); catch e; note(e, f); end; end
    look(qs) = for (p, task) in zip(qs, _start_tracks(qs, rpm, slots))      # kept in this order
        t = fetch(task)
        t isa Exception ? note(t, p.path) : t === nothing || push!(hits, (; path=p.path, t[1]..., links=t[2]))
    end
    if !isempty(ps)
        pick = _pick(ps, 3); look(pick)
        any(h -> h.ratio > 5, hits) && look(filter(p -> all(q -> q.path != p.path, pick), ps))
    end
    out(verdict; rpm=NaN, depth=0.0, worst="", agree=0) = (; folder, verdict, depth, rpm, worst, agree, measured=length(hits), notes)
    isempty(hits) && return out(isempty(notes) ? :none : :failed)
    good = filter(h -> h.ratio > 5, hits); isempty(good) && return out(:none)
    # Tracks from a record all give nearly the same platter speed; chance finds in other music don't.
    best = good[argmax([h.ratio for h in good])]; same = filter(h -> abs(h.rpm - best.rpm) <= 0.3, good)
    v = (length(same) >= 2 && 2length(same) > length(good)) || length(hits) == 1 ? :wow : :possible
    d = [_window_depth(h.links, h.rpm) for h in same]; i = argmax(d)
    out(v; rpm=best.rpm, depth=d[i], worst=basename(same[i].path), agree=length(same))
end

"""
    scan_library(root; rpm=100/3, progress)

Check every folder under `root` that holds WAV or FLAC files, at any depth, and list them with the
worst wow first. Each folder is taken as one album. Nothing is written.

Up to three tracks of each album are screened, and every track is measured if any of those shows wow.
Tracks are measured one at a time, in short windows, so side changes and breaks have little effect.

Returns one named tuple per folder, sorted by `verdict` and then by `depth`:

- `folder`: the folder's path;
- `verdict`: `:wow` if several tracks agree on the platter speed (or the only track measured shows wow),
  `:possible` if they don't, `:failed` if errors left nothing to measure, or `:none`;
- `depth`: the wow in the worst track, as a fraction of speed (0.01 is 1%);
- `rpm`: the platter speed;
- `worst`: the file name of the worst track;
- `agree`, `measured`: how many tracks show wow at that speed, and how many were measured;
- `notes`: any files that could not be read.

Several tracks are measured at once if Julia has more than one thread, so start it with `julia -t auto`.
`progress(:scanning, fraction, folder)` is called as each folder is started.
"""
function scan_library(root; rpm=100 / 3, progress=_quiet)
    isdir(root) || error("$root is not a folder")
    albums = Pair{String,Vector{String}}[]
    for (d, _, names) in walkdir(root; onerror=e -> @warn("Skipped a folder that could not be read", exception = e))
        fs = [joinpath(d, n) for n in names if lowercase(splitext(n)[2]) in (".wav", ".flac")]
        isempty(fs) || push!(albums, d => fs)
    end
    slots = _slots(); open_ = Base.Semaphore(slots.n); done = Threads.Atomic{Int}(0)
    tasks = map(albums) do (d, fs)
        Base.acquire(open_)                     # wait here until there is room for another album
        progress(:scanning, done[] / length(albums), d)
        Threads.@spawn try
            _scan_album(d, fs, rpm, slots)
        finally
            Threads.atomic_add!(done, 1); Base.release(open_)
        end
    end
    out = [fetch(t) for t in tasks]
    progress(:scanning, 1.0, "")
    rank = (wow=1, possible=2, failed=3, none=4)
    sort!(out; by=r -> (rank[r.verdict], -r.depth))
end
