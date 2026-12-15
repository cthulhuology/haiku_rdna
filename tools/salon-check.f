\ Batch compiler audit. Source is handled only by the native whitelist compiler.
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
create audit-source 65536 allot
create audit-path 4096 allot
variable manifest variable row-number variable source-count variable error-code
: tab 9 emit ;
: compile-one
   audit-path swap r/o open-file throw >r
   r@ file-size throw 0<> s" source too large" ?err dup 65536 > s" source too large" ?err
   audit-source swap r@ read-file throw source-count ! r> close-file throw
   audit-source source-count @ compile-native-haiku ;
: result-line
   ." AUDIT" tab row-number @ . tab error-code @ . tab code-size @ . tab
   error-code @ -2 = if @errmsg type then cr ;
: run-audit
   1 argv r/o open-file throw manifest !
   begin audit-path 4096 manifest @ read-line throw while
      ['] compile-one catch error-code !
      \ CATCH restores the path length when compile-one throws.
      error-code @ if drop then
      result-line
      unknown-count @ if ." UNKNOWN" tab row-number @ . tab unknown-count @ . cr then
      stub-count @ if ." STUB" tab row-number @ . tab stub-count @ . cr then
      language-warning-count @ if ." GRAMMAR" tab row-number @ . tab language-warning-count @ . cr then
      1 row-number +!
   repeat drop manifest @ close-file throw ;
: main
   argc 3 = if 2 argv s" --compat" compare 0= native-permissive ! then
   ['] run-audit catch ?dup if . 1 exitstatus ! then bye ;
' main 'main ! PROGRAM salon-check bye
