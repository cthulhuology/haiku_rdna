\ M0 direct-emission compute probes and ABI v1. Not a tensor operator library.
\ Load rdna_asm/scalar/flow, elf and hsa first. rdna_tensor.f belongs to M1/M2.
\ One serial context, FP32, positive byte strides, wave32, no LDS/scratch.
package rdna-compute
variable input-a variable input-b variable result
: args ( -- a )
   gpu-argument-bytes 128 <> s" compute ABI requires 128-byte kernargs" ?err
   gpu-arguments ;
: field ( offset -- u32 ) args + l@ ;
: u32? ( u -- u ) dup 0< over $ffffffff > or s" compute field exceeds u32" ?err ;
: strided-span ( columns rows row-stride element-stride -- bytes )
   {: cols rows pitch step :}
   step 4 < step 3 and or pitch 3 and or s" invalid FP32 strides" ?err
   cols 1- $fffffffc step / > s" column offsets exceed u32" ?err
   cols 1- step * 4 +
   rows 1 > if
      dup pitch > s" overlapping rows are unsupported" ?err
      rows 1- $fffffffc pitch / > s" row offsets exceed u32" ?err
      rows 1- pitch * +
   then dup $100000000 > s" compute span exceeds u32 addressing" ?err ;
: checked-view ( handle columns rows pitch step -- address bytes )
   {: handle cols rows pitch step :}
   cols rows pitch step strided-span
   handle gpu-address rot over > s" compute view too small" ?err
   over 3 and s" misaligned FP32 GPU address" ?err ;
: alias-check ( input output -- )
   {: source dest :}
   source gpu-address dest gpu-address
   {: a an b bn :}
   a b = if exit then
   a b bn + u< b a an + u< and s" partially overlapping compute views" ?err ;
public
128 constant compute-abi-bytes
1 constant compute-abi-version

\ Bind all three owners/views and record their capacities. This generic probe
\ accepts exact in-place aliasing, but dispatch also checks identical strides.
: compute-buffers ( a b output -- )
   result ! input-b ! input-a ! args drop
   input-a @ 0 gpu-bind input-b @ 8 gpu-bind result @ 16 gpu-bind
   input-a @ gpu-address nip args 24 + !
   input-b @ gpu-address nip args 32 + !
   result @ gpu-address nip args 40 + ! ;

\ Configure columns/rows and byte strides; logical N is checked on the host.
\ Positive row pitches must cover each row when rows>1. cols=0 is a host no-op.
: compute-layout ( cols rows a-row b-row out-row a-step b-step out-step -- )
   {: cols rows ap bp op ae be oe :}
   args drop
   cols u32? drop rows u32? drop
   rows 0= s" compute rows must be positive" ?err
   cols if rows $ffffffff cols / > s" logical count exceeds u32" ?err then
   cols args 48 + l! rows args 52 + l! cols rows * args 56 + l!
   ap u32? args 64 + l! bp u32? args 68 + l! op u32? args 72 + l!
   ae u32? args 76 + l! be u32? args 80 + l! oe u32? args 84 + l! ;
: compute-scale! ( -- ) ( F: alpha -- ) args 88 + sf! ;

\ Compile add(kind=0) or scale(kind=1), using the same ABI/register ledger.
\ Entry s0:1=args,s2=X,s3=Y,v0=local X. Preserve IDs into s10/s11.
\ s4:5=A,s6:7=B,s8:9=out,s12/13=cols/rows,s15=trips;
\ s16..21=pitches/steps,s22=alpha,s24=counter,s25=grid stride;
\ s26=original EXEC,s27=temporary intersect. v1=column,v2=row,v3..5=offsets,
\ v6/7=inputs,v8=alpha,v9=address scratch. 16 VGPR allocation, no spills.
: compute-code ( kind -- elf-address elf-size )
   dup 0 2 within 0= s" unknown compute probe" ?err
   flow-reset reset-code flow-label flow-label {: kind again done :}
   10 2 133 s-shl, 11 3 s-mov,
   1 10 0 37 vop2, 2 11 v-mov,
   4 0 0 s-load-b64, 6 0 8 s-load-b64, 8 0 16 s-load-b64,
   12 0 48 s-load-b32, 13 0 52 s-load-b32, 15 0 60 s-load-b32,
   16 0 64 s-load-b32, 17 0 68 s-load-b32, 18 0 72 s-load-b32,
   19 0 76 s-load-b32, 20 0 80 s-load-b32, 21 0 84 s-load-b32,
   22 0 88 s-load-b32, 25 0 96 s-load-b32, wait-scalar,
   24 15 s-mov, 8 22 v-mov,
   24 128 s-cmp-eq, done flow-scc1,
   again flow-mark
   13 2 v-index-below, 26 wave-mask,
   12 1 v-index-below, 27 wave-mask,
   3 257 19 v-mul-lo, 9 258 16 v-mul-lo, 3 259 9 37 vop2,
   5 257 21 v-mul-lo, 9 258 18 v-mul-lo, 5 261 9 37 vop2,
   6 3 4 0 global-load-b32,
   kind 0= if
      4 257 20 v-mul-lo, 9 258 17 v-mul-lo, 4 260 9 37 vop2,
      7 4 6 0 global-load-b32,
   then
   wait-loads,
   kind 0= if 6 262 7 3 vop2, else 6 262 8 8 vop2, then
   5 6 8 0 global-store-b32,
   26 wave-restore,
   1 25 1 37 vop2, 24 24 129 s-sub,
   24 128 s-cmp-eq, again flow-scc0,
   done flow-mark wait-stores, endpgm, flow-resolve
   elf-defaults 16 elf-vgprs ! true elf-workgroup-y !
   code@ compute-abi-bytes make-code-object ;

\ Validate host geometry/layout before submission. Zero N/trips does no work.
\ Repeated columns use a REAL uniform branch loop with physical-X stride;
\ each iteration masks both input loads and the output store with row/col bounds.
: compute-run ( physical-x physical-y iterations -- )
   {: x y trips :}
   args drop x u32? drop y u32? drop trips u32? drop
   56 field 0= trips 0= or if exit then
   x 0= x 31 and or y 52 field < or s" compute grid does not cover rows" ?err
   trips $ffffffff x / > s" grid-stride index would wrap" ?err
   x trips * 48 field < s" compute loop does not cover columns" ?err
   input-a @ gpu-access 1 and 0= input-b @ gpu-access 1 and 0= or
      result @ gpu-access 2 and 0= or s" incompatible compute buffer access" ?err
   input-a @ 48 field 52 field 64 field 76 field checked-view 2drop
   input-b @ 48 field 52 field 68 field 80 field checked-view 2drop
   result @ 48 field 52 field 72 field 84 field checked-view 2drop
   input-a @ result @ alias-check input-b @ result @ alias-check
   input-a @ gpu-address drop result @ gpu-address drop = if
      64 field 72 field <> 76 field 84 field <> or
         s" in-place A strides differ" ?err
   then
   input-b @ gpu-address drop result @ gpu-address drop = if
      68 field 72 field <> 80 field 84 field <> or
         s" in-place B strides differ" ?err
   then
   trips args 60 + l! x args 96 + l!
   x y gpu-dispatch ;
end-package
