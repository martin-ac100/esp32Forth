#pragma once
#include <stdint.h>
#include <stdbool.h>

/* SPSC ring buffer in DRAM. Power-of-two capacity.
   Producer writes byte BEFORE publishing head; consumer reads head BEFORE byte. */
typedef struct {
    volatile uint32_t head; /* write index, published after byte stored */
    volatile uint32_t tail; /* read index */
    uint32_t mask;          /* capacity - 1 */
    uint8_t *buf;           /* caller-owned storage, set by ringbuf_init */
} ringbuf_t;

static inline void ringbuf_init(ringbuf_t *rb, uint8_t *storage, uint32_t capacity)
{
    rb->head = 0;
    rb->tail = 0;
    rb->mask = capacity - 1;
    rb->buf = storage;
}

static inline bool ringbuf_push(ringbuf_t *rb, uint8_t b)
{
    uint32_t h = rb->head;
    if ((h - rb->tail) >= (rb->mask + 1U)) return false; /* full */
    rb->buf[h & rb->mask] = b;  /* store byte first */
    __sync_synchronize();
    rb->head = h + 1;           /* publish head second */
    return true;
}

static inline bool ringbuf_pop(ringbuf_t *rb, uint8_t *out)
{
    uint32_t h = rb->head;      /* read head first */
    uint32_t t = rb->tail;
    if (h == t) return false;   /* empty */
    *out = rb->buf[t & rb->mask]; /* then read byte */
    __sync_synchronize();
    rb->tail = t + 1;
    return true;
}
