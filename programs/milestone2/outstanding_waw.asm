MUL r1, r0, r0
ADDI r2, r0, 1
ADDI r1, r0, 8
ADD r3, r1, r2
HALT
.expect r1 8
.expect r3 9
