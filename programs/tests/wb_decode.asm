ADDI r1, r0, 42
NOP
NOP
ADD r2, r1, r1
HALT
.expect r2 84
.expect_stalls 0
