ADDI r1, r0, 7
ADDI r3, r0, 2
MUL r2, r3, r3
STORE r1, 0(r2)
ADDI r1, r0, 99
HALT
.expect r1 99
.expect_mem 4 7
