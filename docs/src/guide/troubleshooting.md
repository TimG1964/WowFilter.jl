```@meta
CurrentModule = WowFilter
```

# Limits and troubleshooting

## What it can't do

- **Only wobble locked to the platter is removed.** Tape wow, flutter, warps that repeat
  irregularly and uneven motors are not.
- **Only the once-per-revolution part is removed**, not faster wobble at two or three times that rate, such as from an
  oval record.
- **It needs steady, pitched sound.** Solo speech or percussion may be declined.
- **Each side must be one transfer without a break**, at one platter speed. A pause, a skip or an edit changes
  the platter's angle, and the correction after it would be wrong.

## Nothing was written

`No reliable wow found, so nothing was written` means that no wobble at the platter's rate stood
clearly above the background. The likely reasons, most common first:

1. **There is no wow worth correcting.** Many records are centred well enough.
2. **`rpm` is wrong.** Give the speed the record was played at.
3. **There is too little to measure.** Give the whole side to [`dewow_side`](@ref) rather than one track.
4. **The side isn't continuous.** Check it with [`detect_sides`](@ref).

`force = true` writes the file anyway. Listen to it carefully: the correction may add wobble rather than remove it.

## Wow is reported in music that has none

Music with a strong pulse close to the platter's rate, or a pitch pattern that repeats with it, can look like
wow. For a 33⅓ rpm record, that is a pattern repeating about every 1.8 seconds. It is most likely in
short, very regular pieces. A whole side is safer, because no music keeps step with a platter for 20
minutes. If a recording was never on a record, don't correct it.

## "The waveform jumps between … and …"

The sound doesn't carry on from one file to the next, so they may not be one continuous side. Check
the order of the files, and that they come from the same side. Tracks trimmed or faded after the transfer should be
corrected one at a time.

## "too few steady tones to measure wow"

The recording is nearly silent, very short, or has almost no pitched sound. Try the whole side.

## "… already exists"

Give `overwrite = true` to replace files made earlier.

## "Suspected memory fault"

Two calculations that should have agreed did not, or a file didn't read back as it was written. WowFilter
tries again, and writes nothing it couldn't confirm. All such events are listed in
`WowFilter.FAULTS`.

An occasional one suggests a fault in the computer's memory, which is worth testing with a memory
checker. If the same *file* fails every time, the file itself is probably damaged.

## Samples clipped

Resampling can raise a peak slightly above the original samples. Where the original was already at full scale,
the excess is clipped, and the number of samples is reported. A few are harmless. If there are
many, the transfer was made at too high a level.
