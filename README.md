# WowFilter.jl

[![CI][ci-img]][ci-url]
[![codecov][codecov-img]][codecov-url]
[![stable][docs-stable-img]][docs-stable-url]
[![dev][docs-dev-img]][docs-dev-url]
[![License][license-img]](LICENSE)

[ci-img]: https://img.shields.io/github/actions/workflow/status/TimG1964/WowFilter.jl/CI.yml?branch=master&event=push&style=flat-square&logo=githubactions&logoColor=white&labelColor=475569&label=CI
[ci-url]: https://github.com/TimG1964/WowFilter.jl/actions/workflows/CI.yml?query=branch%3Amaster
[codecov-img]: https://img.shields.io/codecov/c/github/TimG1964/WowFilter.jl/master?style=flat-square&logo=codecov&logoColor=white&labelColor=475569&label=codecov
[codecov-url]: https://codecov.io/gh/TimG1964/WowFilter.jl
[docs-stable-img]: https://img.shields.io/badge/docs-stable-16A34A?style=flat-square&logo=gitbook&logoColor=white&labelColor=475569
[docs-stable-url]: https://TimG1964.github.io/WowFilter.jl/stable
[docs-dev-img]: https://img.shields.io/badge/docs-dev-D97706?style=flat-square&logo=gitbook&logoColor=white&labelColor=475569
[docs-dev-url]: https://TimG1964.github.io/WowFilter.jl/dev
[license-img]: https://img.shields.io/badge/license-MIT-0284C7?style=flat-square&logo=readme&logoColor=white&labelColor=475569

Remove **wow**, the once-per-revolution pitch wobble of a record whose hole is off centre, from a
WAV or FLAC transfer. Originals are never changed.

## Features

- **Measures wow from the music itself**, with no reference tone. Vibrato and slides don't keep step
  with the platter, so they are told apart.
- **Corrects by resampling once.** There is no equalisation, gain change or noise reduction.
- **Handles whole sides.** One measurement is made for a side held as several tracks, and the
  corrected tracks still play without gaps.
- **Declines recordings without reliable wow**, unless told to go ahead.
- **Reads and writes WAV and FLAC** in pure Julia, and carries tags and pictures over.
- **Checks its work.** Files and calculations are verified, to guard against memory faults.

## Requirements

A 64-bit Julia, 1.10 or later, on Windows, macOS or Linux.

## Installation

```julia
using Pkg
Pkg.add(url = "https://github.com/TimG1964/WowFilter.jl")
```

## Example

```julia
using WowFilter

analyse("track.flac")                  # measure only; writes nothing
dewow("track.flac")                    # writes "track (dewowed).flac"

files = filter(endswith(".flac"), readdir("My album"; join = true))
album = only(detect_sides(files))      # which tracks form each side
dewow_side(album.files[album.sides[1]], "dewowed/Side A")
verify("dewowed/Side A")               # recheck the saved files later
```

A whole side gives a better measurement than separate tracks. Never mix sides: each has its own
offset.

See the [documentation](https://TimG1964.github.io/WowFilter.jl/dev) for a user guide, and a technical
reference that sets out the method and its mathematics.

## Limits

- Only wobble locked to the platter is removed, not tape wow, flutter or uneven motors.
- It needs some steady pitched sound. Solo speech or percussion may be declined.
- Each side must be one uninterrupted transfer at one platter speed.

## Source Code

The source code for this package is hosted at [https://github.com/TimG1964/WowFilter.jl](https://github.com/TimG1964/WowFilter.jl).

## Licence

The source code for the package **WowFilter.jl** is licensed under the [MIT License](LICENSE).

## Getting Help

If you're having any trouble, have any questions about this package
or want to ask for a new feature,
just open a new [issue](https://github.com/TimG1964/WowFilter.jl/issues).

## Contributing

Contributions are always welcome!

To contribute, fork the project on [GitHub](https://github.com/TimG1964/WowFilter.jl)
and send a Pull Request.
