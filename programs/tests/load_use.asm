.data 0 21
LOAD r1, r0, 0
ADD r2, r1, r1
LOAD r3, r0, 0
SUB r4, r2, r3
HALT
.expect r2 42
.expect r4 21
.expect_stalls 2
