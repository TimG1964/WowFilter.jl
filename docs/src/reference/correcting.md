```@meta
CurrentModule = WowFilter
```

# Correcting wow

The corrected signal is the original, evaluated at new times. If ``x`` is the recording and ``\tau`` the
[time map](model.md), output sample ``n`` is

```math
\label{eq:resample}\tag{1}
y[n] = x\bigl(p_n\bigr), \qquad p_n = f_s\,\tau^{-1}\!\left(\frac{n}{f_s}\right),
```

where ``p_n`` is a position between the original samples. Each output sample is calculated once, directly from the
original samples. The refinement passes of the [measurement](measuring.md) work on a separate copy, so they
don't add to the error.

## Band-limited interpolation

The value between samples comes from a windowed sinc, tabulated and interpolated as Smith and Gossett
describe [Smith1984](@cite). With ``p = i_0 + \phi`` and ``0 \le \phi < 1``,

```math
\label{eq:interp}\tag{2}
x(p) = \sum_{i=-63}^{64} h(i - \phi)\, x[i_0 + i],
```

where ``h`` is a sinc with a Kaiser window [Kaiser1980](@cite),

```math
\label{eq:kaiser}\tag{3}
h(q) = \frac{\sin \pi q}{\pi q}\cdot
\frac{I_0\!\left(\beta\sqrt{1 - (q/64)^2}\right)}{I_0(\beta)}, \qquad \lvert q\rvert < 64, \quad \beta = 12.5,
```

and ``I_0`` is the modified Bessel function of the first kind of order zero. Samples beyond the ends of the
recording count as silence.

The 128 taps and ``\beta`` set the quality. By Kaiser's usual design formulas, the stop band is down by about
``\beta/0.1102 + 8.7 \approx 122`` dB, and the transition band is about 2.8 kHz wide at 44.1 kHz. Half
of that lies below 22.05 kHz, so the response is flat up to about 20.7 kHz.

**The table.** ``h`` is tabulated at ``P = 4096`` values of ``\phi``, and interpolated linearly between them. The error in a
coefficient is at most

```math
\label{eq:table}\tag{4}
\frac{1}{8P^2}\max\lvert h''\rvert \approx \frac{\pi^2/3}{8 \times 4096^2} \approx 2.5\times10^{-8},
```

or about ``-152`` dB. The [measured error](accuracy.md) of the whole interpolator is below ``-130`` dB up to 18 kHz.

At a whole-sample position (``\phi = 0``) the filter is exactly 1 at ``i = 0``. In a recording without wow, every sample is therefore
returned unchanged.

**Aliasing.** Where the correction speeds the sound up, content within a fraction ``d`` of the Nyquist
frequency could alias. For 1% wow at 44.1 kHz that means above about 21.8 kHz. The filter doesn't
move its cut-off to prevent this, as records carry next to nothing there.

## Output samples

The result is scaled by ``2^{b_{\text{out}} - b_{\text{in}}}``, rounded, and clipped to the range of the output. Clipped samples
are counted and reported.

At 24 bits no dither is added, because the rounding error is some 146 dB below a full-scale sine wave, far below the
noise of any record. 16-bit output has triangular dither [Lipshitz1992](@cite):

```math
\label{eq:dither}\tag{5}
y_{\text{out}}[n] = \operatorname{round}\bigl(y[n] + \delta_1 - \delta_2\bigr), \qquad \delta_1, \delta_2 \sim U(0, 1),
```

with ``y`` in units of the last bit. This makes the mean and the power of the error independent of the signal. Dither is
also added whenever the output has fewer bits than the input. It is left out if the wow is exactly zero and no bits are
lost.

The random numbers are seeded from the position in the output, so the same input always gives the same
file.

## Cutting tracks

A side is corrected as one signal. A join after ``j`` input samples moves to output sample

```math
\label{eq:cut}\tag{6}
j' = \operatorname{round}\bigl(f_s\,\tau(j / f_s)\bigr),
```

and the tracks are cut there. Interpolation at a join uses samples from both files, so tracks played
in turn give exactly the signal that a single file would.
