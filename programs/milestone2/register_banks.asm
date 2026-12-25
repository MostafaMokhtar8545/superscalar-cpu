ADDI r1, r0, 9
FADD f1, f0, f0
ADDI r0, r0, 99
FADD f0, f1, f1
ADD r2, r0, r1
HALT
.expect r0 0
.expect r1 9
.expect r2 9
.expect f0 0
.expect f1 0
