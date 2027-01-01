# Release Notes

All notable changes to this package will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

- `scan_library` checks every album under a folder and lists them with the worst wow first.
- FLAC files that start with an ID3v2 tag or end with an ID3v1 tag, as some programs write, are now read.

## [v0.1.0](https://github.com/TimG1964/WowFilter.jl/tree/v0.1.0) - 2027-01-01

First version.

- `analyse` measures the once-per-revolution pitch wobble (wow) of an off-centre record from a WAV
  or FLAC transfer.
- `dewow` and `dewow_side` write corrected copies of one file or of a whole record side, as WAV or
  FLAC, with tags and pictures carried over. Originals are never changed.
- `detect_sides`, `scan` and `probe` find record sides, check an album for wow and read file headers.
- `verify` rechecks written files against their stored SHA-256 checksums.
