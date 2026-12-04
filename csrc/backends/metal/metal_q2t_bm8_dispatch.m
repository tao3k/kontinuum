/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Split-SoA Q2T BM=8 Fused SwiGLU PSO Lifecycle
 * (`metal_q2t_bm8_dispatch.m`, ADR-0071 Pillar III Wave 3):
 *   Consumes single-source build-time generated `shaders_q2t_bm8_fast.gen.h`
 *   and `shaders_q2t_bm8_audit.gen.h` emitted from `kernel/tile-pipeline/q2t-bm8-ast.ss`
 *   (`shadow_handwritten_count == 0`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_q2t_internal.h"
#include "shaders_q2t_bm8_fast.gen.h"
#include "shaders_q2t_bm8_audit.gen.h"
#include <dispatch/dispatch.h>

uint64_t kont_metal_q2t_bm8_fast_shader_digest(void) {
    return kKontinuumAstDigestQ2tBm8Fast;
}

uint64_t kont_metal_q2t_bm8_audit_shader_digest(void) {
    return kKontinuumAstDigestQ2tBm8Audit;
}

const kont_q2t_bm8_psos_t *kont_metal_q2t_bm8_psos(id<MTLDevice> dev) {
    static kont_q2t_bm8_psos_t s_bm8;
    static dispatch_once_t s_once;
    dispatch_once(&s_once, ^{
        if (!dev) return;
        NSError *err = nil;
        MTLCompileOptions *fastOpts = [[MTLCompileOptions alloc] init];
        MTLCompileOptions *auditOpts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        fastOpts.fastMathEnabled = YES;
        auditOpts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        id<MTLLibrary> fastLib = [dev newLibraryWithSource:kKontinuumMslQ2tBm8FastSrc options:fastOpts error:&err];
        if (fastLib) {
            id<MTLFunction> f = [fastLib newFunctionWithName:@"kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1"];
            if (f) s_bm8.pso_swiglu_bm8_fast = [dev newComputePipelineStateWithFunction:f error:&err];
        }
        id<MTLLibrary> auditLib = [dev newLibraryWithSource:kKontinuumMslQ2tBm8AuditSrc options:auditOpts error:&err];
        if (auditLib) {
            id<MTLFunction> f = [auditLib newFunctionWithName:@"kont_msl_q2t_fused_swiglu_0ulp_b8"];
            if (f) s_bm8.pso_swiglu_0ulp_b8 = [dev newComputePipelineStateWithFunction:f error:&err];
        }
        s_bm8.ready = (s_bm8.pso_swiglu_bm8_fast && s_bm8.pso_swiglu_0ulp_b8) ? 1 : 0;
    });
    return s_bm8.ready ? &s_bm8 : NULL;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
