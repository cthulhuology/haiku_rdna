\ Bounded compile-time labels/fixups for direct emission; no GPU call stack.
\ Labels are compilation-local integers. Reset with code; resolve before ELF.
package rdna-flow
64 constant label-limit
256 constant fixup-limit
create targets label-limit cells allot
create fixups fixup-limit 3 cells * allot
variable labels variable branches
public
: flow-reset ( -- )
   0 labels ! 0 branches ! targets label-limit cells $ff fill ;
: flow-label ( -- label )
   labels @ label-limit >= s" too many RDNA labels" ?err
   labels @ 1 labels +! ;
private
: label? ( label -- label )
   dup 0 labels @ within 0= s" invalid RDNA label" ?err ;
public
: flow-mark ( label -- )
   label? cells targets + dup @ -1 <> s" RDNA label already defined" ?err
   code-size @ dup 3 and s" unaligned RDNA label" ?err swap ! ;
: flow-branch, ( label opcode -- )
   dup 32 = over 33 = or over 34 = or over 37 = or over 38 = or
      0= s" unsupported RDNA branch condition" ?err
   {: label opcode :}
   label label? drop branches @ fixup-limit >= s" too many RDNA branches" ?err
   label fixups branches @ 3 cells * + !
   code-size @ fixups branches @ 3 cells * + cell+ !
   opcode fixups branches @ 3 cells * + 2 cells + !
   opcode 16 lshift $bf800000 or d, 1 branches +! ;
: flow-jump, ( label -- ) 32 flow-branch, ;
: flow-scc0, ( label -- ) 33 flow-branch, ;
: flow-scc1, ( label -- ) 34 flow-branch, ;
: flow-execz, ( label -- ) 37 flow-branch, ;
: flow-execnz, ( label -- ) 38 flow-branch, ;
: flow-resolve ( -- )
   branches @ 0 ?do
      fixups i 3 cells * + dup @ cells targets + @
      dup -1 = s" unresolved RDNA label" ?err
      over cell+ @ 4 + -
      dup 3 and s" unaligned RDNA branch target" ?err
      4 / dup -32768 32768 within 0= s" RDNA branch out of range" ?err
      $ffff and swap cell+ @ code-buffer + w!
   loop ;
end-package
