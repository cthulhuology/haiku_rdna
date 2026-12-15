\ Test-only extra uniforms, shared by on-screen and off-screen GLSL oracles.
create reference-values 80 allot reference-values 80 erase
variable reference-width 256 reference-width !
variable reference-height 256 reference-height !
variable reference-option
: reference-float ( a -- )
   >r 1 reference-option +!
   reference-option @ argc >= s" reference option needs value" ?err
   reference-option @ argv >float 0= s" bad reference float" ?err r> sf! ;
: reference-dimension ( address -- )
   >r 1 reference-option +!
   reference-option @ argc >= s" --size needs two dimensions" ?err
   reference-option @ argv >float 0= s" invalid reference dimension" ?err
   f>s dup 1 16385 within 0= s" invalid reference dimension" ?err r> ! ;
: reference-options ( index -- )
   reference-option !
   begin reference-option @ argc < while
      reference-option @ argv
      2dup s" --size" compare 0= if 2drop
         reference-width reference-dimension reference-height reference-dimension else
      2dup s" --compat" compare 0= if 2drop else
      2dup s" --dt" compare 0= if 2drop reference-values reference-float else
      2dup s" --mx" compare 0= if 2drop reference-values 4 + reference-float else
      2dup s" --my" compare 0= if 2drop reference-values 8 + reference-float else
      2dup s" --buttons" compare 0= if 2drop reference-values 12 + reference-float else
      s" --memory" compare 0= if
         16 0 do reference-values 16 + i 4 * + reference-float loop
      else true s" unknown reference option" ?err then then then then then then then
      1 reference-option +!
   repeat ;
: reference-uniforms ( shader -- )
   {: shader :}
   shader shader z" time_delta_val" GetShaderLocation reference-values SHADER_UNIFORM_FLOAT SetShaderValue
   shader shader z" mouse_x" GetShaderLocation reference-values 4 + SHADER_UNIFORM_FLOAT SetShaderValue
   shader shader z" mouse_y" GetShaderLocation reference-values 8 + SHADER_UNIFORM_FLOAT SetShaderValue
   shader shader z" button_val" GetShaderLocation reference-values 12 + SHADER_UNIFORM_FLOAT SetShaderValue
   shader shader z" memory_val" GetShaderLocation reference-values 16 + SHADER_UNIFORM_FLOAT 16 SetShaderValueV ;
