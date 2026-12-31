```@meta
CurrentModule = WowFilter
```

# Overview and notation

This part of the manual sets out how WowFilter works, with the mathematics and the constants that the code uses. It
is written for readers who know some signal processing. None of it is needed to use the package.

## The method in outline

1. **Model.** The speed error of an off-centre record is a sinusoid at the platter's rate, whose
   amplitude and phase change slowly through the side. A polynomial with complex coefficients
   describes it. See [The wow model](model.md).
2. **Measure.** Spectral peaks are followed for 0.14 s at a time. A robust regression fits the model
   to the change in their log-frequency. The recording is corrected and measured again until the
   change is negligible. See [Measuring wow](measuring.md).
3. **Correct.** The original samples are interpolated once, at the times given by the inverse of the
   model's time map. See [Correcting wow](correcting.md).

Following spectral peaks and then resampling non-uniformly is the scheme that Czyzewski and others describe
[Czyzewski2004](@cite). They estimate a free-form pitch curve, for wow of any shape, and must then separate it from
vibrato. WowFilter fits only what an off-centre record can produce. That
restriction does the separating: vibrato and slides don't keep step with the platter.

## Where each part is

| Step | Source file | Main functions |
|:-----|:------------|:---------------|
| Model and time map | `src/model.jl` | [`WowModel`](@ref), [`true_time`](@ref), [`record_time`](@ref) |
| Measurement | `src/estimate.jl` | [`analysis_copy`](@ref), `find_links`, [`rate_scan`](@ref), [`estimate`](@ref) |
| Resampling | `src/resample.jl` | [`interp`](@ref), [`correct_range`](@ref) |
| Side detection | `src/sides.jl` | [`detect_sides`](@ref), [`scan`](@ref) |
| Checked reading and writing | `src/audio.jl` | [`load_audio`](@ref), [`save_audio`](@ref) |
| FLAC | `src/flac.jl`, `src/flac_encode.jl` | [`decode_flac`](@ref), [`flac_bytes`](@ref) |

## Notation

| Symbol | Meaning | In the code |
|:-------|:--------|:------------|
| ``u`` | time in the recording as transferred (s) | `u` |
| ``t`` | true (corrected) time (s) | `t` |
| ``W`` | angular rate of the platter (rad/s) | `W` |
| ``v(u)`` | speed of the groove relative to its average | `speed` |
| ``z(u)`` | complex depth of the wow: ``\lvert z\rvert`` is the depth, ``\arg z`` the phase | `_poly(m.c, …)` |
| ``c_k`` | polynomial coefficients of ``z`` | `c` |
| ``g(u)``, ``g_k`` | the same for the integral of the wow | `g` |
| ``s`` | time scaled to ``[-1, 1]`` over the recording | `s` |
| ``T`` | length of the recording (s) | `seconds` |
| ``\tau(u)`` | time map from recording to true time | `true_time` |
| ``\sigma`` | speed correction factor, usually 1 | `stretch` |
| ``f_s`` | sample rate (Hz) | `rate` |
