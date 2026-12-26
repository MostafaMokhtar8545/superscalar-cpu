.float 0 1.5
FMUL f1, f0, f0
FLOAD f1, 0(r0)
FADD f2, f1, f1
HALT
.expect f1 0x3fc00000
.expect f2 0x40400000
