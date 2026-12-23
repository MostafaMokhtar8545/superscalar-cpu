.data 0 9
LOAD r1, r0, 0
ADDI r2, r0, 4
ADD r3, r1, r2
HALT
.expect r3 13
.expect_stalls 0
