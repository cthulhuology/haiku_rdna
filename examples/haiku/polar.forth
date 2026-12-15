\ Red: polar angle around the canvas center, normalized from [-pi,pi] to [0,1].
y 0.5 - x 0.5 - atan2 6.283185307 / 0.5 +
\ Green: distance from the center. Blue is a fixed background contribution.
x 0.5 - dup * y 0.5 - dup * + sqrt
0.25
