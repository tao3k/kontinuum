// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Compiled only into the diagnostic dylib by build_metal_observer.py.
#import <objc/runtime.h>

@interface KontPrefillSamples : NSObject {
@public
    id<MTLCounterSampleBuffer> buffer;
    MTLTimestamp cpu_begin, gpu_begin;
    NSUInteger count;
    const char *names[256];
    uint32_t layers[256];
}
@end
@implementation KontPrefillSamples
@end

static char prefill_sample_key;

static KontPrefillSamples *begin_prefill_samples(id<MTLCommandBuffer> cb) {
    id<MTLDevice> dev = cb.device;
    if (![dev supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]) abort();
    MTLCounterSampleBufferDescriptor *desc = [MTLCounterSampleBufferDescriptor new];
    for (id<MTLCounterSet> set in dev.counterSets)
        if ([set.name isEqualToString:MTLCommonCounterSetTimestamp]) desc.counterSet = set;
    desc.storageMode = MTLStorageModeShared;
    desc.sampleCount = 512;
    NSError *err = nil;
    KontPrefillSamples *samples = [KontPrefillSamples new];
    samples->buffer = [dev newCounterSampleBufferWithDescriptor:desc error:&err];
    if (!samples->buffer) {
        fprintf(stderr, "Metal timestamp counters unavailable: %s\n", err.localizedDescription.UTF8String);
        abort();
    }
    [dev sampleTimestamps:&samples->cpu_begin gpuTimestamp:&samples->gpu_begin];
    objc_setAssociatedObject(cb, &prefill_sample_key, samples, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return samples;
}

static void begin_prefill_stage(KontPrefillSamples *s, id<MTLCommandBuffer> cb,
                                id<MTLComputeCommandEncoder> __strong *enc,
                                uint32_t layer, const char *name) {
    if (!s) return;
    if (s->count >= 256) abort();
    flush_enc(enc);
    NSUInteger i = s->count++;
    s->names[i] = name;
    s->layers[i] = layer;
    MTLComputePassDescriptor *pass = [MTLComputePassDescriptor computePassDescriptor];
    pass.sampleBufferAttachments[0].sampleBuffer = s->buffer;
    pass.sampleBufferAttachments[0].startOfEncoderSampleIndex = i * 2;
    pass.sampleBufferAttachments[0].endOfEncoderSampleIndex = i * 2 + 1;
    *enc = [cb computeCommandEncoderWithDescriptor:pass];
}

static void report_prefill_samples(id<MTLCommandBuffer> cb, uint32_t rows) {
    KontPrefillSamples *s = objc_getAssociatedObject(cb, &prefill_sample_key);
    if (!s) return;
    MTLTimestamp cpu_end, gpu_end;
    [cb.device sampleTimestamps:&cpu_end gpuTimestamp:&gpu_end];
    if (gpu_end <= s->gpu_begin || cpu_end <= s->cpu_begin) abort();
    // Metal reports the correlated CPU clock in nanoseconds.
    double ms_per_tick = (double)(cpu_end - s->cpu_begin) / (gpu_end - s->gpu_begin) / 1e6;
    NSData *resolved = [s->buffer resolveCounterRange:NSMakeRange(0, 2*s->count)];
    if (resolved.length != 2*s->count*sizeof(MTLCounterResultTimestamp)) abort();
    const MTLCounterResultTimestamp *times = resolved.bytes;
    fprintf(stderr, "PREFILL_STAGES {\"rows\":%u,\"command_ms\":%.6f,\"ms_per_tick\":%.12g,\"passes\":[",
            rows, 1000.0*(cb.GPUEndTime-cb.GPUStartTime), ms_per_tick);
    for (NSUInteger i = 0; i < s->count; ++i) {
        uint64_t a = times[2*i].timestamp, b = times[2*i+1].timestamp;
        if (a == MTLCounterErrorValue || b == MTLCounterErrorValue || b < a || !a) abort();
        fprintf(stderr, "%s[%u,\"%s\",%llu,%llu]", i?",":"", s->layers[i], s->names[i],
                (unsigned long long)a, (unsigned long long)b);
    }
    fprintf(stderr, "]}\n");
}
