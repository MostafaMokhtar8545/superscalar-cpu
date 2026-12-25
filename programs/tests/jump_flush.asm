J target
HALT
STORE r0, r0, 0
target: ADDI r1, r0, 7
J done
ADDI r1, r0, 99
STORE r1, r0, 4
done: HALT
.expect r1 7
.expect_mem 4 0
.expect_flushes 2
