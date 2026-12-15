\ Red: exp(-12*r^2), a smooth radial glow.
x 0.5 - dup * y 0.5 - dup * + -12 * exp
\ Green: cubic horizontal ramp. Blue: normalized negative log of y.
x 3 pow
y 0.01 + log negate 5 /
