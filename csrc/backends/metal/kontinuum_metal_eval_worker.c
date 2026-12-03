/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Process-Isolated Native Metal Candidate Evaluation Worker (`native-eval`).
 *
 * Launched by Kontinuum's serving engine as a clean OS subprocess (avoiding
 * macOS fork-after-ObjC hazards) so any unverified candidate MSL shader that
 * mutates weights, faults the GPU, crashes, or hangs beyond the watchdog alarm
 * dies strictly inside this worker while `kontinuum-serve` stays 100% alive
 * and trips its fail-closed latch.
 *
 * Usage:
 *   kontinuum-metal-eval-worker <op: rmsnorm_f32|gemm_q4_0> <fn_name> <dim> <batch> <timeout_s>
 *   Reads candidate MSL source from stdin.
 *   Prints one JSON line to stdout with status, 0-ULP result, weight integrity,
 *   compile_us, baseline_us, and candidate_us.
 */

#include "kont_abi.h"

#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void watchdog_handler(int sig) {
    (void)sig;
    _exit(124); /* standard timeout exit code */
}

static char *read_all_stdin(size_t *out_len) {
    size_t cap = 16384;
    size_t len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) return NULL;
    for (;;) {
        if (len + 4096 + 1 > cap) {
            cap *= 2;
            char *nb = (char *)realloc(buf, cap);
            if (!nb) { free(buf); return NULL; }
            buf = nb;
        }
        size_t n = fread(buf + len, 1, 4096, stdin);
        len += n;
        if (n < 4096) break;
    }
    buf[len] = '\0';
    if (out_len) *out_len = len;
    return buf;
}

static const char *rc_to_status(int32_t rc) {
    switch (rc) {
        case  1: return "qualified-0ulp";
        case  0: return "diff-mismatch";
        case -1: return "compile-failed";
        case -2: return "worker-broken";
        case -3: return "weight-mutated-fault";
        default: return "gpu-fault";
    }
}

int main(int argc, char **argv) {
    if (argc < 6) {
        fprintf(stderr, "usage: %s <rmsnorm_f32|gemm_q4_0> <fn_name> <dim> <batch> <timeout_s>\n", argv[0]);
        return 2;
    }
    const char *op      = argv[1];
    const char *fn_name = argv[2];
    uint32_t dim        = (uint32_t)strtoul(argv[3], NULL, 10);
    uint32_t batch      = (uint32_t)strtoul(argv[4], NULL, 10);
    unsigned timeout_s  = (unsigned)strtoul(argv[5], NULL, 10);
    if (timeout_s == 0) timeout_s = 5;

    signal(SIGALRM, watchdog_handler);
    alarm(timeout_s);

    size_t src_len = 0;
    char *src = read_all_stdin(&src_len);
    if (!src || src_len == 0) {
        free(src);
        printf("{\"rc\":-1,\"status\":\"compile-failed\",\"exact_0ulp\":false,"
               "\"weight_intact\":true,\"worker_healthy\":true,"
               "\"compile_us\":0,\"baseline_us\":0,\"candidate_us\":0,"
               "\"isolated_subprocess\":true}\n");
        return 0;
    }

    int32_t rc = -1;
    if (strcmp(op, "rmsnorm_f32") == 0) {
        rc = kont_metal_eval_rmsnorm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "residual_rmsnorm_f32") == 0) {
        rc = kont_metal_eval_residual_rmsnorm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "head_rmsnorm_f32") == 0) {
        rc = kont_metal_eval_head_rmsnorm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "rmsnorm_fwht_f32") == 0) {
        rc = kont_metal_eval_rmsnorm_fwht_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "residual_rmsnorm_fwht_f32") == 0) {
        rc = kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "gdn_v_perm_fwht_f32") == 0) {
        rc = kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "sigmoid_gate_fwht_f32") == 0) {
        rc = kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "fwht_f32") == 0) {
        rc = kont_metal_eval_fwht_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "gemm_q4_0") == 0) {
        rc = kont_metal_eval_q4_gemm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "flash_gqa_s8_merge") == 0) {
        rc = kont_metal_eval_flash_gqa_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "q2t_gemm_bm_0ulp") == 0) {
        rc = kont_metal_eval_q2t_gemm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "q2t_fused_swiglu_bm_0ulp") == 0) {
        rc = kont_metal_eval_q2t_swiglu_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "ptq1_gemm_bm_0ulp") == 0) {
        rc = kont_metal_eval_ptq1_gemm_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "ptq1_fused_swiglu_bm_0ulp") == 0) {
        rc = kont_metal_eval_ptq1_swiglu_candidate_0ulp(src, fn_name, dim, batch);
    } else if (strcmp(op, "ptq1_fused_multi_bm_0ulp") == 0) {
        rc = kont_metal_eval_ptq1_multi_candidate_0ulp(src, fn_name, dim, batch);
    } else {
        rc = -1;
    }
    free(src);

    int healthy = kont_metal_eval_is_healthy() ? 1 : 0;
    uint64_t comp_us = kont_metal_eval_last_compile_us();
    uint64_t base_us = kont_metal_eval_last_baseline_us();
    uint64_t cand_us = kont_metal_eval_last_candidate_us();

    printf("{\"rc\":%d,\"status\":\"%s\",\"exact_0ulp\":%s,"
           "\"weight_intact\":%s,\"worker_healthy\":%s,"
           "\"compile_us\":%llu,\"baseline_us\":%llu,\"candidate_us\":%llu,"
           "\"isolated_subprocess\":true}\n",
           rc,
           rc_to_status(rc),
           (rc == 1) ? "true" : "false",
           (rc != -3) ? "true" : "false",
           healthy ? "true" : "false",
           (unsigned long long)comp_us,
           (unsigned long long)base_us,
           (unsigned long long)cand_us);
    fflush(stdout);
    return 0;
}
