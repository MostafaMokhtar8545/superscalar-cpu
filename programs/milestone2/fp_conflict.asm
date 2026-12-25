FADD f1, f0, f0
FMUL f2, f0, f0
FADD f3, f1, f2
HALT
.expect f1 0
.expect f2 0
.expect f3 0
