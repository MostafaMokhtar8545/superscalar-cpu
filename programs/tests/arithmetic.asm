ADDI r1, r0, 13
ADDI r2, r0, 5
ADD r3, r1, r2
SUB r4, r1, r2
AND r5, r1, r2
OR r6, r1, r2
MUL r7, r1, r2
ADDI r8, r0, -1
ADD r9, r8, r1
HALT
.expect r3 18
.expect r4 8
.expect r5 5
.expect r6 13
.expect r7 65
.expect r8 0xffffffff
.expect r9 12
.expect_stalls 0
.expect_flushes 0
