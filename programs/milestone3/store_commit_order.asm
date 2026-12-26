ADDI r1, r0, 7
MUL r2, r1, r1
STORE r1, 0(r0)
LOAD r3, 0(r0)
HALT
.expect r2 49
.expect r3 7
.expect_mem 0 7
