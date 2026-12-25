# The first instruction captures OLD r1=0 before the second writes r1=5.
ADD r2, r1, r0
ADDI r1, r0, 5
ADD r3, r1, r2
HALT
.expect r1 5
.expect r2 0
.expect r3 5
