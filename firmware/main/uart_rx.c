#include "uart_rx.h"
#include "sdkconfig.h"
#include "driver/uart.h"
#include "freertos/task.h"
#include "esp_log.h"

static const char *TAG = "uart_rx";

ringbuf_t g_ringbuf;
SemaphoreHandle_t g_rx_sem;
uint8_t g_ring_storage[CONFIG_FORTH_RX_BUFFER];

static void uart_rx_task(void *arg)
{
    (void)arg;
    uint8_t buf[64];
    for (;;) {
        int len = uart_read_bytes(CONFIG_FORTH_UART_PORT, buf, sizeof(buf),
                                  100 / portTICK_PERIOD_MS);
        for (int i = 0; i < len; i++) {
            if (ringbuf_push(&g_ringbuf, buf[i])) {
                xSemaphoreGive(g_rx_sem);
                /* REPL echo: echo the byte back on TX as it is received, so
                   typed input is visible before the REPL consumes it.
                   Only echo bytes accepted into the ring buffer. */
                uart_write_bytes(CONFIG_FORTH_UART_PORT, &buf[i], 1);
            }
        }
    }
}

void uart_rx_init(void)
{
    ringbuf_init(&g_ringbuf, g_ring_storage, CONFIG_FORTH_RX_BUFFER);
    g_rx_sem = xSemaphoreCreateBinary();
    configASSERT(g_rx_sem);

    uart_config_t cfg = {
        .baud_rate = CONFIG_FORTH_UART_BAUD,
        .data_bits = UART_DATA_8_BITS,
        .parity    = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_1,
        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE,
        .source_clk = UART_SCLK_DEFAULT,
    };
    ESP_ERROR_CHECK(uart_driver_install(CONFIG_FORTH_UART_PORT,
                                        CONFIG_FORTH_RX_BUFFER * 2, 0, 0, NULL, 0));
    ESP_ERROR_CHECK(uart_param_config(CONFIG_FORTH_UART_PORT, &cfg));
    ESP_ERROR_CHECK(uart_set_pin(CONFIG_FORTH_UART_PORT,
                                 CONFIG_FORTH_UART_TXD, CONFIG_FORTH_UART_RXD,
                                 UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE));

    xTaskCreatePinnedToCore(uart_rx_task, "uart_rx", 3072, NULL, 5, NULL, 0);
    ESP_LOGI(TAG, "UART %d @ %d baud, TX=%d RX=%d, ring=%d",
             CONFIG_FORTH_UART_PORT, CONFIG_FORTH_UART_BAUD,
             CONFIG_FORTH_UART_TXD, CONFIG_FORTH_UART_RXD,
             CONFIG_FORTH_RX_BUFFER);
}

void forth_emit_c(uint8_t c)
{
    uart_write_bytes(CONFIG_FORTH_UART_PORT, &c, 1);
}

uint8_t uart_rx_get_key(void)
{
    uint8_t b;
    while (!ringbuf_pop(&g_ringbuf, &b)) {
        xSemaphoreTake(g_rx_sem, portMAX_DELAY); /* block, no busy-spin */
    }
    return b;
}

/* Monotonic milliseconds for the Forth scheduler (MS? / MS). */
uint32_t forth_ms(void)
{
    /* FreeRTOS tick counter: CONFIG_FREERTOS_HZ=100 -> 10 ms per tick. */
    return (uint32_t)xTaskGetTickCount() * (1000U / CONFIG_FREERTOS_HZ);
}

/* Sleep the Forth FreeRTOS task for n ms (scheduler idle wait).
   Yields when n == 0 instead of spinning. */
void forth_sleep_ms(uint32_t ms)
{
    if (ms != 0) {
        vTaskDelay(pdMS_TO_TICKS(ms));
    } else {
        taskYIELD();
    }
}
