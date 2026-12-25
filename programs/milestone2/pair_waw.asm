ADDI r1, r0, 4
ADDI r1, r0, 9
ADD r2, r1, r1
HALT
.expect r1 9
.expect r2 18
