# Two writers get different physical destinations; r4 reads the younger one.
ADDI r2, r0, 6
ADDI r3, r0, 7
MUL r1, r2, r3
ADDI r1, r0, 9
ADD r4, r1, r1
STORE r4, 0(r0)
HALT
.expect r1 9
.expect r4 18
.expect_mem 0 18
