\ For a 256-item dispatch: write an f32 grayscale ramp [0,1).
\ Literals are raw uint32 bits: 0x3b800000 is float 1/256.
gid u>f $3b800000 f*
