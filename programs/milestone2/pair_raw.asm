ADDI r1, r0, 6
ADD r2, r1, r1
ADD r3, r2, r1
HALT
.expect r2 12
.expect r3 18
