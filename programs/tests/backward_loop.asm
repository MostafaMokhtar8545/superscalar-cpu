ADDI r1, r0, 4
ADDI r2, r0, 0
loop: ADD r2, r2, r1
ADDI r1, r1, -1
BGEZ r1, loop
HALT
.expect r1 0xffffffff
.expect r2 10
.expect_stalls 0
.expect_flushes 4
