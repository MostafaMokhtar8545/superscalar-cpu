# The younger r1 writer must bypass the waiting older reader safely.
ADDI r1, r0, 7
MUL r2, r1, r1
ADD r3, r2, r1
ADDI r1, r0, 9
STORE r3, 0(r0)
HALT
.expect r1 9
.expect r2 49
.expect r3 56
.expect_mem 0 56
