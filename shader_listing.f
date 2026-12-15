\ Optional compiler observer and annotated-source writer. Load the native
\ Haiku frontend and rdna_disasm.f first. No runtime GPU/LLVM dependency.
package shader-listing
16384 constant event-limit
262144 constant snapshot-limit
11 constant event-cells
create events event-limit event-cells * cells allot
create snapshots snapshot-limit cells allot
create ancestry 65 cells allot
variable event-count variable snapshot-count
variable listing-file variable listing-source variable listing-length
variable machine-address variable machine-length
: event ( index -- a ) event-cells * cells events + ;
: field ( record n -- a ) cells + ;
: snapshot ( offset -- a ) cells snapshots + ;
: write-text ( a u -- ) listing-file @ write-file throw ;
: nl 10 pad c! pad 1 write-text ;
: num ( n -- ) base @ >r decimal 0 <# #s #> write-text r> base ! ;
: hex8 ( u -- ) base @ >r hex 0 <# 8 0 do # loop #> write-text r> base ! ;
: prefix ( depth -- ) s" \ " write-text 0 ?do s"   " write-text loop ;
: reg ( n -- ) s" v" write-text num ;
: location ( token-a -- )
   1 1 {: a line column :}
   a listing-source @ - 0 ?do
      listing-source @ i + c@ 10 = if line 1+ to line 1 to column
      else column 1+ to column then
   loop line num s" :" write-text column num ;
: before-term ( a u depth -- )
   0 {: a u depth rec :}
   depth 0 65 within 0= s" annotation depth limit" ?err
   event-count @ event-limit >= s" annotation event limit" ?err
   event-count @ event to rec
   rec ancestry depth cells + !
   a rec ! u rec 1 field ! depth rec 2 field !
   code-size @ rec 3 field ! 1 event-count +! ;
: after-term ( a u depth -- )
   nip nip cells ancestry + @ {: rec :}
   snapshot-count @ sp @ + return-depth @ + snapshot-limit > s" annotation stack snapshot limit" ?err
   code-size @ rec 4 field ! snapshot-count @ rec 5 field ! sp @ rec 6 field !
   model snapshot-count @ snapshot sp @ cells move sp @ snapshot-count +!
   snapshot-count @ rec 7 field ! return-depth @ rec 8 field !
   return-model snapshot-count @ snapshot return-depth @ cells move return-depth @ snapshot-count +!
   active-predicate @ rec 9 field ! root-count @ rec 10 field ! ;
: registers ( offset count -- )
   s" [" write-text 0 ?do dup i + snapshot @ reg s"  " write-text loop drop s" ]" write-text ;
: stack-state ( rec -- )
   {: rec :}
   rec 2 field @ prefix s" after: data(bottom..top)=" write-text
   rec 5 field @ rec 6 field @ registers
   s"  return(bottom..top)=" write-text rec 7 field @ rec 8 field @ registers
   s"  predicate=" write-text rec 9 field @ dup -1 = if drop s" all" write-text else reg then
   s"  branch-roots=" write-text rec 10 field @ num nl ;
: instructions ( start end depth -- )
   0 0 0 0 {: start end depth offset text count bytes :}
   start begin dup end < while
      dup to offset
      machine-address @ offset + end offset - rdna-decode to bytes to count to text
      depth prefix offset hex8 s" : " write-text
      machine-address @ offset + l@ hex8 s"  " write-text
      bytes 8 = if machine-address @ offset 4 + + l@ hex8 else s"         " write-text then
      s"   " write-text text count write-text nl
      bytes +
   repeat drop ;
\ Render a trace tree once. Parent expansion ranges summarize their children,
\ never duplicate their bytes; leaf instructions plus setup/output cover code.
: show-event ( index -- next )
   dup event {: index rec :}
   rec 2 field @ prefix s" term " write-text rec @ rec 1 field @ write-text
   s"  @" write-text rec @ location
   s"  bytes[" write-text rec 3 field @ native-prologue-bytes @ + hex8
   s" ," write-text rec 4 field @ native-prologue-bytes @ + hex8 s" )" write-text nl
   index 1+ event-count @ < if
      index 1+ event 2 field @ rec 2 field @ >
   else false then if
      rec 2 field @ prefix s" definition expansion:" write-text nl
      index 1+ begin dup event-count @ < if
         dup event 2 field @ rec 2 field @ > else false then
      while recurse repeat
   else
      rec 3 field @ rec 4 field @ = if
         rec 2 field @ prefix s" no instructions (compile-time stack/register operation or empty definition)" write-text nl
      else
         rec 3 field @ native-prologue-bytes @ +
         rec 4 field @ native-prologue-bytes @ + rec 2 field @ instructions
      then index 1+
   then rec stack-state ;
public
\ Compile with observers enabled only for this request; always restore previous
\ hooks even if compilation throws. Source must stay valid through writing.
: compile-listing ( a u -- )
   0 event-count ! 0 snapshot-count !
   2dup listing-length ! listing-source !
   language-before @ language-after @ {: old-before old-after :}
   ['] before-term language-before ! ['] after-term language-after !
   ['] compile-native-haiku catch
   old-before language-before ! old-after language-after !
   ?dup if >r 2drop r> throw then
   code@ machine-length ! machine-address ! ;
\ Preserve every original source line, adding only Forth line comments after
\ the line responsible for each top-level term. Definition children retain
\ their own original source locations, nested under the corresponding call.
: write-listing ( file-id -- )
   listing-file ! 0 0 0 {: offset index start :}
   s" \ Native gfx1151 wave32 annotated Haiku; addresses are final-code byte offsets." write-text nl
   s" \ Register mappings are compile-time aliases, not runtime values." write-text nl
   s" \ render=" write-text native-width @ num s" x" write-text native-height @ num
   s"  vgprs=" write-text native-vgpr-count num s"  output-stride=" write-text native-output-stride num
   s"  compat=" write-text native-permissive @ if s" yes" else s" no" then write-text
   s"  unknown-resolutions=" write-text unknown-count @ num
   s"  media-stubs=" write-text stub-count @ num
   s"  grammar-fallbacks=" write-text language-warning-count @ num nl
   s" \ --- kernel setup / private-state initialization ---" write-text nl
   0 native-prologue-bytes @ 0 instructions
   s" \ --- original source with term annotations ---" write-text nl
   begin offset listing-length @ < while
      offset to start
      begin offset listing-length @ < if listing-source @ offset + c@ 10 <> else false then
      while offset 1+ to offset repeat
      listing-source @ start + offset start - write-text nl
      offset listing-length @ < if offset 1+ to offset then
      begin index event-count @ < if
         index event @ listing-source @ - offset < else false then
      while index show-event to index repeat
   repeat
   s" \ --- output normalization / RGBA writes / completion ---" write-text nl
   native-prologue-bytes @ native-term-bytes @ + machine-length @ 0 instructions
   s" \ End annotated shader. Raw DWORDs above are the authoritative encoding." write-text nl ;
end-package
