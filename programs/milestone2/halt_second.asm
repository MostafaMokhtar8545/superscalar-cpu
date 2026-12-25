FMUL f1, f0, f0
HALT
STORE r0, 0(r0)
ADDI r1, r0, 99
.data 0 77
.expect f1 0
.expect r1 0
.expect_mem 0 77
