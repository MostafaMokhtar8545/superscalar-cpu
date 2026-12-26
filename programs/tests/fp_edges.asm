.data 256 0x7f7fffff
.data 260 0x80800000
.float 264 0.5
.data 268 0x00800000
.data 272 0x80000001
FLOAD f0, r0, 256
FLOAD f1, r0, 260
FADD f2, f0, f1
FADD f3, f0, f0
FMUL f4, f0, f0
FLOAD f5, r0, 264
FLOAD f6, r0, 268
FMUL f7, f5, f6
FADD f8, f6, f1
FLOAD f9, r0, 272
FADD f10, f9, f5
FMUL f11, f9, f0
HALT
.expect f2 0x7f7ffffe
.expect f3 0x7f7fffff
.expect f4 0x7f7fffff
.expect f7 0
.expect f8 0
.expect f10 0x3f000000
.expect f11 0
.expect_stalls 3
