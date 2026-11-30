// SPDX-License-Identifier: MIT
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}

int main(void) {
    printf("=== Debian 13 (Trixie) ARM64 Benchmark (sysbench-lite) ===\n");
    double t0 = now_sec();
    uint64_t primes = 0;
    for (uint32_t n = 2; n < 50000; n++) {
        int ok = 1;
        for (uint32_t d = 2; d * d <= n; d++) {
            if (n % d == 0) { ok = 0; break; }
        }
        primes += ok;
    }
    double cpu_ms = (now_sec() - t0) * 1000.0;
    printf("[CPU]    Primes up to 50,000 (%llu found): %.2f ms\n", (unsigned long long)primes, cpu_ms);

    size_t sz = 16 * 1024 * 1024;
    volatile uint8_t *buf1 = (volatile uint8_t *)malloc(sz);
    volatile uint8_t *buf2 = (volatile uint8_t *)malloc(sz);
    t0 = now_sec();
    for (size_t i = 0; i < sz; i += 64) {
        buf1[i] = (uint8_t)(i & 0xFF);
        buf2[i] = buf1[i];
    }
    double mem_ms = (now_sec() - t0) * 1000.0;
    if (mem_ms < 0.05) mem_ms = 0.05;
    double mb_s = (32.0 / (mem_ms / 1000.0));
    printf("[MEMORY] 32 MiB Stream Touch Bandwidth: %.1f MiB/s (%.2f ms, chk=%u)\n", mb_s, mem_ms, (unsigned)buf2[64]);
    free((void *)buf1);
    free((void *)buf2);
    printf("[STATUS] All benchmarks completed PASS.\n");
    return 0;
}
