.data 0 17
.data 4 23
LOAD r1, 0(r0)
LOAD r2, 4(r0)
STORE r1, 8(r0)
STORE r2, 12(r0)
LOAD r3, 8(r0)
HALT
.expect r3 17
.expect_mem 8 17
.expect_mem 12 23
