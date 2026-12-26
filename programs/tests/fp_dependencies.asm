.float 256 1.5
.float 260 -2.0
ADDI r1, r0, 17
FLOAD f0, r0, 256
FLOAD f1, r0, 260
FADD f2, f0, f1
FMUL f3, f2, f1
FSTORE f3, r0, 264
FLOAD f4, r0, 264
FADD f5, f4, f0
HALT
.expect r1 17
.expect f0 0x3fc00000
.expect f2 0xbf000000
.expect f3 0x3f800000
.expect f5 0x40200000
.expect_mem 264 0x3f800000
.expect_stalls 2
