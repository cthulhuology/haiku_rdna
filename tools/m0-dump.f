\ Generate standalone native binaries/ELFs and readable assembler without LLVM.
empty
include rdna_asm.f
include rdna_scalar.f
include rdna_flow.f
include elf.f
include hsa.f
include rdna_compute.f
include rdna_disasm.f
: save-bytes ( data bytes path path-bytes -- )
   w/o create-file throw >r r@ write-file throw r> close-file throw ;
: save-assembly ( path bytes -- )
   w/o create-file throw {: fid :}
   s" // gfx1151 wave32 compute ABI v1; 128-byte kernargs; no LDS/scratch" fid write-line throw
   s" // s0:1=args s2/3=group X/Y; s4:5=A s6:7=B s8:9=out" fid write-line throw
   s" // s10=X*32 s11=Y s12/13=cols/rows s15=trips; s16..21=pitches/steps" fid write-line throw
   s" // s22=scale s24=loop counter s25=grid stride s26/27=EXEC saves" fid write-line throw
   s" // v0=local X v1=column v2=row v3..5=offsets v6/7=inputs v8=scale v9=scratch" fid write-line throw
   code@ begin dup while
      2dup rdna-decode >r fid write-line throw r> /string
   repeat 2drop fid close-file throw ;
: m0-dump
   0 compute-code s" build/m0-add.co" save-bytes
   code@ s" build/m0-add.bin" save-bytes s" build/m0-add.s" save-assembly
   1 compute-code s" build/m0-scale.co" save-bytes
   code@ s" build/m0-scale.bin" save-bytes s" build/m0-scale.s" save-assembly ;
m0-dump bye
