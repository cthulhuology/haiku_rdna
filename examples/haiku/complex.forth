\ Three unrolled Julia-style iterations, using complex pairs (real imaginary).
: step 2dup z* -0.65 0.42 z+ ;
: norm2 dup * swap dup * + ;
x 0.5 - 2 * y 0.5 - 2 *
step step step norm2 1 + log 0.5 *
\ Smooth color mapping avoids discontinuous escape thresholds.
dup sin 0.5 * 0.5 + swap cos 0.5 * 0.5 + 0.2
