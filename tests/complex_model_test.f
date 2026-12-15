\ CPU-only paired-result allocation check with data/return-stack aliases.
include rdna_asm.f
include rdna_stack.f
variable captured-real variable captured-imag
: check-emitter ( real imag ar ai br bi work -- )
   {: real imag ar ai br bi work :}
   ar 6 <> ai 7 <> or br 6 <> or bi 7 <> or s" component order changed" ?err
   real 6 10 within imag 6 10 within or work 6 10 within or
   s" complex operation reused a live input or saved value" ?err
   real imag = real work = or imag work = or s" complex outputs/scratch alias" ?err
   real captured-real ! imag captured-imag ! ;
: test
   reset-stacks 6 first-temp !
   9 push 6 push 7 push 6 push 7 push 8 rpush
   1 ['] check-emitter lower-pair-binary
   sp @ 3 <> s" bad pair stack effect" ?err
   pop captured-imag @ <> s" imaginary output is not topmost" ?err
   pop captured-real @ <> s" real output order changed" ?err
   pop 9 <> s" lower stack value changed" ?err
   rpop 8 <> s" saved return value changed" ?err
   ." Complex model: paired-result ordering and alias reservation passed" cr ;
test bye
