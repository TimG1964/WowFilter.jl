```@meta
CurrentModule = WowFilter
```

# Cookbook

Short answers to common questions, each with the code to do it. All of them need `using WowFilter`.

## Measuring

### How do I check whether an album has wow?

```julia
files = filter(endswith(".flac"), readdir("My album"; join = true))
scan(files)
```

[`scan`](@ref) tests up to three of the longer tracks and gives a `verdict` of `:wow`, `:possible` or
`:none`. It is a quick guide. Use [`analyse`](@ref) on a whole side for a proper measurement.

### How do I measure a side without writing anything?

```julia
analyse(files[1:6])
```

Give the files in playing order. Never mix sides: each side has its own offset.

### How do I measure a 45 or a 78?

```julia
analyse("single.flac"; rpm = 45)
dewow("shellac.wav"; rpm = 78.26)
```

`rpm` is the nominal speed. The true speed is searched for within 4% of it.

## Correcting

### How do I correct one file?

```julia
dewow("track.flac")                     # writes "track (dewowed).flac"
dewow("track.flac", "fixed.flac")       # or choose the name
```

### How do I correct a side held as several tracks?

```julia
dewow_side(files[1:6], "dewowed/Side A")
```

One wow model is fitted to the whole side. The tracks are cut at the same points in the music as
before, so they still play without gaps.

### How do I join a side into one file?

```julia
dewow_side(files[1:6], "dewowed"; whole = "Side A")
```

The file is titled with the album's name and `Side A`, and keeps the tags that all its tracks share. For a
different title, add `label = "Side one"`.

### How do I change between WAV and FLAC?

```julia
dewow("track.flac"; format = :wav)
dewow("track.wav", "fixed.flac")        # the name can choose it too
```

Both formats hold exactly the same sound.

### How do I get 16-bit files?

```julia
dewow("track.flac"; bits = 16)
```

The default is 24 bits. 16-bit output is dithered.

### How do I correct the average speed too?

```julia
dewow_side(files, "dewowed"; fix_speed = true)
```

If the report says the platter turned at 33.6 rpm, this also slows the recording by 0.8%, to 33⅓. It
assumes that your turntable was off speed. If the *cutting* lathe was, leave it out. The wow alone can't
show which.

### How do I replace files I made earlier?

```julia
dewow_side(files, "dewowed"; overwrite = true)
```

Without it, an existing file is an error. An input file is never overwritten, even with it.

### How do I correct a recording that was declined?

```julia
dewow("track.flac"; force = true)
```

First read [Nothing was written](@ref), because the usual reason is that there is no wow.

## Sides and albums

### How do I find the sides of an album?

```julia
album = only(detect_sides(files))      # one album for each folder
album.sides                            # such as [1:6, 7:12]
album.files[album.sides[1]]            # the first side's files, in playing order
album.warnings
```

Files are ordered by the numbers at the start of their names. `order = :tag` follows the track tags,
and `order = :given` keeps your order.

### How do I read a file's length, format and tags?

```julia
p = probe("track.flac")
p.seconds, p.rate, p.bits, p.tags["TITLE"]
```

Only the header is read, so this is quick.

## Following and checking the work

### How do I show progress?

```julia
dewow("track.flac"; progress = (stage, fraction, info) -> println(stage, " ", round(Int, 100fraction), "%"))
```

`stage` is `:reading`, `:measuring`, `:correcting`, `:writing`, `:done` or `:checking`.

### How do I check files I wrote earlier?

```julia
verify("dewowed/Side A")
```

This is most useful after a restart, when the files really are read from the disk.
