.data 0 16
.data 16 99
LOAD r1, r0, 0
LOAD r2, r1, 0
HALT
.expect r2 99
.expect_stalls 1
