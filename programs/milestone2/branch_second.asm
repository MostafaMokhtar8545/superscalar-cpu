ADDI r1, r0, 11
BEQ r0, r0, done
HALT
STORE r0, 0(r0)
done: ADD r2, r1, r1
HALT
.data 0 77
.expect r2 22
.expect_mem 0 77
.expect_flushes 1
