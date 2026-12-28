# x[i] = x[i] + 7 over exactly 64 words, manually unrolled by 4.
# Same initialization and dataset as programs/tests/array64.asm.
ADDI r1, r0, 256
ADDI r2, r0, 512
ADDI r3, r0, 7
loop: LOAD r4, 0(r1)
LOAD r5, 4(r1)
LOAD r6, 8(r1)
LOAD r7, 12(r1)
ADD r4, r4, r3
ADD r5, r5, r3
ADD r6, r6, r3
ADD r7, r7, r3
STORE r4, 0(r1)
STORE r5, 4(r1)
STORE r6, 8(r1)
STORE r7, 12(r1)
ADDI r1, r1, 16
BEQ r1, r2, done
J loop
done: HALT
.expect r1 512
.expect_stalls 0
.expect_flushes 16
.data 252 0x13579bdf
.expect_mem 252 0x13579bdf
.data 512 0x2468ace0
.expect_mem 512 0x2468ace0
.data 256 -50
.expect_mem 256 -43
.data 260 -47
.expect_mem 260 -40
.data 264 -44
.expect_mem 264 -37
.data 268 -41
.expect_mem 268 -34
.data 272 -38
.expect_mem 272 -31
.data 276 -35
.expect_mem 276 -28
.data 280 -32
.expect_mem 280 -25
.data 284 -29
.expect_mem 284 -22
.data 288 -26
.expect_mem 288 -19
.data 292 -23
.expect_mem 292 -16
.data 296 -20
.expect_mem 296 -13
.data 300 -17
.expect_mem 300 -10
.data 304 -14
.expect_mem 304 -7
.data 308 -11
.expect_mem 308 -4
.data 312 -8
.expect_mem 312 -1
.data 316 -5
.expect_mem 316 2
.data 320 -2
.expect_mem 320 5
.data 324 1
.expect_mem 324 8
.data 328 4
.expect_mem 328 11
.data 332 7
.expect_mem 332 14
.data 336 10
.expect_mem 336 17
.data 340 13
.expect_mem 340 20
.data 344 16
.expect_mem 344 23
.data 348 19
.expect_mem 348 26
.data 352 22
.expect_mem 352 29
.data 356 25
.expect_mem 356 32
.data 360 28
.expect_mem 360 35
.data 364 31
.expect_mem 364 38
.data 368 34
.expect_mem 368 41
.data 372 37
.expect_mem 372 44
.data 376 40
.expect_mem 376 47
.data 380 43
.expect_mem 380 50
.data 384 46
.expect_mem 384 53
.data 388 49
.expect_mem 388 56
.data 392 52
.expect_mem 392 59
.data 396 55
.expect_mem 396 62
.data 400 58
.expect_mem 400 65
.data 404 61
.expect_mem 404 68
.data 408 64
.expect_mem 408 71
.data 412 67
.expect_mem 412 74
.data 416 70
.expect_mem 416 77
.data 420 73
.expect_mem 420 80
.data 424 76
.expect_mem 424 83
.data 428 79
.expect_mem 428 86
.data 432 82
.expect_mem 432 89
.data 436 85
.expect_mem 436 92
.data 440 88
.expect_mem 440 95
.data 444 91
.expect_mem 444 98
.data 448 94
.expect_mem 448 101
.data 452 97
.expect_mem 452 104
.data 456 100
.expect_mem 456 107
.data 460 103
.expect_mem 460 110
.data 464 106
.expect_mem 464 113
.data 468 109
.expect_mem 468 116
.data 472 112
.expect_mem 472 119
.data 476 115
.expect_mem 476 122
.data 480 118
.expect_mem 480 125
.data 484 121
.expect_mem 484 128
.data 488 124
.expect_mem 488 131
.data 492 127
.expect_mem 492 134
.data 496 130
.expect_mem 496 137
.data 500 133
.expect_mem 500 140
.data 504 136
.expect_mem 504 143
.data 508 139
.expect_mem 508 146
