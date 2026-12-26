#pragma once
#include <stdint.h>
#include "ringbuf.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

extern ringbuf_t g_ringbuf;
extern SemaphoreHandle_t g_rx_sem;
extern uint8_t g_ring_storage[];

/* Install UART driver, create semaphore, spawn RX task pinned to PRO_CPU. */
void uart_rx_init(void);
/* Block until a byte is available, then pop it. Used by Forth KEY slow path. */
uint8_t uart_rx_get_key(void);
/* Emit one byte on the UART. Used by Forth EMIT/CR/TYPE. */
void forth_emit_c(uint8_t c);
/* Monotonic milliseconds / idle sleep for the Forth scheduler (MS? / MS). */
uint32_t forth_ms(void);
void forth_sleep_ms(uint32_t ms);
