```@meta
CurrentModule = WowFilter
```

# Reading the report

[`analyse`](@ref), [`dewow`](@ref) and [`dewow_side`](@ref) return a [`WowReport`](@ref), which prints
as four lines. An illustration:

```text
Wow at 33.500 rpm (nominal 33.333): reliable
  peak speed error  0.550% at start, 0.760% middle, 1.210% end
  stands 45.0x above background; 3 passes, the last changing the wow by 0.0060%
  average speed +0.50% (+9 cents if the turntable caused it)
```

**Wow at … rpm.** The speed at which the platter really turned during the transfer, and whether a
reliable wobble was found at that speed. Only a reliable result is corrected, unless you give
`force = true`.

**Peak speed error.** How far the speed swings each way from its average, at the start, middle and end of the
audio. It normally grows through a side, because the same offset matters more on the smaller inner
grooves.

As a guide to size, the pitch swings by about 17 cents (hundredths of a semitone) each way for every
1% of speed error:

| Peak speed error | Pitch swing each way | Offset at the outer edge (146 mm) | Offset near the label (60 mm) |
|---:|---:|---:|---:|
| 0.1% | 1.7 cents | 0.15 mm | 0.06 mm |
| 0.3% | 5.2 cents | 0.44 mm | 0.18 mm |
| 1% | 17 cents | 1.5 mm | 0.6 mm |
| 2% | 34 cents | 2.9 mm | 1.2 mm |

**Stands … above background.** The wobble found at the platter's speed, compared with what is found at
unrelated speeds. It must be over 5 to be reliable.

**Passes.** The wow is corrected and measured again until almost nothing more is found. The last
change shows how well this settled. It should be a few hundredths of a percent or less.

**Average speed.** How far the platter was from the nominal speed. It is corrected only with
`fix_speed = true`. In a report that is not reliable, this and the platter speed mean nothing.

## Using the numbers

```julia
r = analyse("track.flac")
r.reliable                          # true or false
WowFilter.rpm(r.model)              # platter speed
100 * WowFilter.depth(r.model, 60)  # peak speed error in %, one minute in
```
