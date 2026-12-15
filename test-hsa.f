empty
include rdna35.f
include elf.f
include hsa.f
: test
   s" gid 42 +" compile-rdna
   code@ 8 make-code-object
   4096 4 gpu-open gpu-kernel
   130 0 do
      gpu-output erase gpu-launch
      gpu-output drop 4096 0 do dup i 4 * + l@ i 42 + <> s" Forth HSA ramp mismatch" ?err loop drop
   loop
   gpu-close ." Forth ELF + HSA: 130 launches x 4096 values passed" cr ;
: main ['] test catch ?dup if dup -2 = if drop @errmsg type else . then cr 1 exitstatus ! then bye ;
' main 'main ! PROGRAM test-hsa bye
