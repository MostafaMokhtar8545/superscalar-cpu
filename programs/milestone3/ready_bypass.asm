MUL r1, r0, r0
ADD r2, r1, r1
ADDI r3, r0, 7
ADDI r4, r0, 8
HALT
.expect r2 0
.expect r3 7
.expect r4 8
