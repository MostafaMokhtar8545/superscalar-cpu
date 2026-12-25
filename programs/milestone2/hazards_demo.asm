.data 0 7
.data 4 3
LOAD r1, 0(r0)
LOAD r2, 4(r0)
ADD r3, r1, r2
ADDI r1, r0, 20
MUL r4, r3, r2
ADDI r5, r0, 5
ADD r6, r4, r5
STORE r6, 8(r0)
BEQ r6, r6, done
STORE r0, 8(r0)
done: HALT
.expect r1 20
.expect r3 10
.expect r4 30
.expect r6 35
.expect_mem 8 35
.expect_flushes 1
