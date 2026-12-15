\ Test-only oracle: the existing haiku compiler through raylib/OpenGL.
empty
only forth also definitions
$HOME zcount pad zplace s" /forth/curl.f/pkg.f" pad zappend pad zcount included
need cthulhuology/raylib.f/linux/raylib.f
/raylib
include tests/reference_options.f
need cthulhuology/haiku/haiku.f
create text-buffer 65536 allot
create shader-text 65537 allot
create reference-shader 64 allot
create reference-image 64 allot
create audit-target 64 allot
LIBRARY libraylib.so
FUNCTION: rlDisableColorBlend ( -- )
FUNCTION: rlEnableColorBlend ( -- )
create source-name 1024 allot
create png-name 1024 allot
create ref-time 8 allot
create resolution 8 allot
: source!
   1 argv source-name zplace source-name zcount r/o open-file throw >r
   text-buffer 65536 r@ read-file throw text-buffer swap compile-haiku r> close-file throw
   shader@ shader-text swap dup >r move 0 shader-text r> + c! ;
: reference
   argc 4 < s" source PNG time expected" ?err
   4 reference-options
   source! 2 argv png-name zplace 3 argv >float 0= s" invalid time" ?err ref-time sf!
   256e resolution sf! 256e resolution 4 + sf!
   128 SetConfigFlags 256 256 z" GLSL reference" InitWindow
   reference-shader 0 shader-text LoadShaderFromMemory drop
   reference-shader reference-uniforms
   reference-shader IsShaderValid 1 and 0= s" reference shader failed" ?err
   reference-shader reference-shader z" time_val" GetShaderLocation ref-time SHADER_UNIFORM_FLOAT SetShaderValue
   reference-shader reference-shader z" resolution" GetShaderLocation resolution SHADER_UNIFORM_VEC2 SetShaderValue
   audit-target 256 256 LoadRenderTexture drop
   audit-target BeginTextureMode BLACK ClearBackground rlDisableColorBlend
   reference-shader BeginShaderMode 0 0 256 256 WHITE DrawRectangle EndShaderMode
   EndTextureMode rlEnableColorBlend
   reference-image audit-target 4 + LoadImageFromTexture drop
   reference-image ImageFlipVertical
   reference-image png-name ExportImage 1 and 0= s" reference export failed" ?err
   reference-image UnloadImage audit-target UnloadRenderTexture reference-shader UnloadShader CloseWindow ;
: main ['] reference catch ?dup if dup -2 = if drop @errmsg type else . then cr 1 exitstatus ! then bye ;
' main 'main ! PROGRAM salon-reference bye
