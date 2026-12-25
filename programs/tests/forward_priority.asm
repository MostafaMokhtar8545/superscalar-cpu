ADDI r1, r0, 1
ADDI r1, r1, 1
ADD r2, r1, r1
ADD r3, r2, r1
HALT
.expect r1 2
.expect r2 4
.expect r3 6
.expect_stalls 0
