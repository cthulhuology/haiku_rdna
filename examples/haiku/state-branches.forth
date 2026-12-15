\ Scratch is private to each pixel and initialized afresh each frame.
x 0.5 < if y 0 ! else 1 y - 0 ! then
\ Red is the selected scratch value; green/blue follow live mouse inputs.
0 @ mx my
