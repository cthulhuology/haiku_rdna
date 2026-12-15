\ Checked wave32 integer/control primitives. Load rdna_asm.f first.
\ All arithmetic/CMP helpers clobber SCC; MOV does not. Multiply preserves
\ SCC/EXEC; unsigned vector comparisons clobber VCC_LO only.
package rdna-scalar
: sgpr? dup 0 106 within 0= s" invalid plain SGPR" ?err ;
: scalar-source? ( source -- source )
   dup 0 106 within over 128 209 within or 0= s" invalid scalar source" ?err ;
: sop2, ( dst src0 src1 opcode -- )
   {: target a b opcode :}
   target sgpr? 16 lshift a scalar-source? or
   b scalar-source? 8 lshift or opcode 23 lshift or $80000000 or d, ;
public
: s-mov, ( dst src -- )
   scalar-source? swap sgpr? 16 lshift or $be800000 or d, ;
: s-literal, ( dst bits -- )
   swap sgpr? 16 lshift $be8000ff or d, d, ;
: s-add, ( dst a b -- ) 0 sop2, ;
: s-sub, ( dst a b -- ) 1 sop2, ;
: s-shl, ( dst a b -- ) 8 sop2, ;
: s-cmp-eq, ( a b -- )
   scalar-source? 8 lshift swap scalar-source? or $bf060000 or d, ;
: s-cmp-lt, ( a b -- )
   scalar-source? 8 lshift swap scalar-source? or $bf0a0000 or d, ;
\ Reserve save until restore. Save intersects EXEC with VCC_LO, clobbers SCC.
: wave-mask, ( save-sgpr -- ) sgpr? 16 lshift $be80206a or d, ;
: wave-restore, ( save-sgpr -- ) sgpr? $befe0000 or d, ;
\ Two explicit nine-bit sources, including SGPRs or encoded VGPRs (256+v).
: v-mul-lo, ( dst src0 src1 -- )
   {: target a b :}
   a 255 = b 255 = or s" multiply literal requires a register" ?err
   target vgpr? $d72c0000 or d, a src? b src? 9 lshift or d, ;
: v-mul-hi, ( dst src0 src1 -- )
   {: target a b :}
   a 255 = b 255 = or s" multiply literal requires a register" ?err
   target vgpr? $d72d0000 or d, a src? b src? 9 lshift or d, ;
\ VCC = unsigned bound > lane-index, i.e. lane-index < bound.
: v-index-below, ( bound-sgpr index-vgpr -- ) >r sgpr? r> 76 vopc, ;
end-package
