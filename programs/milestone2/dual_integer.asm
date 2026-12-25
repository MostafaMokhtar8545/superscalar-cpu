ADDI r1, r0, 3
ADDI r2, r0, 4
ADDI r3, r0, 5
ADDI r4, r0, 6
ADD r5, r1, r2
ADD r6, r3, r4
HALT
.expect r5 7
.expect r6 11
