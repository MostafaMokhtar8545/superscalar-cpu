ADDI r1, r0, 3
ADDI r1, r0, 7
ADD r2, r1, r1
HALT
.expect r1 7
.expect r2 14
