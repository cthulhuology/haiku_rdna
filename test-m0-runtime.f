\ M0-A runtime/descriptor gate. All production and test-host work is Forth.
empty
include rdna_asm.f
include elf.f
include hsa.f
variable a-buffer variable b-buffer variable out-buffer
variable a-view variable b-view variable out-view variable old-view
variable locked variable locked-view variable host-storage
variable object variable object-size
: rejected ( xt -- ) catch 0= s" expected rejection did not occur" ?err ;
: free-parent a-buffer @ gpu-free ;
: free-bound a-view @ gpu-free ;
: bad-view a-buffer @ 500 20 gpu-view drop ;
: bad-offset a-view @ 3 gpu-bind ;
: bad-arg a-view @ 128 gpu-bind ;
: stale old-view @ gpu-host 2drop ;
: small-args object @ object-size @ gpu-kernel ;
: missing-y 32 3 gpu-dispatch ;
: bad-grid 33 1 gpu-dispatch ;
: overlap host-storage @ 256 gpu-lock drop ;

\ Deliberately tiny direct-emission ABI probe, not a tensor library yet.
\ Args: A/B/out u64 at 0/8/16; descriptor declares 128 bytes for ABI growth.
\ Incoming s0:1=args, s2=group X, s3=group Y, v0=local X.
\ Reserve s4=X*32,s5=Y,s6:7=A,s8:9=B,s10:11=out; v1=X,v2=byte
\ offset,v3=row bytes,v4/v5=inputs,v6=sum. No scratch/LDS or tails yet.
\ Physical shape MUST be 32x3; each contiguous FP32 row is 128 bytes.
: add-probe,
   reset-code
   $84048502 d,                       \ s_lshl_b32 s4,s2,5 (LLVM oracle checked)
   $be850003 d,                       \ s_mov_b32 s5,s3, preserve Y before loads
   1 4 0 37 vop2,                    \ v_add_nc_u32 v1,s4,v0: column
   2 130 1 24 vop2,                  \ v_lshlrev_b32 v2,2,v1
   3 5 v-mov, 3 135 3 24 vop2,       \ row byte offset = Y << 7
   2 258 3 37 vop2,                  \ column bytes + row bytes
   6 0 0 s-load-b64, 8 0 8 s-load-b64, 10 0 16 s-load-b64,
   wait-scalar,
   4 2 6 0 global-load-b32, 5 2 8 0 global-load-b32,
   wait-loads, 6 260 5 3 vop2,         \ v_add_f32 v6,v4,v5
   2 6 10 0 global-store-b32, wait-stores, endpgm, ;

: inputs
   a-view @ gpu-host drop 96 0 do i s>f dup i 4 * + sf! loop drop
   b-view @ gpu-host drop 96 0 do 1000 i - s>f dup i 4 * + sf! loop drop ;
: check-output ( doubled-b? -- )
   out-view @ gpu-host drop swap
   96 0 do
      over i 4 * + sf@ f>s over if 2000 i 2* - else 1000 then
      <> s" multi-buffer add or Y system ID mismatch" ?err
   loop 2drop
   out-buffer @ gpu-host drop
   16 0 do dup i + c@ $cd <> s" output prefix overwritten" ?err loop
   400 + 112 0 do dup i + c@ $cd <> s" output suffix overwritten" ?err loop drop ;
: owned-test
   128 gpu-context-open
   gpu-argument-bytes 128 <> s" wrong kernarg capacity" ?err
   512 gpu-buffer a-buffer ! 512 gpu-buffer b-buffer ! 512 gpu-buffer out-buffer !
   a-buffer @ 16 384 gpu-view a-view !
   b-buffer @ 16 384 gpu-view b-view !
   out-buffer @ 16 384 gpu-view out-view !
   inputs out-buffer @ gpu-host $cd fill
   a-view @ 0 gpu-bind b-view @ 8 gpu-bind out-view @ 16 gpu-bind
   ['] free-parent rejected ['] free-bound rejected ['] bad-view rejected
   ['] bad-offset rejected ['] bad-arg rejected
   object @ object-size @ gpu-kernel
   ['] bad-grid rejected 0 3 gpu-dispatch 32 0 gpu-dispatch
   130 0 do 32 3 gpu-dispatch false check-output loop
   b-view @ 0 gpu-bind 32 3 gpu-dispatch true check-output
   0 gpu-unbind 8 gpu-unbind 16 gpu-unbind
   a-view @ old-view ! a-view @ gpu-free
   a-buffer @ 16 384 gpu-view a-view ! ['] stale rejected
   \ gpu-close also releases nested live views in dependency order.
   a-view @ 0 4 gpu-view drop gpu-close gpu-close
   8 gpu-context-open ['] small-args rejected gpu-close ;
: registration-test
   4096 allocate throw host-storage !
   3 0 do
      128 gpu-context-open
      host-storage @ 4096 erase
      host-storage @ 4096 gpu-lock locked ! ['] overlap rejected
      locked @ 16 384 gpu-view locked-view !
      locked-view @ gpu-host drop 96 0 do i s>f dup i 4 * + sf! loop drop
      512 gpu-buffer b-buffer ! 512 gpu-buffer out-buffer !
      b-buffer @ 16 384 gpu-view b-view !
      out-buffer @ 16 384 gpu-view out-view !
      b-view @ gpu-host drop 96 0 do 1000 i - s>f dup i 4 * + sf! loop drop
      out-buffer @ gpu-host $cd fill
      locked-view @ 0 gpu-bind b-view @ 8 gpu-bind out-view @ 16 gpu-bind
      object @ object-size @ gpu-kernel 32 3 gpu-dispatch false check-output
      0 gpu-unbind locked-view @ gpu-free locked @ gpu-free gpu-close
   loop host-storage @ free throw ;
variable mapping variable mapping-file
: readonly-mapping-test
   4096 allocate throw host-storage ! host-storage @ 4096 erase
   96 0 do i s>f host-storage @ 16 + i 4 * + sf! loop
   s" build/m0-registered-input.f32" w/o create-file throw mapping-file !
   host-storage @ 4096 mapping-file @ write-file throw
   mapping-file @ close-file throw host-storage @ free throw
   s" build/m0-registered-input.f32" r/o open-file throw mapping-file !
   0 4096 1 2 mapping-file @ 0 mmap dup -1 = s" input mmap failed" ?err mapping !
   128 gpu-context-open mapping @ 4096 gpu-lock locked !
   locked @ 16 384 gpu-view locked-view !
   512 gpu-buffer b-buffer ! 512 gpu-buffer out-buffer !
   b-buffer @ 16 384 gpu-view b-view ! out-buffer @ 16 384 gpu-view out-view !
   b-view @ gpu-host drop 96 0 do 1000 i - s>f dup i 4 * + sf! loop drop
   out-buffer @ gpu-host $cd fill
   locked-view @ 0 gpu-bind b-view @ 8 gpu-bind out-view @ 16 gpu-bind
   object @ object-size @ gpu-kernel 32 3 gpu-dispatch false check-output
   0 gpu-unbind locked-view @ gpu-free locked @ gpu-free gpu-close
   mapping @ 4096 munmap s" input munmap failed" ?err
   mapping-file @ close-file throw ;

: descriptor-test
   elf-defaults
   add-probe, code@ 128 make-code-object
   over 500 + l@ $84 <> s" changed legacy system IDs" ?err 2drop
   true elf-workgroup-y !
   code@ 128 make-code-object object-size ! object !
   object @ 500 + l@ $184 <> s" missing workgroup Y descriptor" ?err
   object @ 456 + l@ 128 <> s" wrong ELF kernarg declaration" ?err ;
: one-d-rejection
   elf-defaults add-probe, code@ 128 make-code-object
   128 gpu-context-open gpu-kernel ['] missing-y rejected gpu-close ;
: test
   depth >r descriptor-test owned-test registration-test readonly-mapping-test one-d-rejection
   depth r> <> s" M0 test leaked data stack" ?err
   ." M0-A: 130 native 2-D adds, rebind, canaries, views, registration x3, read-only file mapping and rejection checks passed" cr ;
: main
   ['] test catch ?dup if dup -2 = if drop @errmsg type else . then cr
      ['] gpu-close catch drop 1 exitstatus ! then bye ;
' main 'main ! PROGRAM test-m0-runtime bye
