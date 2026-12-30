#pragma once
#include <stdint.h>

#define REG(a) (*(volatile uint32_t *)(a))

#define CLOCK_HZ      100000000u
#define MSIP          REG(0x02000000)
#define MTIMECMP_LO   REG(0x02004000)
#define MTIMECMP_HI   REG(0x02004004)
#define MTIME_LO      REG(0x0200BFF8)
#define MTIME_HI      REG(0x0200BFFC)

#define GPIO_OUT      REG(0x10000000)
#define GPIO_IN       REG(0x10000004)   /* 0..3 switches, 4..6 buttons */
#define GPIO_EDGE     REG(0x10000008)
#define GPIO_IRQ      REG(0x1000000C)

#define UART_DATA     REG(0x10001000)
#define UART_STATUS   REG(0x10001004)   /* 0 received, 1 room to send, 2 sending, 3 lost */
#define UART_DIVIDER  REG(0x10001008)
#define UART_IRQ      REG(0x1000100C)   /* same bits 0 and 1 */

#define PWM_PERIOD    REG(0x10002000)
#define PWM_DUTY(n)   REG(0x10002004 + 4 * (n))   /* 0..2 LED5 r g b, 3..5 LED6 r g b */

#define SPI_DATA      REG(0x10003000)
#define SPI_STATUS    REG(0x10003004)
#define SPI_CONFIG    REG(0x10003008)
#define SPI_SELECT    REG(0x1000300C)

#define csr_read(r)     ({ uint32_t v_; __asm__ volatile("csrr %0, " #r : "=r"(v_)); v_; })
#define csr_write(r, v) __asm__ volatile("csrw " #r ", %0" ::"r"(v))
#define csr_set(r, v)   __asm__ volatile("csrs " #r ", %0" ::"r"(v))
