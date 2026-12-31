```@meta
CurrentModule = WowFilter
```

# Examples

## Correcting a whole album

This corrects every side of an album held as one folder of numbered tracks. The sides are found from
the audio, and each is written to a folder of its own:

```julia
using WowFilter

source = "C:/Music/My album"
output = "C:/Music/My album (dewowed)"

files = filter(endswith(".flac"), readdir(source; join = true))
album = only(detect_sides(files))
display(album)                          # check the sides before going on

for (k, tracks) in enumerate(album.sides)
    dewow_side(album.files[tracks], joinpath(output, "Side $('A' + k - 1)"))
end

isempty(WowFilter.FAULTS) ? println("No memory faults seen.") : foreach(println, WowFilter.FAULTS)
```

If you know the sides, give them yourself and leave out `detect_sides`:

```julia
dewow_side(files[1:6], joinpath(output, "Side A"))
dewow_side(files[7:12], joinpath(output, "Side B"))
```

Do this too when a side is found wrongly, such as when it fades to silence between tracks (see
[Finding sides](../reference/sides.md)).

A side with no reliable wow is not written, so its folder is missing from the output. Copy the original
tracks if you want a complete set.

## Correcting only the albums that need it

This goes through a music library, tests each album quickly, and lists those worth a closer look:

```julia
using WowFilter

for (folder, _, names) in walkdir("C:/Music")
    tracks = [joinpath(folder, n) for n in names if endswith(lowercase(n), ".flac")]
    isempty(tracks) && continue
    r = scan(tracks)
    r.verdict == :none || println(basename(folder), ": ", r.verdict, ", ", round(100r.depth; digits = 2), "% at ", round(r.rpm; digits = 2), " rpm")
end
```

A result for an album that was never on vinyl is a false alarm: see
[Wow is reported in music that has none](@ref).

## Plotting the wow across a side

The report holds the fitted model, so its depth can be drawn against time. This needs Plots.jl:

```julia
using WowFilter, Plots

r = analyse(files[1:6])
t = range(0, r.seconds; length = 200)
plot(t ./ 60, [100 * WowFilter.depth(r.model, u) for u in t];
     xlabel = "Minutes", ylabel = "Wow (% of speed)", legend = false)
```

For a hole that is off centre, the depth rises smoothly towards the end of the side, as
[The wow model](../reference/model.md) explains.
