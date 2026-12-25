.data 0 44
ADDI r0, r0, 7
LOAD r0, r0, 0
ADD r1, r0, r0
ADDI r2, r0, 4
BEQ r1, r0, done
ADDI r2, r0, 99
NOP
done: HALT
.expect r0 0
.expect r1 0
.expect r2 4
.expect_stalls 0
.expect_flushes 1
