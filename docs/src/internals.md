```@meta
CurrentModule = WowFilter
```

# Internals

These are not exported and may change between versions. They are listed for readers of the
[technical reference](reference/overview.md) and of the source.

```@index
Pages = ["internals.md"]
```

## The wow model

```@docs
WowModel
true_time
record_time
```

## Measuring

```@docs
analysis_copy
rate_scan
estimate
measure
```

## Resampling

```@docs
interp
correct
correct_range
```

## Audio files

```@docs
Audio
load_audio
save_audio
decode_flac
flac_bytes
FAULTS
track_order
```

## Synthetic music

```@docs
synth_music
sine_wow
```
