```@meta
CurrentModule = WowFilter
```

# WowFilter.jl

Remove **wow**, the once-per-revolution pitch wobble of a record whose hole is off centre, from a
WAV or FLAC transfer.

A record pressed or punched slightly off centre swings from side to side as it turns, so the
groove passes the stylus a little faster, then a little slower, on every revolution. Held notes on a
piano or a flute waver about once every two seconds. WowFilter measures that wobble from the music itself and
undoes it.

- **No reference is needed.** The wow is found from the steady tones in the recording.
- **Only the timing changes.** The samples are resampled once along the corrected time scale.
  There is no equalisation, gain change or noise reduction.
- **It declines when unsure.** A recording without reliable wow is left alone, unless you insist.
- **Originals are never changed.** Corrected copies are new files, with tags and pictures carried over.
- **Every result is checked.** Files are verified as they are read, calculated and written.

## Installation

```julia
using Pkg
Pkg.add(url = "https://github.com/TimG1964/WowFilter.jl")
```

WowFilter needs a 64-bit Julia, 1.10 or later. It runs faster with more than one thread, so start
Julia with `julia -t auto`.

## A first look

```julia
using WowFilter

analyse("track.flac")          # measure only; writes nothing
dewow("track.flac")            # writes "track (dewowed).flac"

side = ["01 First.flac", "02 Second.flac", "03 Third.flac"]
dewow_side(side, "dewowed")    # one record side, still gapless
```

## Where to go next

| I want to… | Where to look |
|:-----------|:--------------|
| try it on a made-up recording | [Tutorial](guide/tutorial.md) |
| do one particular thing | [Cookbook](guide/cookbook.md) |
| correct a whole album | [Examples](guide/examples.md) |
| understand what `analyse` prints | [Reading the report](guide/report.md) |
| know which files and tags are supported | [Files, formats and tags](guide/files.md) |
| find out why nothing was written | [Limits and troubleshooting](guide/troubleshooting.md) |
| know how it works, with the mathematics | [Technical reference](reference/overview.md) |
| look up a function | [API reference](api.md) |
