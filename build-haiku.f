empty
only forth also definitions
include rdna_asm.f
include rdna_stack.f
include rdna_kernel.f
include shader_source.f
include shader_language.f
include elf.f
include hsa.f
include rdna_math.f
include rdna_complex.f
include rdna_control.f
include rdna_random.f
include haiku_state.f
include haiku-rdna.f
$HOME zcount pad zplace s" /forth/curl.f/pkg.f" pad zappend pad zcount included
need cthulhuology/raylib.f/linux/raylib.f
/raylib

variable canvas-width variable canvas-height variable pixels variable dispatch-pixels
variable requested-width variable requested-height
variable pixel-data
create image 24 allot
create texture 24 allot
create source-text 65536 allot
create source-path 1024 allot
create output-path 1024 allot
variable loaded-stride
variable source-count variable window-open variable texture-open
variable native-mtime
variable frame-limit variable frame-count variable fixed-time variable sample-mode
create uniform-time 88 allot uniform-time 88 erase
library libc.so.6
function: localtime ( a -- a )
create tv 16 allot
: seconds-today ( F: -- r )
   tv 0 gettimeofday drop tv localtime >r
   r@ 8 + l@ s>f 3600e f* r@ 4 + l@ s>f 60e f* f+
   r@ l@ s>f f+ r> drop tv 8 + @ s>f 1000000e f/ f+ ;
: read-source
   source-path zcount r/o open-file throw >r
   r@ file-size throw 0<> s" source too large" ?err dup 65536 > s" source too large" ?err
   source-text swap r@ read-file throw source-count ! r> close-file throw ;
: install-native ( a u -- )
   compile-native-haiku
   native-vgpr-count elf-vgprs ! code@ 96 make-code-object gpu-kernel
   native-output-stride loaded-stride !
   unknown-count @ if ." legacy unknown-token resolutions: " unknown-count @ . cr then
   stub-count @ if ." fixed media stub uses: " stub-count @ . cr then
   language-warning-count @ if ." legacy definition fallbacks: " language-warning-count @ . cr then ;
: load-native
   read-source source-text source-count @ install-native ;

\ Allocate complete waves, but expose/read only the actual image dimensions.
\ Extra tail lanes write their own padded records, never outside the allocation.
: configure-canvas ( width height -- )
   2dup 1 16385 within swap 1 16385 within and 0= s" invalid canvas dimensions" ?err
   2dup * 11184800 > s" canvas too large (96-byte per-pixel state budget)" ?err
   canvas-height ! canvas-width !
   canvas-width @ native-width ! canvas-height @ native-height !
   canvas-width @ canvas-height @ * pixels !
   pixels @ 31 + 32 / 32 * dispatch-pixels !
   pixel-data @ ?dup if free throw then
   pixels @ 4 * allocate throw pixel-data !
   ." native resolution: " canvas-width @ . ." x " canvas-height @ . cr ;
: prepare-image
   image 24 erase pixel-data @ image !
   canvas-width @ image 8 + l! canvas-height @ image 12 + l!
   1 image 16 + l! 7 image 20 + l! ; \ RGBA8, one mipmap
: float>byte ( a -- u ) sf@ 255e f* fround f>s 0 max 255 min ;
variable pixel-destination
: read-pixels
   gpu-output drop
   pixels @ 0 do
      \ Shader y=0 is bottom; texture/image row zero is top, like raylib screenshots.
      i canvas-width @ /mod canvas-height @ 1- swap - canvas-width @ * +
      4 * pixel-data @ + pixel-destination !
      4 0 do dup i 4 * + float>byte pixel-destination @ i + c! loop
      loaded-stride @ +
   loop drop ;
: render-native
   fixed-time @ 0= if
      seconds-today uniform-time sf!
      GetFrameTime uniform-time 4 + sf!
      GetMouseX s>f GetScreenWidth s>f f/ uniform-time 8 + sf!
      1e GetMouseY s>f GetScreenHeight s>f f/ f- uniform-time 12 + sf!
      MOUSE_BUTTON_LEFT IsMouseButtonDown s>f uniform-time 16 + sf!
   then
   uniform-time gpu-arguments 8 + 88 move
   gpu-launch read-pixels ;
: reload-if-changed
   source-path GetFileModTime dup native-mtime @ <> if
      native-mtime ! ['] load-native catch ?dup if
         dup -2 = if drop @errmsg type else ." reload error " . then cr
      else ." native shader reloaded" cr then
   else drop then ;
: export-frame
   image output-path ExportImage 1 and 0= s" image export failed" ?err ;
: cleanup
   texture-open @ if texture UnloadTexture 0 texture-open ! then
   window-open @ if CloseWindow 0 window-open ! then
   gpu-close
   pixel-data @ ?dup if free throw 0 pixel-data ! then ;
: set-source ( a u -- ) dup 1023 > s" path too long" ?err source-path zplace ;
: set-output ( a u -- ) dup 1023 > s" path too long" ?err output-path zplace ;
: set-time ( a u -- ) >float 0= s" invalid time" ?err uniform-time sf! true fixed-time ! ;

include haiku_slideshow.f

\ Command line options apply to both single-file and slideshow modes.
variable option-index
: option-float ( address -- )
   >r 1 option-index +!
   option-index @ argc >= s" option needs a value" ?err
   option-index @ argv >float 0= s" invalid option float" ?err r> sf! ;
: option-frames ( -- )
   1 option-index +!
   option-index @ argc >= s" --frames needs a value" ?err
   option-index @ argv integer? 0= s" invalid frame count" ?err
   dup 0< s" negative frame count" ?err frame-limit ! ;
: option-dimension ( address -- )
   >r 1 option-index +!
   option-index @ argc >= s" --size needs width and height" ?err
   option-index @ argv integer? 0= s" invalid dimension" ?err
   dup 1 16385 within 0= s" invalid dimension" ?err r> ! ;
: options ( first-index -- )
   option-index !
   begin option-index @ argc < while
      option-index @ argv
      2dup s" --size" compare 0= if 2drop
         requested-width option-dimension requested-height option-dimension else
      2dup s" --strict" compare 0= if 2drop false native-permissive ! else
      2dup s" --frames" compare 0= if 2drop option-frames else
      2dup s" --compat" compare 0= if 2drop true native-permissive ! else
      2dup s" --dt" compare 0= if 2drop uniform-time 4 + option-float else
      2dup s" --mx" compare 0= if 2drop uniform-time 8 + option-float else
      2dup s" --my" compare 0= if 2drop uniform-time 12 + option-float else
      2dup s" --buttons" compare 0= if 2drop uniform-time 16 + option-float else
      s" --memory" compare 0= if
         16 0 do uniform-time 24 + i 4 * + option-float loop
      else true s" unknown viewer option" ?err then then then then then then then then then
      1 option-index +!
   repeat ;
: usage
   ." usage: haiku-rdna file.forth [frame-count] [options]" cr
   ."        haiku-rdna directory [seconds] [options]" cr
   ."        haiku-rdna --show [directory [seconds]] [options]" cr
   ."        haiku-rdna --sample file.forth output.png time-seconds [options]" cr
   ." options: --size render-width render-height --strict --compat --frames n --dt n --mx n --my n --buttons n --memory [16 floats]" cr
   ." compatibility is the default; directory dwell defaults to 8 seconds" cr ;

\ Directory mode uses seconds, as ./haiku salon 1 does. Keep the historical
\ single-file frame argument and add --frames for bounded slideshow runs.
\ Check only the prefix, so a directory containing "--" remains a path.
: option? ( a u -- flag )
   dup 2 < if 2drop false exit then
   drop dup c@ [char] - = swap 1+ c@ [char] - = and ;
: viewer-arguments ( -- )
   1 option-index !
   1 argv s" --show" compare 0= if
      true slideshow-mode ! 2 option-index ! s" salon" set-source
      argc 2 > if 2 argv 2dup option? if
         2drop
      else set-source 3 option-index ! then then
   else 1 argv set-source 2 option-index ! then
   source-path DirectoryExists 1 and if true slideshow-mode ! then
   slideshow-mode @ if
      source-path zcount fill-playlist
      show-n @ 0= s" no haikus in directory" ?err
   then
   option-index @ argc < if
      option-index @ argv option? 0= if
         option-index @ argv
         slideshow-mode @ if set-dwell else
            integer? 0= s" invalid frame count" ?err
            dup 0< s" negative frame count" ?err frame-limit !
         then
         1 option-index +!
      then
   then
   option-index @ options ;

: run-native
   true native-permissive ! 8e dwell sf!
   argc 2 < if usage 1 exitstatus ! bye then
   1 argv s" --sample" compare 0= sample-mode !
   sample-mode @ if
      argc 5 < s" --sample needs source, output PNG and time" ?err
      2 argv set-source 3 argv set-output 4 argv set-time 5 options
   else viewer-arguments then
   requested-width @ 0= if
      sample-mode @ if 256 else slideshow-mode @ if 800 else 512 then then
      dup requested-width ! requested-height !
   then
   sample-mode @ 0= if
      \ Fixed-size window hints keep tiling WMs from enlarging the viewer.
      \ Render dimensions are independent; DrawTexturePro scales to fit.
      0 SetConfigFlags
      slideshow-mode @ if 800 800 else 256 256 then
      z" Forth Haiku - native RDNA 3.5" InitWindow true window-open !
   then
   requested-width @ requested-height @
   configure-canvas prepare-image
   dispatch-pixels @ 96 gpu-open
   slideshow-mode @ if
      ." salon: " show-n @ . ." haikus, " dwell sf@ f. ." sec each" cr
      0 show-i ! 0 paused ! load-current
   else
      load-native source-path GetFileModTime native-mtime !
      ." native gfx1151 haiku: " source-path zcount type cr
   then
   sample-mode @ if render-native export-frame cleanup exit then
   texture image LoadTextureFromImage drop true texture-open !
   60 SetTargetFPS
   begin
      slideshow-mode @ if show-keys skip? if 1 bump then then
      reload-if-changed render-native texture pixel-data @ UpdateTexture
      BeginDrawing BLACK ClearBackground draw-native EndDrawing
      1 frame-count +!
      WindowShouldClose 1 and KEY_Q IsKeyPressed 1 and or
      frame-limit @ if frame-count @ frame-limit @ >= or then
   until cleanup ;
: main ['] run-native catch ?dup if
   dup -2 = if drop @errmsg type else ." error " . then cr
   \ On a dispatch timeout, process teardown owns cleanup of in-flight memory.
   1 exitstatus !
   then bye ;
' main 'main ! PROGRAM haiku-rdna.next bye
