\ Compatibility entry point for the original integer kernel compiler.
\ Other frontends may load the assembler and stack modules without this DSL.
include rdna_asm.f
include rdna_stack.f
include rdna_kernel.f
include shader_source.f
package rdna35
public
: finish,
   sp @ 1 <> s" kernel must leave exactly one output value" ?err
   pop store-output, wait-stores, endpgm, ;

\ Whitelist compiler: never EVALUATE source in the host interpreter.
wordlist constant kernel-words
get-current kernel-words set-current
: gid 1 push ;
: lid 0 push ;
: dup peek push ;
: drop pop drop ;
: swap pop >r pop r> push push ;
: over pop >r peek r> push push ;
: + 37 alu-binary ;
: - 38 alu-binary ;
: and 27 alu-binary ;
: or 28 alu-binary ;
: xor 29 alu-binary ;
: lshift 24 reverse-binary ;
: rshift 25 reverse-binary ;
: u24* 11 alu-binary ;
: f+ 3 alu-binary ;
: f- 4 alu-binary ;
: f* 8 alu-binary ;
: u>f 6 unary ;
set-current

: compile-token ( a u -- )
   2dup kernel-words search-wordlist if >r 2drop r> execute exit then
   2dup integer? if >r 2drop r> literal, exit then drop
   ." unknown kernel word: " type cr true s" unsupported kernel word" ?err ;
: compile-rdna ( a u -- )
   source-length ! source-address ! 0 position ! reset-stacks 32 register-limit ! 64 model-limit ! 3 first-temp ! reset-code prologue,
   begin next-token dup while compile-token repeat 2drop finish, ;
end-package
