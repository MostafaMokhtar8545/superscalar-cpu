# Long FP operation followed by independent integer work and a repeated write.
# Policy B can complete r1=1 early and release its WAW interlock sooner.
FMUL f1, f0, f0
ADDI r1, r0, 1
ADDI r1, r0, 2
ADD r2, r1, r1
ADDI r3, r0, 9
STORE r2, r0, 0
HALT
.expect f1 0
.expect r1 2
.expect r2 4
.expect r3 9
.expect_mem 0 4
