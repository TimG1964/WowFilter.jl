"""
    WowFilter

Remove the once-per-revolution pitch wobble (wow) of an off-centre record from a WAV or FLAC
transfer. Start with [`analyse`](@ref), [`dewow`](@ref) and [`dewow_side`](@ref).
"""
module WowFilter

using PrecompileTools: @setup_workload, @compile_workload
using CRC32c: crc32c
using Dates, FFTW, LinearAlgebra, Printf, Random, SHA, Statistics
import MD5

export analyse, dewow, dewow_side, verify, detect_sides, probe, scan, scan_library

include("tags.jl")
include("audio.jl")
include("flac.jl")
include("flac_encode.jl")
include("model.jl")
include("resample.jl")
include("estimate.jl")
include("synth.jl")

function Base.show(io::IO, ::MIME"text/plain", r::WowReport)
    m = r.model; d(u) = 100depth(m, u)
    @printf(io, "Wow at %.3f rpm (nominal %.3f): %s\n", rpm(m), r.nominal, r.reliable ? "reliable" : "NOT RELIABLE")
    @printf(io, "  peak speed error  %.3f%% at start, %.3f%% middle, %.3f%% end\n", d(0), d(r.seconds / 2), d(r.seconds))
    @printf(io, "  stands %.1fx above background; %d passes, the last changing the wow by %.4f%%\n", r.peak / r.background, r.passes, 100r.residual)
    e = rpm(m) / r.nominal
    @printf(io, "  average speed %+.2f%% (%+.0f cents if the turntable caused it)", 100(e - 1), 1200log2(e))
end

struct Side
    audio::Audio
    lens::Vector{Int}
    md5s::Vector{String}
    tags::Vector{Dict{String,String}}
    metas::Vector{Vector{Tuple{Int,Vector{UInt8}}}}
end
_quiet(stage, fraction, info) = nothing      # default progress callback
include("sides.jl")

function _load_side(files; progress=_quiet)
    # In parallel, but never more than two files at once, to limit memory use.
    done = 0; progress(:reading, 0.0, first(files))
    parts = asyncmap(files; ntasks=min(2, Threads.nthreads())) do f
        progress(:reading, done / length(files), f)
        p = fetch(Threads.@spawn load_audio(f)); done += 1
        progress(:reading, done / length(files), f); p
    end
    a1 = parts[1][1]
    for (f, (a, _)) in zip(files, parts)
        (a.rate, a.bits, length(a.ch)) == (a1.rate, a1.bits, length(a1.ch)) || error("$f has a different audio format")
    end
    ch = [reduce(vcat, [p[1].ch[c] for p in parts]) for c in eachindex(a1.ch)]
    Side(Audio(ch, a1.rate, a1.bits, Dict{String,String}()), [length(p[1]) for p in parts], [p[2] for p in parts], [p[1].tags for p in parts], [p[1].meta for p in parts])
end
function _check_side(s::Side)
    e = cumsum(s.lens)
    all(k -> audio_md5(Audio([c[e[k]-s.lens[k]+1:e[k]] for c in s.audio.ch], s.audio.rate, s.audio.bits, s.tags[k])) == s.md5s[k], eachindex(e))
end

"Joins where the waveform jumps, suggesting the files are not one continuous side."
function _bad_joins(s::Side)
    bad = Int[]; e = cumsum(s.lens)[1:end-1]
    for (k, i) in enumerate(e), c in s.audio.ch
        (i < 200 || i + 200 > length(c)) && continue
        usual = maximum(abs(Int(c[j+1]) - c[j]) for j in i-199:i+199 if j != i)
        abs(Int(c[i+1]) - c[i]) > 2usual + 4 && (push!(bad, k); break)
    end
    bad
end

_same(a::WowReport, b::WowReport) = isapprox(a.model.W, b.model.W; rtol=1e-9) &&
    length(a.model.c) == length(b.model.c) && isapprox(a.model.c, b.model.c; atol=1e-9)

# Estimate twice from separately decoded data; a third run settles a disagreement.
function _measured_side(files, rpm; progress=_quiet)
    seen = WowReport[]
    for k in 1:3
        s = _load_side(files; progress); x, r = analysis_copy(s.audio)
        e = estimate(x, r; rpm, progress=(st, f, i) -> progress(st, f, (; run=k, pass=i)))
        any(q -> _same(q, e), seen) && return s, e
        isempty(seen) || fault!("measuring wow: run $k disagrees with an earlier run")
        push!(seen, e); s = nothing; GC.gc()
    end
    error("three measurements of the wow all differ; not safe to continue")
end

"""
    analyse(file_or_files; rpm=100/3, progress)

Measure wow without writing anything. Give several files, in order, if they are
gapless parts of one record side.
"""
analyse(files::AbstractVector; rpm=100 / 3, progress=_quiet) = _measured_side(files, rpm; progress)[2]
analyse(file::AbstractString; kw...) = analyse([file]; kw...)

# Output extension: the `format` asked for, or the same kind as the input file.
function _ext(input, format)
    format in (:same, :wav, :flac) || error("format must be :same, :wav or :flac")
    format == :same || return "." * String(format)
    open(io -> read(io, 4), input) == b"fLaC" ? ".flac" : ".wav"
end
# A name that already ends in .wav or .flac decides the format itself.
function _named(name, input, format)
    e = lowercase(splitext(name)[2]); e in (".wav", ".flac") || return name * _ext(input, format)
    format == :same || e == _ext(input, format) || error("$name does not match format=:$format")
    name
end

function _run(files, outputs; rpm, fix_speed, bits, force, overwrite, progress=_quiet, report=nothing, compare=false, label="")
    bits in (16, 24) || error("bits must be 16 or 24")
    for o in outputs
        any(f -> abspath(f) == abspath(o), files) && error("the output would overwrite an input")
        ispath(o) && !overwrite && error("$o already exists (use overwrite=true)")
    end
    s, rep = report === nothing ? _measured_side(files, rpm; progress) : (_load_side(files; progress), report)
    abs(rep.seconds - length(s.audio) / s.audio.rate) < 1 || error("the saved measurement belongs to different files")
    show(stdout, MIME"text/plain"(), rep); println()
    for k in _bad_joins(s)
        @warn "The waveform jumps between $(basename(files[k])) and $(basename(files[k+1])). Are they one continuous side?"
    end
    if !rep.reliable && !force
        println("No reliable wow found, so nothing was written (use force=true to override)."); return rep
    end
    m0 = rep.model
    m = WowModel(m0.W, m0.mid, m0.half, m0.c; stretch=fix_speed ? WowFilter.rpm(m0) / rpm : 1.0)
    edges = [0; [round(Int, true_time(m, e / s.audio.rate) * s.audio.rate) for e in cumsum(s.lens)]]
    tables = (sinc_table(), sinc_table()); done = Pair{String,String}[]
    foreach(o -> mkpath(dirname(abspath(o))), outputs)
    # One output for all inputs (whole side), or one per input, cut at the mapped joins.
    cuts = length(outputs) == length(files) ? [edges[k]:edges[k+1]-1 for k in eachindex(files)] : [0:edges[end]-1]
    for (k, r) in enumerate(cuts)
        progress(:correcting, (k - 1) / length(cuts), outputs[k])
        ch, crcs, clipped = correct_range(s.audio, m, r; bits, tables)
        clipped > 0 && @warn "$clipped samples clipped in $(basename(outputs[k]))"
        new = length(cuts) == length(files) ? Audio(ch, s.audio.rate, bits, s.tags[k], s.metas[k]) : Audio(ch, s.audio.rate, bits, shared_tags(s, label)...)
        progress(:writing, (k - 0.5) / length(cuts), outputs[k])
        push!(done, outputs[k] => save_audio(outputs[k], new, crcs; overwrite))
        println("  wrote ", basename(outputs[k]))
        levels = (before=NaN, after=NaN)
        if compare
            src = length(cuts) == length(files) ? (sum(s.lens[1:k-1])+1:sum(s.lens[1:k])) : (1:length(s.audio))
            lev(a) = (q = analysis_copy(a); v = measure(q..., m0.W; win=max(1.0, length(q[1]) / q[2] - 1)); isempty(v) ? NaN : v[1].depth)
            levels = (before=lev(Audio([c[src] for c in s.audio.ch], s.audio.rate, s.audio.bits, Dict{String,String}())), after=lev(new))
        end
        progress(:done, k / length(cuts), (; output=outputs[k], input=files[min(k, end)], clipped, levels...))
    end
    progress(:checking, 1.0, "source audio")
    _check_side(s) || (fault!("source audio changed in memory during correction");
        foreach(d -> rm(d.first), done); error("outputs removed because the source audio was corrupted in memory; run again"))
    for dir in unique(dirname.(abspath.(first.(done))))
        list = joinpath(dir, "checksums.sha256"); old = isfile(list) ? readlines(list) : String[]
        mine = [d for d in done if dirname(abspath(d.first)) == dir]; names = [basename(d.first) for d in mine]
        old = filter(l -> length(l) > 66 && !(l[67:end] in names), old)
        write(list, join([old; [d.second * "  " * basename(d.first) for d in mine]], "\n") * "\n")
    end
    isempty(FAULTS) || println("Suspected memory faults this session (all caught): ", length(FAULTS))
    rep
end

"""
    dewow(input, output="<input> (dewowed)"; format=:same, rpm=100/3, fix_speed=false,
          bits=24, force=false, overwrite=false, progress)

Remove wow from one WAV or FLAC file and write a new file. By default WAV gives
WAV and FLAC gives FLAC; `format=:wav` or `format=:flac` chooses the other. An
`output` name ending in .wav or .flac also sets the format. `rpm` is the record's
nominal speed. `fix_speed=true` also corrects the average speed.
"""
dewow(input::AbstractString, output::AbstractString=splitext(input)[1] * " (dewowed)"; format=:same, rpm=100 / 3, fix_speed=false, bits=24, force=false, overwrite=false, kw...) =
    _run([input], [_named(output, input, format)]; rpm, fix_speed, bits, force, overwrite, kw...)

"""
    dewow_side(files, outdir; whole=nothing, options as for dewow...)

Correct one record side held as gapless files, given in playing order. One wow
model is fitted to the whole side. Writes one file per input, still gapless, or a
single file named `whole` if that is given, tagged with what its tracks share
and titled "<album>, <label>". `progress(stage, fraction, info)` is called as
work proceeds; stages are :reading, :measuring, :correcting, :writing, :done
and :checking.
"""
function dewow_side(files, outdir; whole=nothing, format=:same, rpm=100 / 3, fix_speed=false, bits=24, force=false, overwrite=false, label="", kw...)
    outs = whole === nothing ? [joinpath(outdir, splitext(basename(f))[1] * _ext(f, format)) for f in files] : [joinpath(outdir, _named(whole, first(files), format))]
    whole !== nothing && label == "" && (label = splitext(basename(outs[1]))[1])
    _run(collect(files), outs; rpm, fix_speed, bits, force, overwrite, label, kw...)
end

"""
    verify(outdir)

Recheck written files against `checksums.sha256`. Most useful after a reboot,
when the files really are read from disk rather than from memory.
"""
function verify(outdir)
    ok = true
    for l in readlines(joinpath(outdir, "checksums.sha256"))
        f = joinpath(outdir, l[67:end]); good = isfile(f) && any(_ -> open(io -> bytes2hex(sha256(io)), f) == l[1:64], 1:2)
        println(good ? "ok       " : "DAMAGED  ", l[67:end]); ok &= good
    end
    ok
end

# Compile the main paths when the package is installed, so the first real job starts promptly.
@setup_workload begin
    x = synth_music(24, sine_wow(0.01, 0.3, 33.5); rate=44100); q = Int32.(round.(clamp.(x, -1, 1) .* 32000)); h = length(q) ÷ 2
    @compile_workload mktempdir() do d
        t = Dict("TITLE" => "x", "TRACKNUMBER" => "1"); part(r) = Audio([q[r], q[r]], 44100, 16, t)
        f = [joinpath(d, "1.flac"), joinpath(d, "2.flac")]; save_audio(f[1], part(1:h)); save_audio(f[2], part(h+1:length(q))); save_audio(joinpath(d, "3.wav"), part(1:h))
        redirect_stdout(devnull) do
            detect_sides(f); probe(joinpath(d, "3.wav")); load_audio(joinpath(d, "3.wav")); scan(f)
            s, rep = _measured_side(f, 100 / 3); _join_wow(s, rep)
            dewow_side(f, joinpath(d, "o"); report=rep, compare=true, force=true); verify(joinpath(d, "o"))
        end
        empty!(FAULTS)
    end
end

end
