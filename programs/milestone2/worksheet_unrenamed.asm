# Sheet 4, question 2: original eight-operation body, without renaming.
# Worksheet writable R0 is r31; r30=1 supplies shift-by-one for multiply-by-2.
ADDI r1, r0, 1
ADDI r2, r0, 2
ADDI r3, r0, 3
ADDI r10, r0, 10
ADDI r31, r0, 10
ADDI r30, r0, 1
body: ADDI r5, r1, 3
ADDI r7, r5, 1
ADD r8, r31, r7
SLL r7, r3, r30
ADDI r11, r1, 7
ADD r12, r11, r10
ADD r6, r12, r7
ADDI r31, r2, 66
HALT
.expect r5 4
.expect r7 6
.expect r8 15
.expect r11 8
.expect r12 18
.expect r6 24
.expect r31 68
