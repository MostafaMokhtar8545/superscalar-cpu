BEQ r0, r0, done
STORE r0, 0(r0)
HALT
done: ADDI r1, r0, 11
HALT
.data 0 77
.expect r1 11
.expect_mem 0 77
.expect_flushes 1
