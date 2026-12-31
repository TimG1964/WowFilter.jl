```@meta
CurrentModule = WowFilter
```

# Accuracy

These figures come from the package's own tests, which use synthetic signals because only then is the right answer
known exactly. The tests fail if a limit given here is passed.

## Resampling

Sine waves were given 1.5% wow at 33.78 rpm by formula, corrected with the true model, and compared with the original
sine waves. The error is relative to the tone.

| Frequency (Hz) | Error (dB) |
|---:|---:|
| 50 | -140 |
| 440 | -143 |
| 3,000 | -142 |
| 10,000 | -141 |
| 15,000 | -137 |
| 18,000 | -131 |
| 20,000 | -125 |

The limit in the tests is -120 dB up to 18 kHz. For comparison, the rounding error of 16-bit audio is about -98 dB.

## Measuring

The test music has four voices with up to 1% vibrato, lasts 2 minutes, and has added noise at 20 or 40 dB below the
music. The platter turns at 33.78 rpm. Four different pieces were used at each setting. The error is the largest
difference between the true and fitted wow anywhere in the recording, as a complex number, so it includes errors of phase
and rate as well as depth.

| True wow | Worst error, noise at -20 dB | Worst error, noise at -40 dB | Times background | Verdict |
|---:|---:|---:|---:|:---|
| none | 0.014% | 0.009% | 1.6 to 4.0 | declined |
| 0.1% | 0.015% | 0.010% | 23 to 29 | reliable |
| 0.3% | 0.015% | 0.011% | 44 to 54 | reliable |
| 1% | 0.016% | 0.011% | 68 to 82 | reliable |
| 2% | 0.013% | 0.009% | 74 to 91 | reliable |

The verdict was the same for all four pieces at both noise levels. A recording is reliable above 5 times background.

The limit in the tests is 0.03% of speed, or half a cent.

Other speeds and a changing depth:

| Test | Error (% of speed) |
|:-----|---:|
| 0.8% wow at 45.4 rpm (nominal 45) | 0.009 |
| 0.8% wow at 77.6 rpm (nominal 78.26) | 0.004 |
| 0.8% wow at 33.0 rpm (nominal 33⅓) | 0.015 |
| 15-minute side, depth growing from 0.55% to 1.21% | 0.027 |

## What these figures don't cover

Real records also have surface noise, clicks, warps and less regular music, so expect somewhat larger errors than
these. The best check on a real side is to measure the corrected files again with [`analyse`](@ref), and to listen.

## Running the tests

```julia
using Pkg
Pkg.test("WowFilter")
```

They take several minutes. From a copy of the source, `sh test/run_parallel.sh` followed by the names of test groups runs
those groups at the same time. The names are at the top of `test/runtests.jl`.
