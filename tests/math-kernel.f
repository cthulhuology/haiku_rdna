\ Test the register-level math module without a haiku frontend or model stack.
empty
include rdna_asm.f
include rdna_math.f
include rdna_kernel.f
create bit-slot 8 allot
variable mode
: bits ( a u -- n )
   \ $hex supplies exact float32 bits, including signed zeros and NaN payloads.
   over c@ [char] $ = if
      1 /string hex 0. 2swap >number decimal
      dup s" bad bits" ?err 2drop drop exit
   then >float 0= s" bad float" ?err bit-slot sf! bit-slot l@ ;
: kernel
   reset-code prologue,
   \ Kernel arguments are test constants as IEEE bit patterns (decimal floats).
   3 2 argv bits v-literal, 4 3 argv bits v-literal,
   mode @ case
      0 of 5 3 4 rdna-flt, endof
      1 of 5 3 4 rdna-feq, endof
      2 of 5 3 4 rdna-fle, endof
      3 of 5 3 4 rdna-fgt, endof
      4 of 5 3 4 rdna-fge, endof
      5 of 5 3 4 rdna-fne, endof
      6 of 5 3 4 6 rdna-and, endof
      7 of 5 3 4 6 rdna-or, endof
      8 of 5 3 rdna-not, endof
      9 of 5 3 4 6 7 rdna-mod, endof
      10 of 5 3 rdna-sqrt, endof
      11 of 5 3 rdna-fabs, endof
      12 of 3 $7fc00000 v-literal, 5 3 4 rdna-fne, endof
      13 of 3 $7fc00000 v-literal, 5 3 4 rdna-feq, endof
      14 of 3 $7fc00000 v-literal, 5 3 4 6 rdna-and, endof
      15 of 3 $7fc00000 v-literal, 5 3 rdna-not, endof
      16 of 3 257 6 vop1, 5 3 4 rdna-flt, endof \ per-lane gid to float
      17 of 3 257 6 vop1, 5 3 4 6 7 rdna-mod, endof
      18 of 3 3 4 rdna-flt, 5 259 v-mov, endof
      19 of 4 3 4 rdna-flt, 5 260 v-mov, endof
      20 of 5 3 rdna-truth, endof
      \ Varying lanes: (gid < b) AND NOT(gid = a). A second CMP overwrites
      \ VCC; the first predicate must already be captured in its own VGPR.
      21 of 7 257 6 vop1,
         8 7 4 rdna-flt, 9 7 3 rdna-feq, 10 9 rdna-not,
         5 8 10 6 rdna-and, endof
      \ Re-materializing a predicate must leave VCC available to the caller.
      22 of 6 3 4 rdna-flt, 5 rdna-bool, endof
      23 of 5 3 rdna-exp2, endof
      24 of 5 3 rdna-log2, endof
      25 of 5 3 6 rdna-exp, endof
      26 of 5 3 6 rdna-log, endof
      27 of 5 3 4 rdna-pow, endof
      28 of 5 3 6 rdna-sin, endof
      29 of 5 3 6 rdna-cos, endof
      30 of 5 3 6 7 rdna-tan, endof
      31 of 5 3 4 6 7 8 9 10 rdna-atan2, endof
      32 of 5 3 6 7 8 9 10 11 rdna-atan, endof
      33 of 5 3 6 rdna-wrap-radians, endof
   endcase
   5 store-output, wait-stores, endpgm, ;
: save
   4 argv w/o create-file throw >r code@ r@ write-file throw r> close-file throw ;
: run-test
   0. 1 argv >number dup s" bad case" ?err 2drop drop mode ! kernel save ;
: main ['] run-test catch ?dup if
   dup -2 = if drop @errmsg type else . then cr 1 exitstatus !
   then bye ;
' main 'main ! PROGRAM math-kernel bye
