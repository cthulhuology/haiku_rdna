\ CPU-only annotated shader compiler. No HSA/raylib/LLVM calls or host EVALUATE.
empty
only forth also definitions
include rdna_asm.f
include rdna_stack.f
include rdna_kernel.f
include shader_source.f
include shader_language.f
include rdna_math.f
include rdna_complex.f
include rdna_control.f
include rdna_random.f
include haiku_state.f
include haiku-rdna.f
include rdna_disasm.f
include shader_listing.f
\ Linux x86_64 stat identity: dev_t and ino_t occupy the first two cells.
\ Compare identity as well as spelling so output cannot truncate source aliases.
package listing-file-identity
library libc.so.6
function: stat ( a a -- n )
create identity-a 256 allot create identity-b 256 allot
public
: same-file? ( z-a z-b -- flag )
   >r identity-a stat if r> drop false exit then
   r> identity-b stat if false exit then
   identity-a @ identity-b @ = identity-a cell+ @ identity-b cell+ @ = and ;
end-package
create input-text 65536 allot variable input-count
create input-name 1024 allot create listing-name 1024 allot create binary-name 1024 allot
variable arg-index
: path! ( a u dest -- ) over 1023 > s" path too long" ?err zplace ;
: next-argument ( -- a u )
   1 arg-index +! arg-index @ argc >= s" option needs a value" ?err arg-index @ argv ;
: dimension ( address -- )
   >r next-argument integer? 0= s" invalid render dimension" ?err
   dup 1 16385 within 0= s" invalid render dimension" ?err r> ! ;
: options
   3 arg-index ! begin arg-index @ argc < while
      arg-index @ argv
      2dup s" --strict" compare 0= if 2drop false native-permissive ! else
      2dup s" --compat" compare 0= if 2drop true native-permissive ! else
      2dup s" --size" compare 0= if 2drop native-width dimension native-height dimension else
      s" --binary" compare 0= if next-argument binary-name path!
      else true s" unknown listing option" ?err then then then then
      1 arg-index +!
   repeat ;
: read-input
   input-name zcount r/o open-file throw >r
   r@ file-size throw 0<> s" source too large" ?err dup 65536 > s" source too large" ?err
   input-text swap r@ read-file throw input-count ! r> close-file throw ;
: run
   argc 3 < if
      ." usage: rdna-list source.forth annotated.forth [--strict] [--size width height] [--binary output.bin]" cr
      1 exitstatus ! bye
   then
   1 argv input-name path! 2 argv listing-name path!
   true native-permissive ! options
   input-name zcount listing-name zcount compare 0= s" source and listing paths must differ" ?err
   input-name listing-name same-file? s" source and listing paths refer to the same file" ?err
   binary-name c@ if
      input-name binary-name same-file? s" source and binary paths refer to the same file" ?err
      listing-name binary-name same-file? s" listing and binary paths refer to the same file" ?err
      input-name zcount binary-name zcount compare 0= s" source and binary paths must differ" ?err
      listing-name zcount binary-name zcount compare 0= s" listing and binary paths must differ" ?err
   then
   read-input input-text input-count @ compile-listing
   listing-name zcount w/o create-file throw >r r@ write-listing r> close-file throw
   binary-name c@ if
      listing-name binary-name same-file? s" listing and binary paths refer to the same file" ?err
      binary-name zcount w/o create-file throw >r code@ r@ write-file throw r> close-file throw
   then ;
: main ['] run catch ?dup if
   dup -2 = if drop @errmsg type else ." listing error " . then cr 1 exitstatus !
   then bye ;
' main 'main ! PROGRAM rdna-list.next bye
