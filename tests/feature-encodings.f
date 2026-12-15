include rdna_asm.f
include rdna_stack.f
include rdna_math.f
include rdna_control.f
include shader_source.f
include shader_language.f
: bad-branch 1 push branch-if finish-control ;
: bad-budget 0 register-limit ! reg-new drop ;
: bad-first 256 register-limit ! 256 first-temp ! reg-new drop ;
: check
   reset-stacks reset-control
   ['] bad-branch catch 0= s" missing branch error" ?err
   reset-stacks reset-control finish-control root-count @ active-predicate @ -1 <> or s" reset failed" ?err
   ['] bad-budget catch 0= s" missing budget error" ?err
   ['] bad-first catch 0= s" missing temporary error" ?err
   32 register-limit ! 3 first-temp !
   ." Control CPU reset and malformed branch checks passed" cr ;
check bye
