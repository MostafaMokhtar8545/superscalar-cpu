# Lecture 3, slides 20-21: ONE bubble-sort inner pass, including change++.
# memory[240] = last = element count - 1; array starts at byte address 256.
# Register roles follow the lecture: r4=last, r5=change, r6=i, r7=&a[i].
LOAD r4, 240(r0)
ADDI r5, r0, 0
ADDI r6, r0, 0
ADDI r7, r0, 256
ADDI r12, r0, 31
BEQ r6, r4, done
loop: ADD r3, r7, r0
LOAD r8, 0(r3)
ADDI r3, r3, 4
LOAD r9, 0(r3)
# Signed a[i] <= a[i+1], using existing ISA operations without overflow.
# For different signs, a nonnegative first operand is greater.
SRA r10, r8, r12
SRA r11, r9, r12
BEQ r10, r11, same_sign
BGEZ r10, swap
J next
# Same-sign subtraction cannot overflow the signed 32-bit range.
same_sign: SUB r10, r9, r8
BGEZ r10, next
swap: ADD r3, r7, r0
STORE r9, 0(r3)
ADDI r3, r3, 4
STORE r8, 0(r3)
ADDI r5, r5, 1
next: ADDI r6, r6, 1
ADDI r7, r7, 4
BEQ r6, r4, done
J loop
done: HALT
.data 240 7
.data 252 0x13579bdf
.data 256 7
.data 260 2
.data 264 9
.data 268 1
.data 272 5
.data 276 0
.data 280 -3
.data 284 4
.data 288 0x2468ace0
.expect r4 7
.expect r5 6
.expect r6 7
.expect r7 284
.expect_mem 252 0x13579bdf
.expect_mem 256 2
.expect_mem 260 7
.expect_mem 264 1
.expect_mem 268 5
.expect_mem 272 0
.expect_mem 276 -3
.expect_mem 280 4
.expect_mem 284 9
.expect_mem 288 0x2468ace0
