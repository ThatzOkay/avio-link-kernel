    .syntax unified
    .arm
    .global _start
_start:
    mov r0, sp
    bl cstart
