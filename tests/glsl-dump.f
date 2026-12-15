\ CPU-only GLSL compiler test driver; no raylib, HSA or graphics context.
empty
only forth also definitions
$HOME zcount pad zplace s" /forth/haiku/haiku.f" pad zappend pad zcount included
create input-text 65536 allot
: run
   1 argv r/o open-file throw >r
   input-text 65536 r@ read-file throw r> close-file throw
   input-text swap compile-haiku
   2 argv w/o create-file throw >r shader@ r@ write-file throw r> close-file throw ;
: main ['] run catch ?dup if dup -2 = if drop @errmsg type else . then cr 1 exitstatus ! then bye ;
' main 'main ! PROGRAM glsl-dump bye
