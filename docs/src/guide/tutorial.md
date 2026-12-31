```@meta
CurrentModule = WowFilter
```

# Tutorial

This tutorial makes a short recording with a known amount of wow, measures it, corrects it and
checks the result. Run the examples in order, in one Julia session. The files are written to the
current directory (`pwd()`). The output shown is what the code printed when this page was built.

```@setup tutorial
dir = mktempdir()
```

## A recording to work with

WowFilter's tests use synthetic music: four voices with vibrato and a little noise. The functions that
make it are internal, but they are handy here because the right answer is known. This makes one
minute with 1% wow, as if from a record turning at 33.5 rpm, and saves it as two gapless tracks:

```@example tutorial
cd(dir) # hide
using WowFilter
using WowFilter: Audio, save_audio, sine_wow, synth_music

x = synth_music(60, sine_wow(0.01, 0.3, 33.5); rate = 44100, vibrato = 0.01)
samples = round.(Int32, 32000 .* x)
half = length(samples) ÷ 2

track(range, title) = Audio([samples[range]], 44100, 16, Dict("TITLE" => title))
save_audio("01 First.flac", track(1:half, "First"))
save_audio("02 Second.flac", track(half+1:length(samples), "Second"))
readdir()
```

With a recording of your own, start at the next step.

## Do the files belong together?

A whole side gives a better measurement than separate tracks, but the tracks must be one unbroken
transfer. [`detect_sides`](@ref) finds out by checking whether the sound carries on across each
join:

```@example tutorial
cd(dir) # hide
files = ["01 First.flac", "02 Second.flac"]
album = only(detect_sides(files))
album.sides
```

Tracks 1 to 2 are one side.

## Measuring the wow

[`analyse`](@ref) measures without writing anything:

```@example tutorial
cd(dir) # hide
report = analyse(files)
```

The platter speed and the 1% depth are both recovered. [Reading the report](report.md) explains each line.

## Correcting it

[`dewow_side`](@ref) measures the side, then writes a corrected copy of each track to a new folder:

```@example tutorial
cd(dir) # hide
dewow_side(files, "dewowed")
nothing # hide
```

For a single file, use [`dewow`](@ref), which writes `track (dewowed).flac` beside `track.flac`.

## Checking the result

Measure the corrected files. What is left is far too small to hear, and is not reliable wow:

```@example tutorial
cd(dir) # hide
analyse(joinpath.("dewowed", files))
```

The speeds in an unreliable report mean nothing, because there is no wobble to time the platter by.

The output folder also holds `checksums.sha256`, so [`verify`](@ref) can check at any time that the files
are still as they were written:

```@example tutorial
cd(dir) # hide
verify("dewowed")
```

Last, listen to both versions of a passage with held notes.
