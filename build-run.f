\ All-Forth loader for the integer experiment ABI: one uint32 output per item.
\ This is the native counterpart to the optional dispatch.c test oracle.
empty
only forth also definitions
include shader_source.f
include hsa.f
create object-data 131072 allot
variable object-size variable launch-count
: read-object ( a u -- )
   r/o open-file throw >r
   r@ file-size throw 0<> s" code object too large" ?err
   dup 1 131073 within 0= s" invalid code object size" ?err
   object-data swap r@ read-file throw object-size ! r> close-file throw
   object-size @ 4 < s" truncated ELF object" ?err
   object-data l@ $464c457f <> s" expected ELF code object" ?err ;
: save-output ( a u -- )
   w/o create-file throw >r gpu-output r@ write-file throw r> close-file throw ;
: run
   argc 4 <> if
      ." usage: rdna-run kernel.co item-count output.u32" cr 1 exitstatus ! bye
   then
   2 argv integer? 0= s" invalid item count" ?err
   dup 32 268435457 within over 31 and 0= and 0= s" item count must be a multiple of 32, 32..268435456" ?err
   launch-count ! 1 argv read-object
   launch-count @ 4 gpu-open object-data object-size @ gpu-kernel
   gpu-launch 3 argv save-output
   gpu-output drop launch-count @ 8 min 0 do dup i 4 * + l@ . loop drop cr
   gpu-close ;
: main ['] run catch ?dup if
   dup -2 = if drop @errmsg type else ." dispatch error " . then cr
   \ Process teardown owns any in-flight memory after a dispatch timeout.
   1 exitstatus ! then bye ;
' main 'main ! PROGRAM rdna-run.next bye
