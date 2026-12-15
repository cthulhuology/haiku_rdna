\ Inline definitions and a saved VGPR value: no GPU call stack is involved.
: wave 12 * t + sin 0.5 * 0.5 + ;
x wave >r
y wave r> 0.25 rot
