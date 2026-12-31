```@meta
CurrentModule = WowFilter
```

# Finding sides

[`detect_sides`](@ref) decides which tracks belong to one unbroken transfer. It looks at the audio on
each side of every join: if a side was recorded in one go and cut afterwards, the waveform carries on
across the cut.

## Predicting across a join

Let ``a_1, \dots, a_n`` be the last samples of one file (up to 4000), and ``b_1, b_2, \dots`` the first of the next. A linear
predictor of order 24 is fitted to ``a`` by least squares:

```math
\label{eq:lp}\tag{1}
\hat a_i = \sum_{j=1}^{24} \gamma_j\, a_{i-j}, \qquad
\gamma = (G + \lambda I)^{-1} A^{\mathsf T} a, \qquad G = A^{\mathsf T}A,
\qquad \lambda = 10^{-6}\,\frac{\operatorname{tr} G}{24} + 10^{-9},
```

where the rows of ``A`` hold the 24 samples before each ``a_i``. The small ``\lambda`` keeps the solution stable in
very tonal or silent passages.

The predictor is then used on the first sample of the next file. The *score* compares its error with the usual
error ``\sigma_a`` inside the file:

```math
\label{eq:score}\tag{2}
S = \frac{\lvert b_1 - \hat b_1\rvert}{\sigma_a + \tfrac12}.
```

Samples are scaled to 16-bit units, so the ``\tfrac12`` is half of one 16-bit step. It stops digital silence from giving
huge scores. The same is done backwards in time, from the second file to the first, and for each channel. The largest score counts.

In a quiet passage *any* join predicts well, so a low score proves nothing. The *power* is the score that an unrelated
join would typically have, from the root-mean-square level ``\ell`` of the 200 samples on each side:

```math
\label{eq:power}\tag{3}
P = \frac{\ell}{\sigma_a + \tfrac12}.
```

| Verdict | Condition |
|:--------|:----------|
| `:break` | ``S > 20``, or the files have different formats |
| `:continuous` | ``S < 5`` and ``P > 12`` |
| `:unsure` | anything else |

Only the first and last 4096 samples of each file are needed. In a large FLAC file these are found without
decoding the rest.

## From joins to sides

A side ends at every definite break. If a side is then longer than 35 minutes, more than an LP side normally
holds, it is split at the unsure join nearest its middle, and this is repeated as needed. A warning says that the length
alone decided it.

An unsure join is otherwise taken as continuous. A gap of true silence between two sides is therefore the
usual reason for a wrong result.

## A check while correcting

[`dewow_side`](@ref) has a simpler test of its own, whichever way the files were chosen. It warns if the step in the
waveform at a join is over twice the largest within 200 samples of it.
