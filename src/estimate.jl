# Wow estimation. Spectral peaks are followed over a short time; the change in
# log-frequency along each link is regressed on a once-per-revolution model.

const NFFT = 2048
const HOP = 256
const LAG = 6

"Mono copy at about 11 kHz. Returns (samples, rate)."
function analysis_copy(a::Audio)
    M = max(1, round(Int, a.rate / 11025)); H = 16M; nch = length(a.ch)
    h = [(q = m / M; (m == 0 ? 1.0 : sinpi(0.9q) / (0.9π * q)) * cospi(m / (2H + 2))^2) for m in -H:H]
    h ./= sum(h) * nch * 2.0^(a.bits - 1); n = length(a); y = zeros(cld(n, M))
    for ch in a.ch
        Threads.@threads for i in eachindex(y)
            c = (i - 1) * M + 1; v = 0.0
            if c > H && c + H <= n
                @inbounds @simd for k in 1:2H+1; v += h[k] * Float64(ch[c-H-1+k]); end
            else
                for k in max(1, H + 2 - c):min(2H + 1, n - c + H + 1); v += h[k] * ch[c-H-1+k]; end
            end
            y[i] += v
        end
    end
    y, a.rate / M
end

struct Links          # y = change in log-frequency between times t and t+dt
    y::Vector{Float64}
    t1::Vector{Float64}
    t2::Vector{Float64}
end

function _nearest(p, f)
    best = 0; lim = 0.006
    @inbounds for i in searchsortedfirst(p, f * 0.993):length(p)
        e = abs(log(p[i] / f)); e < lim && (lim = e; best = i)
        p[i] > f * 1.007 && break
    end
    best
end

# Apply `f` to consecutive parts of 1:n, one per task. Returns the results in order.
function _in_parts(f, n, tasks)
    c = clamp(tasks, 1, max(n, 1)); parts = [(k-1)*n÷c+1:k*n÷c for k in 1:c]
    c == 1 ? [f(parts[1])] : fetch.([Threads.@spawn f(r) for r in parts])
end

# The links don't depend on `tasks`, as each frame and each start of a link is worked out separately.
function find_links(x::Vector{Float64}, rate; tasks=Threads.nthreads())
    win = [0.5 - 0.5cospi(2k / NFFT) for k in 0:NFFT-1]; frames = 1:HOP:length(x)-NFFT
    P = Vector{Vector{Float64}}(undef, length(frames)); plan = plan_rfft(zeros(NFFT))
    _in_parts(length(frames), tasks) do part
        buf = zeros(NFFT); X = zeros(ComplexF64, NFFT ÷ 2 + 1); m = zeros(length(X))
        for j in part
            s = frames[j]
            @views buf .= x[s:s+NFFT-1] .* win; mul!(X, plan, buf)
            m .= 0.5 .* log.(abs2.(X) .+ 1e-24); top = maximum(m) - 5; pk = Float64[]
            if top > log(NFFT / 4 * 1e-5)            # ignore near-silence
                @inbounds for k in 20:NFFT÷2-2
                    if m[k] > top && m[k] > m[k-1] && m[k] >= m[k+1] && m[k] > m[k-3] + 1
                        d = 0.5 * (m[k-1] - m[k+1]) / (m[k-1] - 2m[k] + m[k+1])
                        push!(pk, (k - 1 + d) * rate / NFFT)
                    end
                end
            end
            P[j] = pk
        end
    end
    found = _in_parts(max(length(P) - LAG, 0), tasks) do part
        ys = Float64[]; ts = Float64[]           # new names, so each task has its own
        for j in part, f in P[j]
            g = f
            for l in 1:LAG
                q = _nearest(P[j+l], g); g = q == 0 ? 0.0 : P[j+l][q]; q == 0 && break
            end
            g > 0 && (push!(ys, log(g / f)); push!(ts, ((j - 1) * HOP + NFFT / 2) / rate))
        end
        ys, ts
    end
    y = reduce(vcat, first.(found)); t = reduce(vcat, last.(found))
    Links(y, t, t .+ LAG * HOP / rate)
end
Base.getindex(l::Links, k) = Links(l.y[k], l.t1[k], l.t2[k])

# Regressors: real/imaginary parts of each polynomial coefficient of z.
function _design(l::Links, W, mid, half, K)
    A = Matrix{Float64}(undef, length(l.y), 2(K + 1))
    for i in eachindex(l.y)
        s1, c1 = sincos(W * l.t1[i]); s2, c2 = sincos(W * l.t2[i])
        p1 = p2 = 1.0; q1 = (l.t1[i] - mid) / half; q2 = (l.t2[i] - mid) / half
        for k in 0:K
            A[i, 2k+1] = p2 * c2 - p1 * c1; A[i, 2k+2] = p1 * s1 - p2 * s2
            p1 *= q1; p2 *= q2
        end
    end
    A
end
_tukey(r, k) = abs(r) < k ? (1 - (r / k)^2)^2 : 0.0
_cut(r) = 4.685 * (1.4826 * median(abs.(r)) + 1e-7)
function _solve(A, y; its=15)
    k = _cut(y); r = y; b = zeros(size(A, 2))
    for it in 1:its
        w = _tukey.(r, k); wA = w .* A
        b = Symmetric(A' * wA) \ (wA' * y); r = y .- A * b
        it >= 3 && (k = _cut(r))
    end
    b, r, k
end
_complex(b) = [complex(b[i], b[i+1]) for i in 1:2:length(b)]

"Depth of a constant-depth fit at each platter rate in `rpms`."
function rate_scan(l::Links, rpms; maxpoints=40_000)
    q = l[1:max(1, length(l.y) ÷ maxpoints):length(l.y)]; w = _tukey.(q.y, _cut(q.y)); out = zeros(length(rpms))
    Threads.@threads for i in eachindex(rpms)
        A = _design(q, 2π * rpms[i] / 60, 0.0, 1.0, 0); wA = w .* A
        out[i] = abs(complex((Symmetric(A' * wA) \ (wA' * q.y))...))
    end
    out
end

# Smallest polynomial order that predicts held-out 40 s blocks significantly better.
function _choose_order(l::Links, W, mid, half, kmax)
    blk = floor.(Int, l.t1 ./ 40); ids = unique(blk); length(ids) < 6 && return 0
    k = _cut(l.y); rho(r) = 1 - (1 - min(1, (r / k)^2))^3
    loss = zeros(length(ids), kmax + 1); where_ = [findall(==(b), blk) for b in ids]
    for K in 0:kmax
        A = _design(l, W, mid, half, K)
        Threads.@threads for f in 0:4          # each fold fills its own rows of `loss`
            train = findall(b -> mod(b, 5) != f, blk); b, _, _ = _solve(A[train, :], l.y[train]; its=6)
            for (j, id) in enumerate(ids); mod(id, 5) == f || continue
                loss[j, K+1] = sum(rho, l.y[where_[j]] .- A[where_[j], :] * b)
            end
        end
    end
    best = 0
    for K in 1:kmax
        d = loss[:, best+1] .- loss[:, K+1]
        mean(d) > 2 * std(d) / sqrt(length(d)) && (best = K)
    end
    best
end

"""
What [`analyse`](@ref) found. It displays as a short summary; its fields are:

- `model`: the [`WowFilter.WowModel`](@ref), from which `WowFilter.rpm(r.model)` gives the platter
  speed and `WowFilter.depth(r.model, u)` the depth `u` seconds into the recording;
- `nominal`: the nominal speed asked for, in rpm;
- `seconds`: the length of the audio;
- `background`, `peak`: the depth found at unrelated rates, and at the platter's;
- `reliable`: whether `peak` is more than 5 times `background`;
- `residual`: the size of the last refinement (0.0001 is 0.01% of speed);
- `passes`, `links`: the number of passes made, and of tone measurements in the first.
"""
struct WowReport
    model::WowModel
    nominal::Float64
    seconds::Float64
    background::Float64       # typical depth found at unrelated rates
    peak::Float64             # depth found at the platter rate, first pass
    reliable::Bool
    residual::Float64         # size of the last refinement applied
    passes::Int
    links::Int
end

"""
Estimate wow from the low-rate copy `x`. `skip` lists time ranges (s) to leave
out of the fit, for testing predictions on unseen music.
"""
function estimate(x::Vector{Float64}, rate; rpm=100 / 3, order=nothing, skip=(), maxpasses=6, progress=(a, b, c) -> nothing)
    secs = length(x) / rate; mid = half = secs / 2; T = sinc_table()
    keep(l) = isempty(skip) ? l : l[[i for i in eachindex(l.y) if !any(s -> s[1] - 0.2 <= l.t1[i] <= s[2], skip)]]
    l0 = keep(find_links(x, rate)); length(l0.y) < 200 && error("too few steady tones to measure wow")
    near = rpm*0.96:min(0.02, 6 / secs):rpm*1.04; S = rate_scan(l0, near); r0 = near[argmax(S)]
    far = [r for r in range(0.6rpm, 2.9rpm; length=300) if all(h -> abs(r / (h * rpm) - 1) > 0.07, 1:2)]
    bg = median(rate_scan(l0, far)); pk = maximum(S); reliable = pk > 5bg
    st = step(near); fine = range(r0 - st, r0 + st; length=41)     # refine the platter rate
    r0 = fine[argmax(rate_scan(l0, fine; maxpoints=150_000))]
    W = 2π * r0 / 60; c = zeros(ComplexF64, 1); K = something(order, 0); passes = 0; res = pk
    kmax = clamp(floor(Int, secs / 150), 0, 5)
    for p in 1:maxpasses
        progress(:measuring, (p - 1) / maxpasses, p)
        m = WowModel(W, mid, half, c)
        l = p == 1 ? l0 : find_links(correct(x, rate, m, T), rate)
        # express link times on the recording's clock, where the model lives
        p > 1 && (l = keep(Links(l.y, record_time.(Ref(m), l.t1), record_time.(Ref(m), l.t2))))
        order === nothing && p <= 3 && (K = max(K, _choose_order(l, W, mid, half, kmax)))
        b, _, _ = _solve(_design(l, W, mid, half, K), l.y); dc = _complex(b)
        dm = WowModel(W, mid, half, dc); res = maximum(depth(dm, u) for u in range(0, secs; length=50))
        n = max(length(c), length(dc)); c = [get(c, i, 0im) + get(dc, i, 0im) for i in 1:n]; passes = p
        if K == 0 && p > 1               # a drift in phase means the platter rate is slightly off
            b1, _, _ = _solve(_design(l, W, mid, half, 1), l.y); d1 = _complex(b1)[2]
            dW = imag(d1 * conj(c[1])) / abs2(c[1]) / half
            if abs(dW * half) < 0.5
                W += dW; c .*= cis(-dW * mid); res = max(res, abs(dW) * half * abs(c[1]))
            end
        end
        res < 1e-4 && break          # the last, tiny correction is applied too
    end
    progress(:measuring, 1.0, passes)
    WowReport(WowModel(W, mid, half, c), rpm, secs, bg, pk, reliable, res, passes, length(l0.y))
end

"Constant-depth wow measured in each window of `win` seconds, at the model's rate."
function measure(x::Vector{Float64}, rate, W; win=30.0)
    l = find_links(x, rate); out = NamedTuple[]
    for s in 0:win:length(x)/rate-win/2
        k = findall(t -> s <= t < s + win, l.t1); length(k) < 300 && continue
        b, _, _ = _solve(_design(l[k], W, 0.0, 1.0, 0), l.y[k]); z = _complex(b)[1]
        push!(out, (t=s, depth=abs(z), z=z, n=length(k)))
    end
    out
end
