```@meta
CurrentModule = WowFilter
```

# Files, formats and tags

## What can be read and written

| | Read | Written |
|:--|:-----|:--------|
| **WAV** | 16, 24 or 32-bit integer, or 32-bit float up to full scale | 16 or 24-bit integer |
| **FLAC** | integer samples; 16 and 24-bit are tested | 16 or 24-bit |

Mono, stereo and multichannel files are accepted, at any usual sample rate. All the files of a side must have
the same rate, word length and number of channels. The output has the input's sample rate. No other
program is needed, as WowFilter reads and writes both formats itself.

A WAV file can't be larger than 4 GB. Use FLAC for anything longer.

## Choosing the output

By default WAV gives WAV and FLAC gives FLAC. `format = :wav` or `format = :flac` chooses the other, and so
does an output name ending in `.wav` or `.flac`.

Output is 24-bit unless you ask for `bits = 16`. Resampling makes values that fall between the
original 16-bit steps, and 24 bits keep them.

## Tags and pictures

- **FLAC to FLAC:** every tag and picture is kept.
- **FLAC to WAV:** they are written to an ID3v2.4 chunk. The basic tags also go in a `LIST/INFO` chunk,
  for programs that read only that. A picture's stored width and height are not kept, but the
  picture itself is unchanged.
- **WAV input:** tags are read from either kind of chunk.
- **FLAC input with ID3 tags:** some programs add these before or after the FLAC data. They are skipped, and only
  the FLAC tags are used.
- **One file for a side:** the tags shared by all its tracks are kept, along with the first track's pictures. Track titles,
  numbers and the like are left out.

ReplayGain and similar tags are copied as they were. Correcting wow hardly changes loudness, so they stay
valid.

## Checksums

Each output folder gets a `checksums.sha256` file with the SHA-256 checksum of every file written there.
[`verify`](@ref) checks them, and so does `sha256sum -c checksums.sha256` on Linux.

## Memory and time

A whole side is held in memory while it is measured and corrected. Samples take 4 bytes each, which is about
21 MB a minute for 44.1 kHz stereo and 92 MB a minute for 192 kHz. Allow several times that for a
side, because files are also encoded and read back in memory.

Everything is measured twice and calculated twice (see
[Protection against memory faults](../reference/integrity.md)). More threads make
measuring, correcting and [`scan_library`](@ref) faster: start Julia with `julia -t auto`.
