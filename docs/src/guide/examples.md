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

## Finding the albums that need correcting

[`scan_library`](@ref) goes through a music library, such as one of artist folders holding album folders, and
puts the albums with the worst wow first:

```julia
using WowFilter

found = scan_library("C:/Music"; progress = (_, f, folder) -> println(round(Int, 100f), "%  ", folder))
for r in found
    r.verdict == :none && continue
    println(rpad(r.verdict, 10), round(100r.depth; digits = 2), "%  ", r.agree, "/", r.measured, " tracks  ", r.folder)
    foreach(n -> println("    ", n), r.notes)
end
```

The depth is that of the album's worst track. An album is screened from three tracks, and measured in
full only if one of them shows wow, so albums without wow take less time.

The library can hold albums from CD too. A result for an album that was never on vinyl is a false
alarm: see [Wow is reported in music that has none](@ref). Be suspicious when few of the tracks agree.

## Correcting the worst albums in a library

This script scans a library, then corrects every `:wow` album with at least `mindepth` of wow. The copies
go below `outdir`, in the same artist and album folders as the originals. Save it as a file, set the
folders at the top, and run it with `julia -t auto`:

```julia
using WowFilter

root     = "C:/Music"
outdir   = "C:/Music dewowed"     # must not be inside root
mindepth = 0.003                  # correct albums with at least this much wow (0.003 is 0.3%)
rpm      = 100 / 3

inside(p, dir) = first(splitpath(relpath(abspath(p), abspath(dir)))) != ".." && splitdrive(abspath(p))[1] == splitdrive(abspath(dir))[1]
inside(outdir, root) && error("outdir must not be inside root")
chosen(r) = r.verdict == :wow && r.depth >= mindepth             # the albums to correct
percent(x) = string(round(100x; digits = 2), "%")

found = scan_library(root; rpm, progress = (_, f, folder) -> println(round(Int, 100f), "%  ", folder))
println("\nAlbums with wow (* = to be corrected):")
for r in found
    r.verdict == :none && continue
    println(chosen(r) ? "* " : "  ", rpad(r.verdict, 10), percent(r.depth), "  ", r.agree, "/", r.measured, " tracks  ", r.folder)
    foreach(n -> println("      ", n), r.notes)
end

written = String[]; problems = String[]
for r in filter(chosen, found)
    println("\n=== ", r.folder)
    out = normpath(joinpath(outdir, relpath(r.folder, root)))      # same artist/album folders as in root
    try
        files = filter(f -> lowercase(splitext(f)[2]) in (".wav", ".flac"), readdir(r.folder; join = true))
        album = only(detect_sides(files))
        foreach(w -> push!(problems, "$(r.folder): $w"), album.warnings)
        # Each side, or run of tracks between breaks, has its own wow.
        for s in album.sides
            tracks = album.files[s]; outputs = joinpath.(out, basename.(tracks))
            label = "$(r.folder), $(basename(first(tracks))) to $(basename(last(tracks)))"
            if all(isfile, outputs)
                println("Already done: ", label); continue
            end
            try
                rep = dewow_side(tracks, out; rpm, overwrite = true)
                if !rep.reliable
                    push!(problems, "$label: no reliable wow, not written"); continue
                end
                append!(written, outputs)
                # Wow left in a track suggests a jump that changed its timing.
                for f in outputs
                    q = scan([f]; rpm)
                    q.verdict != :none && q.depth >= 0.001 && push!(problems, "$f: $(percent(q.depth)) wow remains, please check")
                end
            catch e
                e isa InterruptException && rethrow()
                push!(problems, "$label: $(sprint(showerror, e))")
            end
        end
    catch e
        e isa InterruptException && rethrow()
        push!(problems, "$(r.folder): $(sprint(showerror, e))")
    end
end

println("\nWrote ", length(written), " corrected tracks under ", outdir)
isempty(problems) || println("\nTo check:")
foreach(p -> println("  ", p), problems)
```

It ends with a list of anything to check. Wow that remains in a track often means a jump with audio
missing, which changes the timing of the wow. Split the track there, or keep the original.

Run again, the script skips sides already written, though it scans the library again and doesn't repeat the
earlier warnings. Set `mindepth = 1` to see the list without correcting anything.

Sides with no reliable wow are listed but not written, and separate files such as cover pictures aren't copied.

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
