.data 0 0
LOAD r1, r0, 0
BEQ r1, r0, taken
ADDI r2, r0, 99
STORE r2, r0, 4
taken: HALT
.expect r2 0
.expect_mem 4 0
.expect_stalls 1
.expect_flushes 1
