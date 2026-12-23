ADDI r1, r0, -16
ADDI r2, r0, 2
SRA r3, r1, r2
SRL r4, r1, r2
SLL r5, r2, r2
ADDI r6, r0, 34
SLL r7, r2, r6
HALT
.expect r3 0xfffffffc
.expect r4 0x3ffffffc
.expect r5 8
.expect r7 8
.expect_stalls 0
