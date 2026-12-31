```@meta
CurrentModule = WowFilter
```

# Measuring wow

[`estimate`](@ref) finds the platter rate ``W`` and the coefficients ``c_k`` of [the wow model](model.md) from
the music. No reference tone is needed.

## The analysis copy

The channels are averaged and reduced to about 11 kHz by a whole-number factor
``M = \operatorname{round}(f_s / 11025)``. The low-pass filter ([`analysis_copy`](@ref)) is a sinc with a cosine-squared window:

```math
\label{eq:decimate}\tag{1}
h_m \propto \operatorname{sinc}\!\left(\frac{0.9\,m}{M}\right)\cos^2\!\left(\frac{\pi m}{2(H+1)}\right),
\qquad \lvert m\rvert \le H = 16M,
```

where ``\operatorname{sinc}x = \sin(\pi x)/(\pi x)``. Its cut-off is 0.9 of the new Nyquist frequency, or about 5 kHz. Most
steady tones lie below that, and the smaller copy makes the analysis much faster. It is used only for
measuring. The correction always works on the original samples.

## Following tones

Tones are found and linked in the manner of McAulay and Quatieri [McAulay1986](@cite), as also used for wow by
Czyzewski and others [Czyzewski2004](@cite).

**Peaks.** The signal is cut into frames of ``N = 2048`` samples (0.19 s), every 256 samples (23 ms).
Each has a Hann window applied and is transformed by FFTW [Frigo2005](@cite). A bin ``j`` of the log-magnitude spectrum ``m_j = \ln\lvert X_j\rvert`` is
a peak if it is

- a local maximum;
- within 5 nepers (43 dB) of the strongest bin in the frame;
- more than 1 neper (8.7 dB) above the bin three below it; and
- between about 100 Hz and 5.5 kHz.

Near-silent frames are skipped. The frequency is refined by a parabola through the three bins about the peak:

```math
\label{eq:parabola}\tag{2}
\hat f = \frac{f_a}{N}\left(j + \frac12\,\frac{m_{j-1} - m_{j+1}}{m_{j-1} - 2m_j + m_{j+1}}\right),
```

with ``f_a`` the rate of the analysis copy. A Hann window's main lobe is close to a parabola in log-magnitude,
so this is accurate to a small fraction of a bin.

**Links.** Each peak is followed through the next 6 frames. At each step it goes to the nearest peak in
log-frequency, which must be within 0.6%. If there is none, the peak is dropped. A peak that survives all 6
steps gives one *link*: the change in its log-frequency

```math
\label{eq:link}\tag{3}
y = \ln\frac{\hat f(u_2)}{\hat f(u_1)}, \qquad u_2 - u_1 = \Delta = \frac{6 \times 256}{f_a} \approx 0.139\ \text{s}.
```

A side gives hundreds of thousands of links. Using *changes* over a short time, rather than frequencies,
has two benefits: the pitch of the note doesn't matter, and nothing has to be followed for long.

## The regression

A steady tone changes only by the wow. From equation (4) of [the model](model.md), and as ``\ln(1+x) \approx x``,

```math
\label{eq:regress}\tag{4}
y_i = \operatorname{Re}\!\left[z(u_{2i})\,e^{iWu_{2i}}\right] - \operatorname{Re}\!\left[z(u_{1i})\,e^{iWu_{1i}}\right] + \varepsilon_i .
```

With ``c_k = a_k + ib_k`` this is linear in the unknowns, ``y = A\beta + \varepsilon``. Column by column,

```math
\label{eq:design}\tag{5}
\begin{aligned}
A_{i,2k+1} &= s_{2i}^k\cos Wu_{2i} - s_{1i}^k\cos Wu_{1i}, \\
A_{i,2k+2} &= s_{1i}^k\sin Wu_{1i} - s_{2i}^k\sin Wu_{2i},
\end{aligned}
\qquad \beta = (a_0, b_0, a_1, b_1, \dots)^{\mathsf T}.
```

For constant depth, the difference over ``\Delta`` is a sinusoid with ``2\sin(W\Delta/2) \approx 0.48`` times the depth of the wow, at
33⅓ rpm.

The errors ``\varepsilon_i`` are far from normal. Most are small, but vibrato, slides and links between
different notes give large ones. The fit is therefore robust. It minimises Tukey's biweight loss
[Beaton1974](@cite) by iteratively reweighted least squares [Holland1977](@cite), repeating

```math
\label{eq:irls}\tag{6}
\beta \leftarrow \left(A^{\mathsf T} \Omega A\right)^{-1} A^{\mathsf T} \Omega\, y, \qquad
\Omega = \operatorname{diag}\bigl(w(r_i)\bigr), \qquad
w(r) = \begin{cases}\left[1 - (r/\kappa)^2\right]^2 & \lvert r\rvert < \kappa\\ 0 & \text{otherwise,}\end{cases}
```

with ``r = y - A\beta``. The cut-off follows the spread of the residuals, measured by their median:

```math
\label{eq:cut}\tag{7}
\kappa = 4.685 \times 1.4826\, \operatorname{median}_i \lvert r_i\rvert .
```

The factor 1.4826 turns a median absolute deviation into a standard deviation for normal errors, and 4.685 is the usual
constant that keeps 95% efficiency in that case. Links further out than ``\kappa`` have no influence at all.
There are 15 iterations, starting from ``\beta = 0``.

![Change in pitch of each tracked tone against platter angle, in synthetic music with 1% wow and vibrato. Most points lie along a sinusoid, with others scattered widely, and the robust fit follows the sinusoid.](../images/regression.svg)

*Synthetic music with 1% wow and vibrato, first pass. The points off the curve are vibrato and note changes, which the
fit ignores.*

## Finding the platter rate

``W`` enters the model non-linearly, so it is searched for. For a trial rate, one weighted step of the
regression with ``K = 0`` gives a depth ``D(W)`` ([`rate_scan`](@ref)). The search covers 4% either side of the nominal
speed, in steps of ``\min(0.02, 6/T)`` rpm. A step of ``6/T`` rpm changes the phase by 0.63 rad over the whole recording, so
the peak can't be missed. A finer scan about the best rate, 20 times closer, then refines it.

![Depth found at each trial rate, in synthetic music. With 0.3% wow there is a sharp peak at 33.5 rpm. Without wow there is only a low background.](../images/rate-scan.svg)

A single step underestimates the depth: the peak in the figure is 0.22% for a true wow of 0.3%. That doesn't matter here, because the
scan only compares rates. The depth itself comes from the full regression.

**The reliability test.** The same scan at 300 rates from 0.6 to 2.9 times nominal shows how much the music itself
gives where no wow can be. Rates within 7% of the nominal rate, or of twice it, are left out. The wow is *reliable* if

```math
\label{eq:reliable}\tag{8}
\max_{W\ \text{near nominal}} D(W) > 5 \times \operatorname{median}_{W\ \text{elsewhere}} D(W).
```

## Choosing the order

A higher order ``K`` always fits the data better, so it is chosen by prediction. The links are divided into blocks of 40 s,
and the blocks into five groups. Each group is predicted from a fit to the other four, and block ``b`` has the
loss

```math
\label{eq:cv}\tag{9}
L_b(K) = \sum_{i \in b} \left(1 - \left[1 - \min\bigl(1, (r_i/\kappa)^2\bigr)\right]^3\right).
```

Starting from ``K = 0``, a higher order replaces the best so far only if it is better by more than two standard
errors: with ``\delta_b = L_b(K_{\text{best}}) - L_b(K)`` over ``B`` blocks,

```math
\label{eq:se}\tag{10}
\bar\delta > 2\,\operatorname{sd}(\delta)/\sqrt{B}.
```

At most one order is allowed for every 150 s of audio, up to 5. Recordings with links in fewer than 6 blocks
get constant depth.

## Refinement

The first fit falls short. In the first figure above it gives 0.91% for a true wow of 1%. Among the reasons, ``\ln(1+x) \approx x`` is approximate and the wow blurs the
spectral peaks it is measured from. So the analysis copy is corrected with the current model, new links are found in it, and
their times are mapped back to the recording by [`record_time`](@ref). Fitting these gives a further correction
``\delta c_k``, and

```math
c_k \leftarrow c_k + \delta c_k .
```

This stops when the largest depth of the correction is below ``10^{-4}`` (0.01% of speed), or after 6 passes. As what remains gets
smaller, so do the errors in measuring it.

If the depth is constant (``K = 0``), a small error ``\delta W`` in the rate would show as a phase that drifts. A linear fit to
what remains, with coefficients ``c'_0`` and ``c'_1``, reveals it:

```math
\label{eq:dw}\tag{11}
c_0\,e^{i\,\delta W (u - T/2)} \approx c_0 + i\,\delta W\,h\,c_0\,s
\quad\Longrightarrow\quad
\delta W = \frac{\operatorname{Im}(c'_1\,\overline{c_0})}{h\,\lvert c_0\rvert^2}.
```

``W`` is then adjusted, with ``c_0`` turned to keep the phase at the middle of the recording. With ``K \ge 1`` the
polynomial absorbs such a drift itself.

## The quick scan

[`scan`](@ref) makes only the rate search and the reliability test, on up to three of an album's longer tracks. The verdict
is `:wow` if at least two pass and their rates agree within 0.15 rpm, or if the only track tested passes. It is
`:possible` if any other track passes, and `:none` if none does.
