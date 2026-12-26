ADDI r1, r0, 1
MUL r1, r1, r1
BEQ r1, r1, done
ADDI r1, r0, 99
STORE r1, 0(r0)
done: ADDI r1, r1, 6
HALT
.expect r1 7
.expect_mem 0 0
.expect_flushes 1
