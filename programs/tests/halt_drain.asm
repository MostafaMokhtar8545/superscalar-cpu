ADDI r1, r0, 55
STORE r1, r0, 0
HALT
STORE r0, r0, 0
ADDI r1, r0, 99
.expect r1 55
.expect_mem 0 55
.expect_stalls 0
.expect_flushes 0
