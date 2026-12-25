# Scalar execution preserves RAW, WAR and WAW ordering naturally.
ADDI r1, r0, 3
ADDI r2, r0, 8
ADD r3, r1, r2
ADDI r1, r0, 5
SUB r3, r2, r1
ADD r4, r3, r1
HALT
.expect r1 5
.expect r3 3
.expect r4 8
