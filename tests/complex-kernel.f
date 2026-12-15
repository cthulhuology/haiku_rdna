\ Register-level test kernels: no Haiku or model-stack dependency.
empty
include rdna_asm.f
include rdna_math.f
include rdna_complex.f
include rdna_kernel.f
create float-bits 8 allot
variable operation variable component
: integer-arg ( n -- u )
   argv 0. 2swap >number dup s" bad integer" ?err 2drop drop ;
: bits ( a u -- n )
   over c@ [char] $ = if
      1 /string hex 0. 2swap >number decimal
      dup s" bad bits" ?err 2drop drop exit
   then >float 0= s" bad float" ?err float-bits sf! float-bits l@ ;
: kernel
   reset-code prologue,
   3 3 argv bits v-literal, 4 4 argv bits v-literal,
   5 5 argv bits v-literal, 6 6 argv bits v-literal,
   operation @ case
      0 of 7 8 3 4 5 6 rdna-cadd, endof
      1 of 7 8 3 4 5 6 9 rdna-cmul, endof
      2 of 3 257 6 vop1, 7 8 3 4 5 6 9 rdna-cmul, endof
      3 of 7 8 3 4 3 4 9 rdna-cmul, endof
      4 of 7 8 3 4 4 3 9 rdna-cmul, endof
      true s" bad operation" ?err
   endcase
   \ Components 0/1 return the complex result; 2..5 return preserved inputs.
   component @ dup 2 < if 7 + else 1+ then store-output,
   wait-stores, endpgm, ;
: run-test
   argc 8 <> s" operation component ar ai br bi output expected" ?err
   1 integer-arg operation ! 2 integer-arg dup 0 6 within 0= s" bad component" ?err component !
   kernel 7 argv w/o create-file throw >r code@ r@ write-file throw r> close-file throw ;
: main ['] run-test catch ?dup if
   dup -2 = if drop @errmsg type else . then cr 1 exitstatus ! then bye ;
' main 'main ! PROGRAM complex-kernel bye
