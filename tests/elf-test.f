\ Called by the CPU test runner, no HSA or GPU required.
empty
include rdna35.f
include elf.f
: save-elf ( a u -- )
   w/o create-file throw >r code@ 8 make-code-object r@ write-file throw r> close-file throw ;
: run
   s" gid 42 +" compile-rdna
   1 argv save-elf ;
: main ['] run catch ?dup if . 1 exitstatus ! then bye ;
' main 'main ! PROGRAM elf-test bye
