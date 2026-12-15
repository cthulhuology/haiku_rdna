empty
include rdna_asm.f
include rdna_scalar.f
include rdna_flow.f
include elf.f
include hsa.f
include rdna_compute.f
variable ab variable bb variable ob variable av variable bv variable ov
variable expected variable cols variable rows variable kind
variable ap variable bp variable op variable ae variable be variable oe
variable cases
65536 constant capacity
: cpu-inputs
   av @ gpu-host drop rows @ 0 do cols @ 0 ?do
      i j 17 * + s>f dup j ap @ * + i ae @ * + sf!
   loop loop drop
   bv @ gpu-host drop rows @ 0 do cols @ 0 ?do
      1000 i - j 17 * - s>f dup j bp @ * + i be @ * + sf!
   loop loop drop ;
: cpu-result
   expected @ capacity $cd fill
   rows @ 0 do cols @ 0 ?do
      kind @ if i j 17 * + 2* else 1000 then s>f
      expected @ 16 + j op @ * + i oe @ * + sf!
   loop loop ;
: compare-result
   ob @ gpu-host expected @ capacity compare s" compute CPU/canary mismatch" ?err ;
: run-case ( columns rows kind iterations physical-x -- )
   {: columns row-count operation trips x :}
   columns cols ! row-count rows ! operation kind !
   4 ae ! 8 be ! 12 oe !
   columns 4 * 16 + ap ! columns 8 * 20 + bp ! columns 12 * 24 + op !
   128 gpu-context-open
   capacity gpu-buffer ab ! capacity gpu-buffer bb ! capacity gpu-buffer ob !
   ab @ 16 capacity 32 - gpu-view av ! bb @ 16 capacity 32 - gpu-view bv !
   ob @ 16 capacity 32 - gpu-view ov !
   av @ bv @ ov @ compute-buffers
   columns row-count ap @ bp @ op @ ae @ be @ oe @ compute-layout
   2e0 compute-scale! operation compute-code gpu-kernel
   cpu-inputs ob @ gpu-host $cd fill
   x row-count 2 + trips compute-run
   trips if cpu-result else expected @ capacity $cd fill then compare-result
   gpu-close 1 cases +! ;
: test-size ( n -- )
   dup 1 0 1 4 pick 31 + -32 and 32 max run-case
   dup 1 1 1 4 pick 31 + -32 and 32 max run-case
   dup 1 0 2 pick 31 + 32 / 32 run-case
   dup 1 1 2 pick 31 + 32 / 32 run-case
   1 0 0 32 run-case ;
variable temporary-view variable readonly-input variable raw-memory
: rejected ( xt -- ) catch 0= s" expected compute rejection did not occur" ?err ;
: readonly-output
   av @ bv @ readonly-input @ compute-buffers 64 3 1 compute-run ;
: partial-alias
   ab @ 20 capacity 40 - gpu-view temporary-view !
   av @ bv @ temporary-view @ compute-buffers 64 3 1 compute-run ;
: too-short
   ob @ 16 4 gpu-view temporary-view !
   av @ bv @ temporary-view @ compute-buffers 64 3 1 compute-run ;
: bad-stride
   33 3 148 284 420 3 8 12 compute-layout 64 3 1 compute-run ;
: insufficient-loop 32 3 1 compute-run ;
: overflow-loop 32 3 $ffffffff compute-run ;
: aliased-strides
   av @ bv @ av @ compute-buffers
   33 3 148 284 284 4 8 8 compute-layout 64 3 1 compute-run ;
: negative-tests
   128 gpu-context-open
   capacity gpu-buffer ab ! capacity gpu-buffer bb ! capacity gpu-buffer ob !
   ab @ 16 capacity 32 - gpu-view av ! bb @ 16 capacity 32 - gpu-view bv !
   ob @ 16 capacity 32 - gpu-view ov !
   av @ bv @ ov @ compute-buffers
   33 3 148 284 420 4 8 12 compute-layout 0 compute-code gpu-kernel
   ['] partial-alias rejected av @ bv @ ov @ compute-buffers temporary-view @ gpu-free
   ['] too-short rejected av @ bv @ ov @ compute-buffers temporary-view @ gpu-free
   ['] bad-stride rejected 33 3 148 284 420 4 8 12 compute-layout
   ['] insufficient-loop rejected ['] overflow-loop rejected
   ['] aliased-strides rejected
   capacity allocate throw dup raw-memory ! capacity gpu-lock readonly-input !
   av @ bv @ ov @ compute-buffers 33 3 148 284 420 4 8 12 compute-layout
   ['] readonly-output rejected av @ bv @ ov @ compute-buffers
   readonly-input @ gpu-free raw-memory @ free throw
   gpu-close ;
: inplace-test
   33 cols ! 3 rows ! 4 ae ! 8 be ! 4 oe !
   148 ap ! 284 bp ! 148 op ! 0 kind !
   128 gpu-context-open
   capacity gpu-buffer ab ! capacity gpu-buffer bb !
   ab @ 16 capacity 32 - gpu-view av ! bb @ 16 capacity 32 - gpu-view bv !
   ab @ ob ! av @ ov !
   av @ bv @ av @ compute-buffers
   33 3 148 284 148 4 8 4 compute-layout
   0 compute-code gpu-kernel ab @ gpu-host $cd fill cpu-inputs
   \ Zero-trip device branch (bypassing compute-run's host no-op).
   ab @ gpu-host expected @ swap move
   0 gpu-arguments 60 + l! 64 gpu-arguments 96 + l!
   64 3 gpu-dispatch compare-result
   64 3 1 compute-run cpu-result compare-result
   \ Recreate inputs, then run scale exactly in place.
   cpu-inputs 1 compute-code gpu-kernel 1 kind ! 2e0 compute-scale!
   64 3 1 compute-run cpu-result compare-result gpu-close ;

\ Low/high multiply on values beyond 24 bits; never use FP32 index conversion.
: multiply-case ( a b -- )
   {: a b :}
   reset-code
   2 0 0 s-load-b64, wait-scalar,
   1 a v-literal, 2 b v-literal,
   3 257 258 v-mul-lo, 4 257 258 v-mul-hi,
   5 131 0 24 vop2, 5 3 2 0 global-store-b32, 5 4 2 4 global-store-b32,
   wait-stores, endpgm,
   elf-defaults code@ 8 make-code-object gpu-kernel gpu-launch
   gpu-output drop dup l@ a b * $ffffffff and <> s" low multiply mismatch" ?err
   4 + l@ a b * 32 rshift <> s" high multiply mismatch" ?err ;
: multiply-tests
   32 8 gpu-open
   $1000001 $101 multiply-case $ffffffff $ffffffff multiply-case
   $80000000 2 multiply-case 0 $ffffffff multiply-case gpu-close ;

: unresolved reset-code flow-reset flow-label flow-jump, flow-resolve ;
: duplicate-label reset-code flow-reset flow-label dup flow-mark flow-mark ;
: bad-label reset-code flow-reset 0 flow-mark ;
: unaligned-label reset-code flow-reset flow-label 0 b, flow-mark ;
: bad-condition reset-code flow-reset flow-label 36 flow-branch, ;
: full-labels flow-reset 65 0 do flow-label drop loop ;
: bad-multiply 1 255 256 v-mul-lo, ;
: flow-errors
   ['] unresolved rejected ['] duplicate-label rejected ['] bad-label rejected
   ['] unaligned-label rejected ['] bad-condition rejected ['] full-labels rejected
   ['] bad-multiply rejected ;
: exec-branch-code
   reset-code flow-reset flow-label flow-label {: skip active :}
   2 0 0 s-load-b64, 12 0 8 s-load-b32, wait-scalar,
   1 151 v-mov, 3 130 0 24 vop2,
   12 0 v-index-below, 26 wave-mask,
   skip flow-execz, active flow-execnz,
   1 192 v-mov, active flow-mark 1 145 v-mov,
   skip flow-jump, skip flow-mark 26 wave-restore,
   3 1 2 0 global-store-b32, wait-stores, endpgm, flow-resolve
   elf-defaults code@ 16 make-code-object ;
: exec-branch-case ( bound -- )
   dup gpu-arguments 8 + l! gpu-launch
   gpu-output drop swap
   32 0 do over i 4 * + l@ i 2 pick < if 17 else 23 then
      <> s" EXEC branch mismatch" ?err loop 2drop ;
: branch-tests
   flow-errors 32 4 gpu-open exec-branch-code gpu-kernel
   0 exec-branch-case 1 exec-branch-case 32 exec-branch-case gpu-close ;

: test
   depth >r capacity allocate throw expected !
   0 test-size 1 test-size 2 test-size 31 test-size 32 test-size
   33 test-size 63 test-size 64 test-size 65 test-size 257 test-size 4097 test-size
   1 1 0 1 32 run-case 31 3 0 1 32 run-case 33 5 0 1 64 run-case
   65 7 1 1 96 run-case 257 3 0 1 288 run-case
   257 3 0 17 32 run-case 257 3 1 17 32 run-case
   negative-tests inplace-test multiply-tests branch-tests
   expected @ free throw
   depth r> <> s" compute test stack leak" ?err
   ." M0 compute: " cases @ . ." add/scale cases, integer strides, real loops, tails and native 2-D matched CPU with canaries" cr ;
: main ['] test catch ?dup if dup -2 = if drop @errmsg type else . then cr
   ['] gpu-close catch drop 1 exitstatus ! then bye ;
' main 'main ! PROGRAM test-m0-compute bye
