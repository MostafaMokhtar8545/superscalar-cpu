ADDI r1, r0, 12
ADDI r2, r0, 123
STORE r2, r1, -4
LOAD r3, r0, 8
STORE r3, r0, 16
LOAD r4, r0, 16
HALT
.expect r4 123
.expect_mem 8 123
.expect_mem 16 123
.expect_stalls 1
