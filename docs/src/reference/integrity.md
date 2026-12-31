```@meta
CurrentModule = WowFilter
```

# Protection against memory faults

A side takes hundreds of megabytes of memory and minutes of calculation. On a computer without error-correcting memory, a
single flipped bit could put a click in a file without any sign that something went wrong. WowFilter
therefore checks each stage and repeats whatever doesn't agree.

| Stage | Check | If it fails |
|:------|:------|:------------|
| Reading FLAC | the decoded audio must match the MD5 checksum stored in the file | read again, up to 3 times |
| Reading WAV, or FLAC with no checksum | the file is read and decoded twice, and the results compared | read again, up to 3 times |
| Measuring | the wow is estimated twice, each time from newly decoded files, and must agree to 1 part in ``10^9`` | a third run decides |
| Resampling | every block of 65,536 samples is calculated twice, with separate filter tables, and must be identical | calculated again, up to 4 times |
| Writing | the file is written under a temporary name, read back, decoded, and compared with CRC-32C checksums of the calculated blocks | written again, up to 3 times |
| At the end | the source audio in memory must still match its checksum | all the outputs are removed |

A file gets its final name only after it has been read back correctly. If a stage never agrees, there is an error, and the file in
progress is not kept.

Every event is shown as a warning and listed in [`WowFilter.FAULTS`](@ref FAULTS), including those that were put right by trying
again.

The tests flip single bits on purpose while reading, resampling and writing, and check that each one is caught.

## What this can't show

- Reading a file back straight after writing it may read the operating system's copy in memory, not the disk. That is what
  [`verify`](@ref) is for: run it later, ideally after a restart.
- An error in WowFilter's own method would be the same both times. [Accuracy](accuracy.md) covers that.

## FLAC

WowFilter has its own FLAC decoder and encoder, which follow RFC 9639 [RFC9639](@cite). The encoder uses blocks of 4096 samples. For
each channel it takes the smallest of a constant, plain samples, a fixed predictor of order 0 to 4, and a linear
predictor of order 10. The coefficients of the last come from the autocorrelation of the windowed block by the Levinson–Durbin
recursion [Levinson1946, Durbin1960](@cite), and are stored in 14 bits. Stereo is coded as left and right, as mid
and side, or as one channel and the difference, whichever is smallest. What is left is Rice coded.

