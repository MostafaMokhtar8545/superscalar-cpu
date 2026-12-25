ADDI r1, r0, 9
ADDI r2, r0, 9
BEQ r1, r2, taken
STORE r1, r0, 0
HALT
taken: ADDI r3, r0, -1
BGEZ r3, wrong
ADDI r4, r0, 1
HALT
wrong: HALT
.expect r4 1
.expect_mem 0 0
.expect_stalls 0
.expect_flushes 1
