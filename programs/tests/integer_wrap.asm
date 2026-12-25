.data 0 0x7fffffff
.data 4 0xffffffff
LOAD r1, r0, 0
ADDI r2, r1, 1
LOAD r3, r0, 4
ADD r4, r3, r3
MUL r5, r3, r2
SUB r6, r0, r2
HALT
.expect r2 0x80000000
.expect r4 0xfffffffe
.expect r5 0x80000000
.expect r6 0x80000000
.expect_stalls 2
