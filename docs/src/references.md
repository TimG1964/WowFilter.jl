# References

These are the works whose algorithms, formats or code WowFilter uses. Each is cited where it applies in
the technical reference. A related patent, whose method WowFilter does not use, is described in a
footnote.[^patent]

```@bibliography
```

[^patent]:
    P. Adany, *Estimation and correction of eccentric phonograph record playback in digital audio
    recordings*, [US patent 12,597,442 B2](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/12597442)
    (7 April 2026). It addresses the same problem, but we believe that it doesn't apply to WowFilter,
    because the methods differ. Each of its independent claims (1, 7 and 13) includes re-timing the audio with
    candidate offset distances and angles, summing the resulting spectrum over time at each frequency, applying a
    detection function to that sum for many candidates, and keeping the candidate with the extreme value.
    WowFilter does not sum spectra over time, and does not score candidate offsets and angles. It follows
    spectral peaks from frame to frame, and finds the depth and phase of the wow by regression on their changes in
    frequency (see [Measuring wow](reference/measuring.md)). Its only search is over the platter's
    speed, and that too is scored by regression. The patent itself contrasts its method with "pitch
    tracking" methods, which identify components of the spectrum or fit shapes to its peaks (column 6). This is our own
    technical reading, not legal advice.
