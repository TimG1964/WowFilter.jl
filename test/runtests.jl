# All tests:   julia -t 2 --project=. test/runtests.jl
# One group:   julia -t 2 --project=. test/runtests.jl resampler   (or aqua, io, flac, files, sidefiles, sides, scan, library, faults, estimator1 to estimator4, models)
using Test, WowFilter, Random, Printf
const F = WowFilter
want(g) = isempty(ARGS) || g in ARGS
quiet(f) = redirect_stdout(f, devnull)
to_audio(x; rate=44100, bits=24) = F.Audio([Int32.(round.(Int, x .* (2^(bits - 1) - 1)))], rate, bits, Dict{String,String}())
exact(d, ph, r) = (W = 2π * r / 60; F.WowModel(W, 0.0, 1.0, [d * cis(ph)]))
modelz(r, rpm, u) = F._poly(r.model.c, r.model, u) * cis((r.model.W - 2π * rpm / 60) * u)
worst(r, d, ph, rpm, secs) = maximum(abs(modelz(r, rpm, u) - (d isa Function ? d(u) : d) * cis(ph)) for u in range(0, secs; length=40))

# Package quality. Aqua is a test-only dependency, so this group runs only under `Pkg.test()`.
want("aqua") && Base.find_package("Aqua") !== nothing && @testset "aqua" begin
    @eval using Aqua: Aqua
    @eval Aqua.test_all(WowFilter)
end

want("resampler") && @testset "resampler" begin
    rate = 44100; N = 4rate; tau = F.sine_wow(0.015, 0.7, 33.78); m = exact(0.015, 0.7, 33.78)
    for u in (0.0, 1.234, 3.9)
        @test F.true_time(m, u) ≈ tau(u) atol = 1e-13
        @test F.record_time(m, tau(u)) ≈ u atol = 1e-13
    end
    # Polynomial model: the closed-form integral must match numerical integration.
    p = F.WowModel(3.5, 700.0, 700.0, [0.01 + 0.002im, 0.003 - 0.001im, 0.001 + 0im])
    n = 4_000_000; num = sum(F.speed(p, 900 * (i - 0.5) / n) for i in 1:n) * 900 / n
    @test F.true_time(p, 900.0) ≈ num atol = 1e-9
    for f in (50, 440, 3000, 10_000, 15_000, 18_000, 20_000)
        x = [sin(2π * f * tau((i - 1) / rate)) for i in 1:N]; y = F.correct(x, rate, m); k = 200:length(y)-200
        e = 20log10(sqrt(sum(abs2, y[k] .- [sin(2π * f * (i - 1) / rate) for i in k]) / length(k)) * sqrt(2))
        @printf("  %5d Hz: error after correction %.1f dB\n", f, e)
        f <= 18_000 && @test e < -120
    end
    a = to_audio(0.9 .* sin.(1:100_000)); z = F.WowModel(3.5, 0.0, 1.0, [0im])
    out, crcs, clip = F.correct_range(a, z, 0:length(a)-1)
    @test out == a.ch && clip == 0 && crcs == F.block_crcs(out)
    # Contiguous ranges join up exactly.
    r1 = F.correct_range(a, m, 0:40_000)[1][1]; r2 = F.correct_range(a, m, 40_001:90_000)[1][1]
    @test vcat(r1, r2) == F.correct_range(a, m, 0:90_000)[1][1]
    lo = F.Audio([Int32[32767, -32768, 32767, 32767, -32768, -32768, 32767]], 44100, 16, Dict{String,String}())
    @test F.correct_range(lo, z, 0:6; bits=16)[1] == lo.ch
end

want("io") && @testset "io" begin
    mktempdir() do dir
        rng = Xoshiro(3)
        for bits in (16, 24)
            ch = [Int32.(rand(rng, -2^(bits-1):2^(bits-1)-1, 70_001)) for _ in 1:2]
            a = F.Audio(ch, 44100, bits, Dict("TITLE" => "Tús agus críoch", "ARTIST" => "X")); p = joinpath(dir, "t$bits.wav")
            F.save_audio(p, a); b, _ = F.load_audio(p)
            @test b.ch == ch && b.bits == bits && b.rate == 44100
            @test_throws ErrorException F.save_audio(p, a)
        end
        write(joinpath(dir, "bad.wav"), rand(rng, UInt8, 1000)); @test_throws ErrorException quiet(() -> F.load_audio(joinpath(dir, "bad.wav"); tries=1))
        # Whole pipeline on two gapless pieces, plus verify().
        x = F.synth_music(40, F.sine_wow(0.01, 0.3, 33.5); rate=44100); a = to_audio(x; bits=16); h = 20 * 44100
        for (n, r) in (("a", 1:h), ("b", h+1:length(x))); F.save_audio(joinpath(dir, n * ".wav"), F.Audio([a.ch[1][r]], 44100, 16, Dict{String,String}())); end
        fs = joinpath.(dir, ["a.wav", "b.wav"]); o = joinpath(dir, "out")
        quiet() do
            dewow_side(fs, o); dewow_side(fs, o; whole="side.wav")
            @test verify(o)
        end
        A, B, S = [F.load_audio(joinpath(o, n))[1].ch[1] for n in ("a.wav", "b.wav", "side.wav")]
        @test vcat(A, B) == S
        @test_throws ErrorException quiet(() -> dewow(fs[1], fs[1]; overwrite=true))
        d = read(joinpath(o, "a.wav")); d[5000] ⊻= 0x10; write(joinpath(o, "a.wav"), d); @test !quiet(() -> verify(o))
    end
end

want("flac") && @testset "flac output" begin
    rng = Xoshiro(9); none = Dict{String,String}(); music = F.synth_music(3, identity; rate=44100)
    back(a) = (r = F.flac_bytes(a); (F.decode_flac(r)..., length(r)))
    for bits in (16, 24)
        top = 2^(bits - 1); q(x) = Int32.(clamp.(round.(Int, x .* top), -top, top - 1)); m = q(music)
        cases = ["mono" => [m], "same L/R" => [m, m], "stereo" => [m, q(0.7 .* music .+ 0.01 .* randn(rng, length(music)))],
            "opposite" => [m, .-m], "silence" => [zeros(Int32, 9000), zeros(Int32, 9000)], "noise" => [q(2rand(rng, 20_000) .- 1), q(2rand(rng, 20_000) .- 1)],
            "extremes" => [Int32[isodd(i) ? top - 1 : -top for i in 1:10_000], Int32[isodd(i) ? -top : top - 1 for i in 1:10_000]],
            "clicks" => [Int32[i % 1000 == 0 ? top - 1 : 0 for i in 1:20_000]], "three" => [m, m, m]]
        for n in (1, 2, 15, 33, 4095, 4096, 4097, 8193); push!(cases, "$n long" => [m[1:n], m[2:n+1]]); end
        for (name, ch) in cases
            a, md, n = back(F.Audio(ch, 44100, bits, none))
            ok = a.ch == ch && a.bits == bits && md == F.audio_md5(a); @test ok; ok || println("  failed: $name $bits")
            name == "stereo" && @printf("  %d-bit stereo music: %.0f%% of PCM size\n", bits, 100n / (length(m) * 2 * bits ÷ 8))
        end
    end
    @test back(F.Audio([Int32.(1:5000)], 37_800, 16, none))[1].rate == 37_800
    # ID3 tags that other programs put before and after the FLAC data.
    mktempdir() do dir
        ch = [Int32.(rand(rng, -2^23:2^23-1, 250_000)) for _ in 1:2]; raw = F.flac_bytes(F.Audio(ch, 44100, 24, Dict("TITLE" => "x")))
        v2 = [b"ID3"; 0x03; 0x00; 0x00; F._sync(300); zeros(UInt8, 300)]; foot = [b"ID3"; 0x04; 0x00; 0x10; F._sync(20); zeros(UInt8, 30)]; v1 = [b"TAG"; zeros(UInt8, 125)]
        p, q = joinpath.(dir, ("plain.flac", "tagged.flac")); write(p, raw); write(q, [v2; foot; raw; v1])
        a, b = probe(p), probe(q); @test b.kind == "FLAC" && b.tags == a.tags && b.seconds == a.seconds && b.data == a.data + length(v2) + length(foot)
        @test F.load_audio(q)[1].ch == ch && F._edges(b) == F._edges(a) == ([c[1:F.EDGE] for c in ch], [c[end-F.EDGE+1:end] for c in ch]) && F._ext(q, :same) == ".flac"
        blank = copy(raw); blank[22] &= 0xf0; blank[23:26] .= 0x00           # length not stored
        @test F.decode_flac([v2; blank; v1])[1].ch == ch
        @test_throws ErrorException F.decode_flac(v2); @test_throws ErrorException probe((write(p, v2); p))
    end
    # Frame numbers beyond one UTF-8 byte, checked against the published bit patterns.
    for v in (0x7f, 0x80, 0x7ff, 0x800, 0xffff, 0x10000); w = F.BitWriter(); F._put_utf8(w, Int(v)); v in 0xd800:0xdfff || @test w.out == codeunits(string(Char(v))); end
    @test F._crc8(b"123456789") == 0xf4 && F._crc16(b"123456789") == 0xfee8
end

want("sidefiles") && @testset "files from a side" begin
    rng = Xoshiro(9); none = Dict{String,String}()
    mktempdir() do dir
        x = to_audio(F.synth_music(40, F.sine_wow(0.01, 0.3, 33.5); rate=44100); bits=16); pic = (6, [F._be32(3); F._be32(10); codeunits("image/jpeg"); F._be32(4); codeunits("tús"); zeros(UInt8, 16); F._be32(3001); rand(rng, UInt8, 3001)])
        src = F.Audio(x.ch, x.rate, 16, Dict("TITLE" => "Tús", "COMPOSER" => "Trad")); src2 = F.Audio(x.ch, x.rate, 16, none, [(4, F.comment_block(collect(src.tags))), pic])
        w = joinpath(dir, "w.wav"); f = joinpath(dir, "f.flac"); F.save_audio(w, src); F.save_audio(f, src2)
        j(n) = joinpath(dir, n)
        quiet() do
            dewow_side([f], j("s")); dewow_side([f], j("s"); format=:wav); dewow_side([f], j("s"); whole="Vol. 2")
            @test verify(j("s"))
        end
        r(n) = F.load_audio(j("s/" * n))[1]; a, b, c = r("f.flac"), r("f.wav"), r("Vol. 2.flac")
        @test a.ch == b.ch == c.ch && a.meta[2] == b.meta[2] == c.meta[2] == pic && F.comments(a.meta) == F.comments(b.meta)
        @test F.comments(c.meta) == F.comments(a.meta)                       # a side of one track is that track
        two = [[(4, F.comment_block(["TITLE" => x, "ALBUM" => "Tús", "TRACKNUMBER" => x, "GENRE" => "Folk"])), pic] for x in ("1", "2")]
        d, m = F.shared_tags((; tags=[none, none], metas=two), "Side A")
        @test F.comments(m) == ["TITLE" => "Tús, Side A", "ALBUM" => "Tús", "GENRE" => "Folk"] && m[2] == pic && d["GENRE"] == "Folk"
    end
end

want("files") && @testset "files and formats" begin
    rng = Xoshiro(9); none = Dict{String,String}()
    mktempdir() do dir
        x = to_audio(F.synth_music(40, F.sine_wow(0.01, 0.3, 33.5); rate=44100); bits=16); pic = (6, [F._be32(3); F._be32(10); codeunits("image/jpeg"); F._be32(4); codeunits("tús"); zeros(UInt8, 16); F._be32(3001); rand(rng, UInt8, 3001)])
        src = F.Audio(x.ch, x.rate, 16, Dict("TITLE" => "Tús", "COMPOSER" => "Trad")); src2 = F.Audio(x.ch, x.rate, 16, none, [(4, F.comment_block(collect(src.tags))), pic])
        w = joinpath(dir, "w.wav"); f = joinpath(dir, "f.flac"); F.save_audio(w, src); F.save_audio(f, src2)
        kind(p) = String(read(p, 4)); j(n) = joinpath(dir, n)
        quiet() do
            dewow(w); dewow(f); dewow(w, j("w2"); format=:flac); dewow(f, j("f2"); format=:wav); dewow(f, j("f3.wav"))
            @test verify(dir)
        end
        for (n, k) in ("w (dewowed).wav" => "RIFF", "f (dewowed).flac" => "fLaC", "w2.flac" => "fLaC", "f2.wav" => "RIFF", "f3.wav" => "RIFF")
            @test isfile(j(n)) && kind(j(n)) == k
        end
        o = [F.load_audio(j(n))[1] for n in ("w (dewowed).wav", "f (dewowed).flac", "w2.flac", "f2.wav")]
        @test all(a -> a.ch == o[1].ch && a.bits == 24, o)                  # format never changes the sound
        @test o[2].tags == src.tags && o[2].meta[2] == pic                  # FLAC to FLAC keeps every tag and picture
        @test o[4].meta[2] == pic && F.comments(o[4].meta) == F.comments(o[2].meta)   # and so does FLAC to WAV
        @test all(a -> a.tags["TITLE"] == "Tús", o)
        @test_throws ErrorException dewow(f, j("no.wav"); format=:flac)
        @test_throws ErrorException dewow(f, j("no"); format=:mp3)
        F._INJECT[] = (s, d) -> s == :file && (b = read(d); b[end÷2] ⊻= 0x01; write(d, b))
        try; @test_throws ErrorException F.save_audio(j("bad.flac"), src); @test !ispath(j("bad.flac")); finally; F._INJECT[] = nothing; empty!(F.FAULTS); end
    end
end

want("sides") && @testset "sides and tags" begin
    mktempdir() do dir
        rng = Xoshiro(4); none = Dict{String,String}(); mk(p, x; kw...) = (mkpath(dirname(p)); F.save_audio(p, to_audio(x; bits=16, kw...)))
        x = F.synth_music(24, identity; rate=44100, seed=1); y = F.synth_music(16, identity; rate=44100, seed=2); s = 8 * 44100
        a = joinpath(dir, "Artist", "Álbum (CD1)"); b = joinpath(dir, "Artist", "Other")
        for (k, v) in enumerate((x[1:s], x[s+1:2s], x[2s+1:end], y[1:s], y[s+1:end])); mk(joinpath(a, "$(k + 7) tune.flac"), v); end   # 8 to 12: not text order
        mk(joinpath(b, "x.wav"), y[1:s]); mk(joinpath(b, "y.wav"), y[s+1:end])
        r = detect_sides([joinpath(d, f) for d in (b, a) for f in readdir(d) if endswith(f, r"flac|wav")])
        @test length(r) == 2 && r[2].sides == [1:3, 4:5] && basename.(r[2].files)[1] == "8 tune.flac"
        @test r[1].sides == [1:2] && any(contains("no usable"), r[1].warnings)
        P(f, t...) = (path=f, tags=Dict{String,String}(t...)); names(q) = [p.path for p in q[1]]
        q = [P("01 a", "TRACKNUMBER" => "2"), P("02 b", "TRACKNUMBER" => "1/9")]
        @test names(F.track_order(q)) == ["01 a", "02 b"] && !isempty(F.track_order(q)[2]) && names(F.track_order(q; by=:tag)) == ["02 b", "01 a"]
        @test names(F.track_order(reverse(q); by=:given)) == ["02 b", "01 a"]
        fade = copy(x); fade[2s-9000:2s+9000] .= 0; mk(joinpath(dir, "g", "1.flac"), fade[1:2s]); mk(joinpath(dir, "g", "2.flac"), fade[2s+1:end])
        @test detect_sides(joinpath.(dir, "g", ["1.flac", "2.flac"]))[1].joins[1].verdict == :unsure
        J(v) = F.Join(1.0, 9.0, v); @test F._split_sides([1200, 600, 1300.0], [J(:continuous), J(:unsure)])[1] == [1:2, 3:3]
        # Tags: accents, repeats, other names, and a UTF-16 v2.3 tag from another program.
        t = ["TITLE" => "Críoch", "ARTIST" => "A", "ARTIST" => "B", "MOOD" => "x=y"]; m = [(4, F.comment_block(t))]
        w = F.decode_wav(F.wav_bytes(F.Audio([Int32[1, 2, 3]], 44100, 16, none, m)))
        @test F.comments(w.meta) == t && w.ch == [Int32[1, 2, 3]]
        u = [0x01; 0xff; 0xfe; reinterpret(UInt8, transcode(UInt16, "Tús"))]; f = [b"TIT2"; F._be32(length(u)); 0x00; 0x00; u]
        @test F.comments(F.id3_read([b"ID3"; 0x03; 0x00; 0x00; F._sync(length(f) + 9); f; zeros(UInt8, 9)])) == ["TITLE" => "Tús"]
        @test isempty(F.id3_read(rand(rng, UInt8, 500))) && !F._good_picture(rand(rng, UInt8, 300))
    end
end

want("scan") && @testset "quick scan" begin
    mktempdir() do dir
        f(n, d) = (p = joinpath(dir, n); F.save_audio(p, to_audio(F.synth_music(60, F.sine_wow(d, 0.3, 33.6); rate=44100, seed=length(n)); bits=16)); p)
        a = scan([f("1.flac", 0.004), f("22.flac", 0.004)]); b = scan([f("3.flac", 0.0), f("44.flac", 0.0)])
        println("  ", a, "\n  ", b); @test a.verdict == :wow && abs(a.rpm - 33.6) < 0.1 && b.verdict == :none
        stages = Symbol[]; quiet(() -> dewow(joinpath(dir, "1.flac"); progress=(s, _, _) -> push!(stages, s)))
        @test issubset((:reading, :measuring, :correcting, :writing, :done, :checking), stages)
    end
end

want("library") && @testset "library scan" begin
    mktempdir() do dir
        rate = 44100; music(d, seed) = F.synth_music(60, F.sine_wow(d, 0.3, 33.6); rate, seed)
        put(x, p...) = (f = joinpath(dir, p...); mkpath(dirname(f)); F.save_audio(f, to_audio(x; bits=16)))
        for k in 1:2; put(music(0.003, k), "A", "Mild", "$k.flac"); put(music(0.0, k + 2), "A", "CD", "$k.flac"); end
        # The worst track is the shortest, so screening alone misses it.
        for (k, d) in enumerate((0.004, 0.004, 0.004, 0.012)); put(music(d, k + 4)[1:(k == 4 ? 50rate : end)], "B", "Deep", "$k.FLAC"); end
        raw = read(joinpath(dir, "B", "Deep", "1.FLAC")); write(joinpath(dir, "B", "Deep", "6.flac"), raw[1:end÷2])      # cut short
        write(joinpath(dir, "B", "Deep", "5.flac"), "not audio"); mkpath(joinpath(dir, "C")); write(joinpath(dir, "C", "x.wav"), "junk")
        seen = String[]; at = Float64[]; r = scan_library(dir; progress=(_, f, d) -> (push!(seen, d); push!(at, f))); empty!(F.FAULTS)
        foreach(q -> println("  ", q), r)
        @test basename.(getfield.(r, :folder)) == ["Deep", "Mild", "C", "CD"] && [q.verdict for q in r] == [:wow, :wow, :failed, :none]
        @test r[1].worst == "4.FLAC" && abs(r[1].depth - 0.012) < 0.001 && abs(r[2].depth - 0.003) < 0.0005 && abs(r[1].rpm - 33.6) < 0.1
        @test r[1].agree == r[1].measured == 4 && first.(r[1].notes, 6) == ["5.flac", "6.flac"] && length(seen) == 5 && issorted(at) && at[end] == 1
        @test_throws ErrorException scan_library(joinpath(dir, "missing"))
    end
    # Sharing the work between tasks must not change the links at all.
    x = F.synth_music(30, F.sine_wow(0.01, 0.3, 33.6)); same(a, b) = a.y == b.y && a.t1 == b.t1 && a.t2 == b.t2
    @test all(t -> same(F.find_links(x, 11025.0; tasks=t), F.find_links(x, 11025.0; tasks=1)), (2, 3, 7, 5000))
    @test all(n -> isempty(F.find_links(x[1:n], 11025.0; tasks=4).y), (0, 100, 2100, 3000))
    # Cutting out half a turn, half way through, hides wow from a whole-track fit but not from a windowed one.
    x = F.synth_music(180, F.sine_wow(0.01, 0.3, 33.6); seed=3); c = 90 * 11025
    l = F.find_links([x[1:c]; x[c+round(Int, 30 / 33.6 * 11025):end]], 11025.0); a, b = F.rate_scan(l, [33.6])[1], F._window_depth(l, 33.6)
    @printf("  after a cut: %.2f%% whole, %.2f%% windowed\n", 100a, 100b); @test a < 0.003 && abs(b - 0.01) < 0.001
end

want("faults") && @testset "single-bit memory faults" begin
    mktempdir() do dir
        a = to_audio(0.5 .* sin.((1:200_000) ./ 7)); p = joinpath(dir, "x.wav"); F.save_audio(p, a); m = exact(0.01, 0.0, 33.3)
        clean = F.correct_range(a, m, 0:199_000)[1]; hits = Ref(0)
        once(stage, f; always=false) = (hits[] = 0; empty!(F.FAULTS); F._INJECT[] = (s, d) -> s == stage && (always || hits[] == 0) && (hits[] += 1; f(d)))
        flip!(v) = (v[end÷2] = xor(v[end÷2], Int32(1) << 3))
        flipfile(f) = (d = read(f); d[end÷2] ⊻= 0x01; write(f, d))
        try
            once(:decode, flip!); @test F.load_audio(p)[1].ch == a.ch; @test length(F.FAULTS) == 1
            once(:decode, flip!; always=true); @test_throws ErrorException F.load_audio(p)
            once(:block, flip!); @test F.correct_range(a, m, 0:199_000)[1] == clean; @test length(F.FAULTS) >= 1
            once(:block, flip!; always=true); @test_throws Exception F.correct_range(a, m, 0:1000)
            q = joinpath(dir, "y.wav")
            once(:file, flipfile); F.save_audio(q, a); @test length(F.FAULTS) == 1
            F._INJECT[] = nothing; @test F.load_audio(q)[1].ch == a.ch
            once(:file, flipfile; always=true); z = joinpath(dir, "z.wav"); @test_throws ErrorException F.save_audio(z, a); @test !ispath(z)
            F._INJECT[] = nothing                      # corruption after samples were verified
            crcs = F.block_crcs(a.ch); bad = F.Audio(deepcopy(a.ch), a.rate, a.bits, a.tags); flip!(bad.ch[1])
            @test_throws ErrorException F.save_audio(z, bad, crcs); @test !ispath(z)
        finally
            F._INJECT[] = nothing; empty!(F.FAULTS)
        end
    end
end

for g in ("estimator1", "estimator2", "estimator3", "estimator4")
    want(g) && @testset "$g" begin
        for d in (0.0, 0.001, 0.003, 0.01, 0.02), snr in (20, 40), seed in parse(Int, g[end])
            x = F.synth_music(120, F.sine_wow(d, 0.7, 33.78); vibrato=0.01, snr, seed); r = F.estimate(x, 11025.0)
            e = worst(r, d, 0.7, 33.78, 120)
            @printf("  wow %.1f%% snr %d seed %d: %s, error %.4f%%, %.1fx background\n", 100d, snr, seed, r.reliable ? "found" : "declined", 100e, r.peak / r.background)
            d == 0 ? (@test !r.reliable) : (@test r.reliable; @test e < 3e-4)
        end
    end
end

want("models") && @testset "other speeds and changing depth" begin
    for (nom, act) in ((45.0, 45.4), (78.26, 77.6), (100 / 3, 33.0))
        r = F.estimate(F.synth_music(120, F.sine_wow(0.008, 2.0, act); vibrato=0.01, seed=5), 11025.0; rpm=nom)
        e = worst(r, 0.008, 2.0, act, 120); @printf("  %.2f rpm: found %.3f, error %.4f%%\n", act, F.rpm(r.model), 100e)
        @test r.reliable && e < 3e-4
    end
    secs = 900; W = 2π * 33.78 / 60; rad(u) = 0.146 - 0.08u / secs; d(u) = 0.0008 / rad(u)
    n = secs * 200; cum = cumsum([d((i - 0.5) / 200) * cos(W * (i - 0.5) / 200 + 0.7) / 200 for i in 1:n+2]); pushfirst!(cum, 0.0)
    tau(u) = (q = u * 200; i = floor(Int, q); u + cum[i+1] + (q - i) * (cum[i+2] - cum[i+1]))
    r = F.estimate(F.synth_music(secs, tau; vibrato=0.01, snr=30, seed=6), 11025.0); e = worst(r, d, 0.7, 33.78, secs)
    @printf("  depth %.2f%%->%.2f%% over a side: order %d, worst error %.4f%%\n", 100d(0), 100d(secs), length(r.model.c) - 1, 100e)
    @test r.reliable && e < 3e-4
end
