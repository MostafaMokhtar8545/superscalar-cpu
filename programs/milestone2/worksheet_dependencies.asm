# Sheet 4, question 1: the twelve-operation body begins at body.
# Writable worksheet R0 maps to r31. FP-only values use the FP bank.
.float 256 14.0
.float 260 11.0
.float 264 7.0
ADDI r1, r0, 1
ADDI r4, r0, 4
ADDI r7, r0, 7
ADDI r9, r0, 9
ADDI r14, r0, 14
ADDI r30, r0, 1
FLOAD f14, 256(r0)
FLOAD f11, 260(r0)
FLOAD f7, 264(r0)
body: ADD r4, r4, r7
FADD f5, f14, f11
SLL r2, r4, r30
ADDI r31, r2, -3
FADD f10, f5, f7
ADDI r3, r4, -5
ADD r15, r3, r1
FMUL f12, f10, f5
ADD r16, r15, r9
ADD r6, r16, r9
ADDI r8, r14, 8
ADDI r20, r8, -1
HALT
.expect r4 11
.expect r2 22
.expect r31 19
.expect f5 0x41c80000
.expect f10 0x42000000
.expect f12 0x44480000
.expect r3 6
.expect r15 7
.expect r16 16
.expect r6 25
.expect r8 22
.expect r20 21
