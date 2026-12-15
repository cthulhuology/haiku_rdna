\ Native decoder for the instruction forms emitted by rdna_asm.f / Haiku.
\ Raw DWORDs remain authoritative. This is not a general-purpose RDNA decoder.
package rdna-disasm
create text-buffer 512 allot variable text-count
variable insn variable extra variable insn-length
: add ( a u -- )
   dup text-count @ + 512 > s" disassembly text overflow" ?err
   dup >r text-buffer text-count @ + swap move r> text-count +! ;
: unsigned-text ( u -- a u ) base @ >r decimal 0 <# #s #> r> base ! ;
: decimal, ( n -- ) dup 0< if s" -" add negate then unsigned-text add ;
: hex, ( u -- ) base @ >r hex 0 <# 8 0 do # loop #> s" 0x" add add r> base ! ;
: v, ( n -- ) s" v" add decimal, ;
: s, ( n -- ) s" s" add decimal, ;
: pair, ( n -- ) s" s[" add dup decimal, s" :" add 1+ decimal, s" ]" add ;
: comma, s" , " add ;
: source, ( source-code -- )
   dup 256 >= if 256 - v, exit then
   dup 106 < if s, exit then
   dup 128 193 within if 128 - decimal, exit then
   dup 193 209 within if 192 swap - decimal, exit then
   case
      106 of s" vcc_lo" add endof 107 of s" vcc_hi" add endof
      124 of s" null" add endof 125 of s" m0" add endof
      126 of s" exec_lo" add endof 127 of s" exec_hi" add endof
      240 of s" 0.5" add endof 241 of s" -0.5" add endof
      242 of s" 1.0" add endof 243 of s" -1.0" add endof
      244 of s" 2.0" add endof 245 of s" -2.0" add endof
      246 of s" 4.0" add endof 247 of s" -4.0" add endof
      248 of s" 0.15915494" add endof
      255 of s" lit(" add extra @ hex, s" )" add endof
      s" <reserved-source:" add dup decimal, s" >" add
   endcase ;
: one-name ( op -- a u )
   case
      1 of s" v_mov_b32_e32" endof
      6 of s" v_cvt_f32_u32_e32" endof 7 of s" v_cvt_u32_f32_e32" endof
      32 of s" v_fract_f32_e32" endof 34 of s" v_ceil_f32_e32" endof
      36 of s" v_floor_f32_e32" endof 37 of s" v_exp_f32_e32" endof
      39 of s" v_log_f32_e32" endof 42 of s" v_rcp_f32_e32" endof
      51 of s" v_sqrt_f32_e32" endof 53 of s" v_sin_f32_e32" endof
      54 of s" v_cos_f32_e32" endof
      s" <unknown-vop1>" rot
   endcase ;
: two-name ( op -- a u )
   case
      1 of s" v_cndmask_b32_e32" endof 3 of s" v_add_f32_e32" endof
      4 of s" v_sub_f32_e32" endof 8 of s" v_mul_f32_e32" endof
      11 of s" v_mul_u32_u24_e32" endof 15 of s" v_min_f32_e32" endof
      16 of s" v_max_f32_e32" endof 24 of s" v_lshlrev_b32_e32" endof
      25 of s" v_lshrrev_b32_e32" endof 27 of s" v_and_b32_e32" endof
      28 of s" v_or_b32_e32" endof 29 of s" v_xor_b32_e32" endof
      37 of s" v_add_nc_u32_e32" endof 38 of s" v_sub_nc_u32_e32" endof
      s" <unknown-vop2>" rot
   endcase ;
: cmp-name ( op -- a u )
   case
      17 of s" v_cmp_lt_f32_e32" endof 18 of s" v_cmp_eq_f32_e32" endof
      19 of s" v_cmp_le_f32_e32" endof 20 of s" v_cmp_gt_f32_e32" endof
      22 of s" v_cmp_ge_f32_e32" endof 24 of s" v_cmp_u_f32_e32" endof
      29 of s" v_cmp_neq_f32_e32" endof 65 of s" v_cmp_lt_i32_e32" endof
      76 of s" v_cmp_gt_u32_e32" endof
      s" <unknown-vopc>" rot
   endcase ;
: dst, insn @ 17 rshift $ff and v, ;
: src0, insn @ $1ff and source, ;
: src1, insn @ 9 rshift $ff and v, ;
: literal-size ( -- ) insn @ $1ff and 255 = if 8 insn-length ! then ;
: sign-offset, ( bits sign -- ) tuck xor swap - decimal, ;
: decode-one
   insn @ 9 rshift $ff and one-name add s"  " add dst, comma, src0, ;
: decode-two
   insn @ 25 rshift $3f and two-name add s"  " add dst, comma, src0, comma, src1,
   insn @ 25 rshift $3f and 1 = if s" , vcc_lo" add then ;
: decode-cmp
   insn @ 17 rshift $ff and cmp-name add s"  vcc_lo, " add src0, comma, src1, ;
: decode-fma
   s" v_fma_f32 " add insn @ $ff and v, comma,
   extra @ $20000000 and if s" -" add then
   extra @ $1ff and source, comma, extra @ 9 rshift $1ff and source,
   comma, extra @ 18 rshift $1ff and source, ;
: decode-smem
   insn @ $40000 and if s" s_load_b64 " else s" s_load_b32 " then add
   insn @ 6 rshift $7f and
   insn @ $40000 and if pair, else s, then comma,
   insn @ $3f and 2* pair, comma,
   extra @ $1fffff and dup 0= if drop s" null" add else $100000 sign-offset, then ;
: decode-global
   insn @ $ffffe000 and $dc520000 = if
      s" global_load_b32 " add extra @ 24 rshift v, comma, extra @ $ff and v,
   else
      s" global_store_b32 " add extra @ $ff and v, comma, extra @ 8 rshift $ff and v,
   then comma, extra @ 16 rshift $7f and pair,
   s"  offset:" add insn @ $1fff and $1000 sign-offset, ;
\ M0 scalar/control and full-width multiply forms.
: scalar-mov? insn @ $ff80ff00 and $be800000 = ;
: scalar-mask? insn @ $ff80ffff and $be80206a = ;
: scalar-two? insn @ $ff800000 and
   dup $80000000 = over $80800000 = or swap $84000000 = or ;
: scalar-cmp? insn @ $ffff0000 and dup $bf060000 = swap $bf0a0000 = or ;
: branch? insn @ 16 rshift dup $bfa0 $bfa3 within swap $bfa5 $bfa7 within or ;
: mul? insn @ $ffffff00 and dup $d72c0000 = swap $d72d0000 = or ;
: decode-scalar-mov
   s" s_mov_b32 " add insn @ 16 rshift $7f and source, comma,
   insn @ $ff and source, ;
: decode-scalar-mask
   s" s_and_saveexec_b32 " add insn @ 16 rshift $7f and s,
   s" , vcc_lo" add ;
: decode-scalar-two
   insn @ $ff800000 and case
      $80000000 of s" s_add_u32 " endof
      $80800000 of s" s_sub_u32 " endof
      $84000000 of s" s_lshl_b32 " endof
   endcase add insn @ 16 rshift $7f and s, comma,
   insn @ $ff and source, comma, insn @ 8 rshift $ff and source, ;
: decode-scalar-cmp
   insn @ $ffff0000 and $bf060000 = if s" s_cmp_eq_u32 " else s" s_cmp_lt_u32 " then add
   insn @ $ff and source, comma, insn @ 8 rshift $ff and source, ;
: decode-branch
   insn @ 16 rshift case
      $bfa0 of s" s_branch " endof $bfa1 of s" s_cbranch_scc0 " endof
      $bfa2 of s" s_cbranch_scc1 " endof $bfa5 of s" s_cbranch_execz " endof
      $bfa6 of s" s_cbranch_execnz " endof
   endcase add insn @ $ffff and $8000 sign-offset, ;
: decode-mul
   insn @ $ffffff00 and $d72c0000 = if s" v_mul_lo_u32 " else s" v_mul_hi_u32 " then add
   insn @ $ff and v, comma, extra @ $1ff and source,
   comma, extra @ 9 rshift $1ff and source, ;
public
\ Decode one complete emitted instruction. Consumed bytes include its literal.
\ Input is a bounded remaining byte range; truncated forms throw an error.
: rdna-decode ( a remaining -- text-a text-u consumed )
   {: a remaining :}
   remaining 4 < s" truncated RDNA instruction" ?err
   a l@ insn ! 0 extra ! 0 text-count ! 4 insn-length !
   insn @ $fe000000 and dup $7e000000 = swap $7c000000 = or
   insn @ $80000000 and 0= or if literal-size then
   scalar-mov? if insn @ $ff and 255 = if 8 insn-length ! then then
   mul? insn @ $ffffff00 and $d6130000 = or
   insn @ $ffffe000 and dup $f4000000 = swap $f4040000 = or or
   insn @ $ffffe000 and dup $dc6a0000 = swap $dc520000 = or or if 8 insn-length ! then
   remaining insn-length @ < s" truncated RDNA literal or wide instruction" ?err
   insn-length @ 8 = if a 4 + l@ extra ! then
   insn @ $fe000000 and $7e000000 = if decode-one else
   insn @ $fe000000 and $7c000000 = if decode-cmp else
   insn @ $80000000 and 0= if decode-two else
   insn @ $ffffff00 and $d6130000 = if decode-fma else
   insn @ $ffffe000 and dup $f4000000 = swap $f4040000 = or if decode-smem else
   insn @ $ffffe000 and dup $dc6a0000 = swap $dc520000 = or if decode-global else
   scalar-mov? if decode-scalar-mov else
   scalar-mask? if decode-scalar-mask else
   scalar-two? if decode-scalar-two else
   scalar-cmp? if decode-scalar-cmp else
   branch? if decode-branch else
   mul? if decode-mul else
   insn @ case
      $84048502 of s" s_lshl_b32 s4, s2, 5" add endof
      $bf89fc07 of s" s_waitcnt lgkmcnt(0)" add endof
      $bf8903f7 of s" s_waitcnt vmcnt(0)" add endof
      $bc7c0000 of s" s_waitcnt_vscnt null, 0" add endof
      $bfb00000 of s" s_endpgm" add endof
      $be86206a of s" s_and_saveexec_b32 s6, vcc_lo" add endof
      $befe0006 of s" s_mov_b32 exec_lo, s6" add endof
      s" .long " add dup hex,
   endcase then then then then then then then then then then then then
   text-buffer text-count @ insn-length @ ;
end-package
