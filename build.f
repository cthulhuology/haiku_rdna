\ Build the restricted integer kernel compiler. Raw emission remains the default;
\ --elf uses the shared native writer for a directly loadable AMDHSA object.
empty
only forth also definitions
include rdna35.f
include elf.f
create source-buffer 65536 allot
: compile-file ( a u -- )
   r/o open-file throw >r
   r@ file-size throw 0<> s" source too large" ?err dup 65536 > s" source too large" ?err
   source-buffer swap r@ read-file throw r> close-file throw
   source-buffer swap compile-rdna ;
: save-bytes ( data count path-a path-u -- )
   w/o create-file throw >r r@ write-file throw r> close-file throw ;
: usage
   ." usage: rdna35 source.forth output.bin" cr
   ."        rdna35 --elf source.forth output.co" cr ;
: run
   argc 4 = if
      1 argv s" --elf" compare 0<> s" expected --elf" ?err
      2 argv compile-file code@ 8 make-code-object 3 argv save-bytes
   else
      argc 3 <> if usage 1 exitstatus ! bye then
      1 argv compile-file code@ 2 argv save-bytes
   then ;
: main ['] run catch ?dup if
   cr dup -2 = if drop @errmsg type else ." compiler error " . then cr
   1 exitstatus ! then bye ;
' main 'main ! PROGRAM rdna35.next bye
