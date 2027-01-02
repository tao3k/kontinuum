/* Modular blind Metal actuator — Lazy MSL slicer, MTLBinaryArchive & PSO resolution. */
#pragma once

static void dev_free_lazy_lib(kont_gpu_lazy_lib_t *lz) {
    if (!lz) return;
    free(lz->src);
    free(lz->preamble);
    for (uint32_t i = 0u; i < lz->n_slices; ++i) free(lz->slices[i].name);
    free(lz->slices);
    memset(lz, 0, sizeof(*lz));
}

static MTLCompileOptions *dev_make_compile_options(int32_t fast_math) {
    MTLCompileOptions *opts = [MTLCompileOptions new];
    /* Explicitly request the highest runtime-supported MSL version so device-scope
     * fences (`atomic_thread_fence(..., memory_order_seq_cst, thread_scope_device)`)
     * and `coherent(device)` compile identically even under host binaries linked
     * against an older macOS SDK (e.g. SDK 14.4 running on macOS 15+/26+). */
    NSOperatingSystemVersion os_ver = [[NSProcessInfo processInfo] operatingSystemVersion];
    if (os_ver.majorVersion >= 26) {
        opts.languageVersion = (MTLLanguageVersion)((4u << 16) + 0u);
    } else if (os_ver.majorVersion >= 15) {
        opts.languageVersion = (MTLLanguageVersion)((3u << 16) + 2u);
    }
    if (fast_math == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    }
    return opts;
}

static void dev_init_binary_archive(kont_gpu_device_t *d) {
    @autoreleasepool {
        NSArray<NSString *> *dirs = NSSearchPathForDirectoriesInDomains(
            NSCachesDirectory, NSUserDomainMask, YES);
        if (dirs.count == 0) return;
        NSString *cacheDir = [dirs.firstObject stringByAppendingPathComponent:@"kontinuum/metal"];
        [[NSFileManager defaultManager] createDirectoryAtPath:cacheDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSOperatingSystemVersion os_ver = [[NSProcessInfo processInfo] operatingSystemVersion];
        const char *gname = d->dev.name ? d->dev.name.UTF8String : "metal";
        CC_SHA256_CTX ctx;
        CC_SHA256_Init(&ctx);
        const char *tag = "KONT_MTL_ARCHIVE_V1";
        CC_SHA256_Update(&ctx, tag, (CC_LONG)strlen(tag));
        CC_SHA256_Update(&ctx, gname, (CC_LONG)strlen(gname));
        int64_t maj = (int64_t)os_ver.majorVersion;
        int64_t min = (int64_t)os_ver.minorVersion;
        CC_SHA256_Update(&ctx, &maj, sizeof(maj));
        CC_SHA256_Update(&ctx, &min, sizeof(min));
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(digest, &ctx);
        char hex[33];
        for (int i = 0; i < 16; ++i) snprintf(hex + i * 2, 3, "%02x", digest[i]);
        hex[32] = '\0';
        NSString *archPath = [cacheDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"pso-archive-%s.metallib", hex]];
        d->bin_archive_path = archPath;
        d->bin_archive_dirty = 0;
        MTLBinaryArchiveDescriptor *adesc = [MTLBinaryArchiveDescriptor new];
        if ([[NSFileManager defaultManager] fileExistsAtPath:archPath]) {
            NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:archPath error:nil];
            unsigned long long fsz = attrs ? [attrs fileSize] : 0ULL;
            /* Guard against bloated append-only binary archives (`CE-PL-10`): reset if > 8 MiB
             * so `MTLBinaryArchive` never triggers 18s+ `MTLCompiler::generateMachOWithID` stalls. */
            if (fsz > (8ULL * 1024ULL * 1024ULL)) {
                unlink(archPath.UTF8String);
            } else {
                adesc.url = [NSURL fileURLWithPath:archPath];
            }
        }
        NSError *err = nil;
        id<MTLBinaryArchive> arch = [d->dev newBinaryArchiveWithDescriptor:adesc error:&err];
        if (!arch && adesc.url != nil) {
            adesc.url = nil;
            arch = [d->dev newBinaryArchiveWithDescriptor:adesc error:&err];
        }
        d->bin_archive = arch;
    }
}

static void dev_flush_binary_archive_locked(kont_gpu_device_t *d) {
    if (!d->bin_archive || !d->bin_archive_dirty || !d->bin_archive_path) return;
    @autoreleasepool {
        NSString *tmpPath = [NSString stringWithFormat:@"%@.%d.%llu.tmp",
                             d->bin_archive_path, (int)getpid(),
                             (unsigned long long)(uintptr_t)pthread_self()];
        NSError *err = nil;
        if ([d->bin_archive serializeToURL:[NSURL fileURLWithPath:tmpPath] error:&err]) {
            if (rename(tmpPath.UTF8String, d->bin_archive_path.UTF8String) != 0) {
                unlink(tmpPath.UTF8String);
            }
        } else {
            unlink(tmpPath.UTF8String);
        }
        d->bin_archive_dirty = 0;
    }
}

/* Pure top-level MSL entry-point indexer (zero ML/model concepts): splits a
 * large translation unit into common preamble declarations + per-function
 * slices so only actually-dispatched PSOs pay Metal LLVM frontend compile cost. */
static inline int dev_is_ident(unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_';
}

static inline int dev_match_kw(const char *s, size_t n, size_t pos, const char *kw, size_t klen) {
    if (pos + klen > n) return 0;
    if (memcmp(s + pos, kw, klen) != 0) return 0;
    if (pos + klen < n && dev_is_ident((unsigned char)s[pos + klen])) return 0;
    return 1;
}

static int dev_parse_lazy_lib(const char *src, size_t n, int32_t fast_math, kont_gpu_lazy_lib_t *out) {
    memset(out, 0, sizeof(*out));
    char *copy = (char *)malloc(n + 1u);
    char *pre  = (char *)malloc(n + 1u);
    if (!copy || !pre) { free(copy); free(pre); return 0; }
    memcpy(copy, src, n);
    copy[n] = '\0';

    uint32_t cap = 64u, cnt = 0u;
    kont_gpu_msl_slice_t *slices = (kont_gpu_msl_slice_t *)calloc(cap, sizeof(*slices));
    if (!slices) { free(copy); free(pre); return 0; }

    size_t pre_len = 0u;
    size_t i = 0u;
    int depth = 0;
    int line_start = 1;
    while (i < n) {
        unsigned char c = (unsigned char)src[i];
        /* Skip line/block comments verbatim into preamble */
        if (c == '/' && i + 1u < n && src[i + 1u] == '/') {
            size_t j = i + 2u;
            while (j < n && src[j] != '\n') ++j;
            if (j < n) ++j;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            line_start = 1;
            continue;
        }
        if (c == '/' && i + 1u < n && src[i + 1u] == '*') {
            size_t j = i + 2u;
            while (j + 1u < n && !(src[j] == '*' && src[j + 1u] == '/')) ++j;
            if (j + 1u < n) j += 2u; else j = n;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            continue;
        }
        /* Detect top-level entry declaration: `kernel` + ws + `void` + ws + ident + '(' */
        if (depth == 0 && line_start && dev_match_kw(src, n, i, "kernel", 6u)) {
            size_t p = i + 6u;
            while (p < n && (src[p] == ' ' || src[p] == '\t')) ++p;
            if (p > i + 6u && dev_match_kw(src, n, p, "void", 4u)) {
                size_t q = p + 4u;
                while (q < n && (src[q] == ' ' || src[q] == '\t')) ++q;
                size_t nm0 = q;
                while (q < n && dev_is_ident((unsigned char)src[q])) ++q;
                size_t nm_len = q - nm0;
                size_t r = q;
                while (r < n && (src[r] == ' ' || src[r] == '\t' || src[r] == '\n' || src[r] == '\r')) ++r;
                if (nm_len > 0u && r < n && src[r] == '(') {
                    /* Scan forward to end of function body `{ ... }` */
                    size_t k = r;
                    int kd = 0;
                    int saw_brace = 0;
                    while (k < n) {
                        char ch = src[k];
                        if (ch == '/' && k + 1u < n && src[k + 1u] == '/') {
                            k += 2u;
                            while (k < n && src[k] != '\n') ++k;
                            continue;
                        }
                        if (ch == '/' && k + 1u < n && src[k + 1u] == '*') {
                            k += 2u;
                            while (k + 1u < n && !(src[k] == '*' && src[k + 1u] == '/')) ++k;
                            if (k + 1u < n) k += 2u; else k = n;
                            continue;
                        }
                        if (ch == '"' || ch == '\'') {
                            char qch = ch;
                            ++k;
                            while (k < n && src[k] != qch) {
                                if (src[k] == '\\' && k + 1u < n) k += 2u; else ++k;
                            }
                            if (k < n) ++k;
                            continue;
                        }
                        if (ch == '{') { ++kd; saw_brace = 1; }
                        else if (ch == '}') {
                            --kd;
                            if (saw_brace && kd == 0) { ++k; break; }
                        }
                        ++k;
                    }
                    if (saw_brace && kd == 0) {
                        while (k < n && (src[k] == ' ' || src[k] == '\t' || src[k] == '\r')) ++k;
                        if (k < n && src[k] == '\n') ++k;
                        if (cnt == cap) {
                            uint32_t ncap = cap * 2u;
                            kont_gpu_msl_slice_t *ns = (kont_gpu_msl_slice_t *)realloc(slices, ncap * sizeof(*ns));
                            if (!ns) {
                                for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
                                free(slices); free(copy); free(pre);
                                return 0;
                            }
                            slices = ns; cap = ncap;
                        }
                        char *nm = (char *)malloc(nm_len + 1u);
                        if (!nm) {
                            for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
                            free(slices); free(copy); free(pre);
                            return 0;
                        }
                        memcpy(nm, src + nm0, nm_len);
                        nm[nm_len] = '\0';
                        slices[cnt].name = nm;
                        slices[cnt].off  = i;
                        slices[cnt].len  = k - i;
                        ++cnt;
                        i = k;
                        line_start = 1;
                        continue;
                    }
                }
            }
        }
        /* Copy non-kernel byte to preamble and track brace depth */
        if (c == '"' || c == '\'') {
            char qch = (char)c;
            size_t j = i + 1u;
            while (j < n && src[j] != qch) {
                if (src[j] == '\\' && j + 1u < n) j += 2u; else ++j;
            }
            if (j < n) ++j;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            line_start = 0;
            continue;
        }
        if (c == '{') ++depth;
        else if (c == '}' && depth > 0) --depth;
        pre[pre_len++] = (char)c;
        if (c == '\n') line_start = 1;
        else if (c != ' ' && c != '\t' && c != '\r') line_start = 0;
        ++i;
    }
    pre[pre_len] = '\0';
    if (cnt < 4u) {
        for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
        free(slices); free(copy); free(pre);
        return 0;
    }
    char *pre_trim = (char *)realloc(pre, pre_len + 1u);
    out->src          = copy;
    out->src_len      = n;
    out->preamble     = pre_trim ? pre_trim : pre;
    out->preamble_len = pre_len;
    out->slices       = slices;
    out->n_slices     = cnt;
    out->fast_math    = fast_math;
    return 1;
}

static char *dev_extract_lazy_unit_locked(const kont_gpu_lazy_lib_t *lz, const char *fn_name, int *is_single) {
    *is_single = 0;
    for (uint32_t i = 0u; i < lz->n_slices; ++i) {
        if (strcmp(lz->slices[i].name, fn_name) == 0) {
            size_t tot = lz->preamble_len + 1u + lz->slices[i].len;
            char *u = (char *)malloc(tot + 1u);
            if (!u) return NULL;
            memcpy(u, lz->preamble, lz->preamble_len);
            u[lz->preamble_len] = '\n';
            memcpy(u + lz->preamble_len + 1u, lz->src + lz->slices[i].off, lz->slices[i].len);
            u[tot] = '\0';
            *is_single = 1;
            return u;
        }
    }
    /* Fallback: function not found in slice table — copy full source */
    char *u = (char *)malloc(lz->src_len + 1u);
    if (!u) return NULL;
    memcpy(u, lz->src, lz->src_len + 1u);
    return u;
}


int32_t kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t lib_slot,
                                  const char *shader_src, int32_t fast_math) {
    if (!d || !shader_src || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    size_t src_len = strlen(shader_src);
    /* Multi-kernel translation units (>16 KiB, including ~74 KiB base_msl and
     * ~3 MiB batch_msl) are indexed lazily into preamble + per-entry slices so
     * unused kernels pay zero Metal frontend cost and hit MTLBinaryArchive. */
    if (src_len > 16384u) {
        kont_gpu_lazy_lib_t lz;
        if (dev_parse_lazy_lib(shader_src, src_len, fast_math, &lz)) {
            pthread_rwlock_wrlock(&d->lock);
            dev_free_lazy_lib(&d->lazy_libs[lib_slot]);
            d->lazy_libs[lib_slot] = lz;
            d->libs[lib_slot] = nil;
            d->lib_gens[lib_slot]++;
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }
    }
    @autoreleasepool {
        NSString *src = [NSString stringWithUTF8String:shader_src];
        if (!src) return -2;
        MTLCompileOptions *opts = dev_make_compile_options(fast_math);
        NSError *err = nil;
        /* Compile shader library outside lock to avoid blocking concurrent submissions */
        id<MTLLibrary> lib = [d->dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[gpu-dev] shader library slot=%u compile failed: %s\n",
                    lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
            return -3;
        }
        pthread_rwlock_wrlock(&d->lock);
        dev_free_lazy_lib(&d->lazy_libs[lib_slot]);
        d->libs[lib_slot] = lib;
        d->lib_gens[lib_slot]++;
        pthread_rwlock_unlock(&d->lock);
        return 0;
    }
}

static int32_t dev_find_pso_locked(const kont_gpu_device_t *d, uint32_t lib_slot,
                                   uint32_t lib_gen, const char *fn_name,
                                   int32_t has_c0, uint32_t c0,
                                   int32_t has_c1, uint32_t c1) {
    for (uint32_t i = 0u; i < d->n_dyn_psos; ++i) {
        const kont_gpu_pso_key_t *k = &d->pso_keys[i];
        if (k->lib_slot == lib_slot && k->lib_gen == lib_gen &&
            k->has_c0 == has_c0 && (!has_c0 || k->c0 == c0) &&
            k->has_c1 == has_c1 && (!has_c1 || k->c1 == c1) &&
            k->fn_name && strcmp(k->fn_name, fn_name) == 0 &&
            d->dyn_psos[i] != nil) {
            return (int32_t)i;
        }
    }
    return -1;
}

int32_t kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t lib_slot,
                                 const char *fn_name,
                                 int32_t has_c0, uint32_t c0,
                                 int32_t has_c1, uint32_t c1) {
    if (!d || !fn_name || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    @autoreleasepool {
        pthread_rwlock_rdlock(&d->lock);
        id<MTLLibrary> lib = d->libs[lib_slot];
        uint32_t lgen = d->lib_gens[lib_slot];
        int has_lazy = (d->lazy_libs[lib_slot].n_slices > 0u);
        if (!lib && !has_lazy) { pthread_rwlock_unlock(&d->lock); return -1; }
        int32_t hit = dev_find_pso_locked(d, lib_slot, lgen, fn_name, has_c0, c0, has_c1, c1);
        if (hit >= 0) { pthread_rwlock_unlock(&d->lock); return hit; }
        char *unit_src = NULL;
        int32_t unit_fm = 1;
        int is_single = 0;
        if (!lib && has_lazy) {
            unit_fm = d->lazy_libs[lib_slot].fast_math;
            unit_src = dev_extract_lazy_unit_locked(&d->lazy_libs[lib_slot], fn_name, &is_single);
        }
        id<MTLBinaryArchive> arch = d->bin_archive;
        pthread_rwlock_unlock(&d->lock);

        /* Compile shader slice + pipeline state outside lock */
        NSError *err = nil;
        if (!lib) {
            if (!unit_src) return -2;
            NSString *usrc = [NSString stringWithUTF8String:unit_src];
            free(unit_src);
            if (!usrc) return -2;
            MTLCompileOptions *opts = dev_make_compile_options(unit_fm);
            lib = [d->dev newLibraryWithSource:usrc options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "[gpu-dev] lazy compile fn=%s slot=%u failed: %s\n",
                        fn_name, lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
                return -3;
            }
            if (!is_single) {
                pthread_rwlock_wrlock(&d->lock);
                if (d->lib_gens[lib_slot] == lgen && !d->libs[lib_slot]) {
                    d->libs[lib_slot] = lib;
                }
                pthread_rwlock_unlock(&d->lock);
            }
        }
        NSString *ns = [NSString stringWithUTF8String:fn_name];
        if (!ns) return -2;
        id<MTLFunction> fn = nil;
        if (has_c0 || has_c1) {
            MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
            if (has_c0) { [fc setConstantValue:&c0 type:MTLDataTypeUInt atIndex:0]; }
            if (has_c1) { bool vb = (c1 != 0u); [fc setConstantValue:&vb type:MTLDataTypeBool atIndex:1]; }
            fn = [lib newFunctionWithName:ns constantValues:fc error:&err];
        } else {
            fn = [lib newFunctionWithName:ns];
        }
        if (!fn) {
            fprintf(stderr, "[gpu-dev] resolve_pso fn=%s slot=%u c0=%u failed: %s\n",
                    fn_name, lib_slot, c0, err ? err.localizedDescription.UTF8String : "not found");
            return -3;
        }
        id<MTLComputePipelineState> pso = nil;
        int arch_miss = 0;
        MTLComputePipelineDescriptor *pdesc = nil;
        if (arch) {
            pdesc = [MTLComputePipelineDescriptor new];
            pdesc.computeFunction = fn;
            pdesc.binaryArchives = @[arch];
            pso = [d->dev newComputePipelineStateWithDescriptor:pdesc
                                                        options:MTLPipelineOptionFailOnBinaryArchiveMiss
                                                     reflection:nil
                                                          error:nil];
            if (!pso) {
                arch_miss = 1;
                pso = [d->dev newComputePipelineStateWithDescriptor:pdesc
                                                            options:0
                                                         reflection:nil
                                                              error:&err];
            }
        } else {
            pso = [d->dev newComputePipelineStateWithFunction:fn error:&err];
        }
        if (!pso) return -4;

        pthread_rwlock_wrlock(&d->lock);
        if (arch_miss && d->bin_archive && pdesc) {
            NSError *aerr = nil;
            if ([d->bin_archive addComputePipelineFunctionsWithDescriptor:pdesc error:&aerr]) {
                d->bin_archive_dirty++;
                /* CE-PL-10: NEVER call `dev_flush_binary_archive_locked` synchronously on
                 * `resolve_pso`! Serializing MTLBinaryArchive invokes MTLCompiler synchronously
                 * (10-18s per flush under `wrlock`). Deferred exclusively to device close. */
            }
        }
        /* Double-checked dedup under write lock */
        hit = dev_find_pso_locked(d, lib_slot, lgen, fn_name, has_c0, c0, has_c1, c1);
        if (hit >= 0) { pthread_rwlock_unlock(&d->lock); return hit; }
        if (!dev_grow_psos_locked(d, d->n_dyn_psos + 1u)) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        size_t flen = strlen(fn_name);
        char *fdup = (char *)malloc(flen + 1u);
        if (!fdup) { pthread_rwlock_unlock(&d->lock); return -1; }
        memcpy(fdup, fn_name, flen + 1u);
        uint32_t id = d->n_dyn_psos++;
        d->dyn_psos[id] = pso;
        d->pso_keys[id].lib_slot = lib_slot;
        d->pso_keys[id].lib_gen  = lgen;
        d->pso_keys[id].has_c0   = has_c0;
        d->pso_keys[id].c0       = c0;
        d->pso_keys[id].has_c1   = has_c1;
        d->pso_keys[id].c1       = c1;
        d->pso_keys[id].fn_name  = fdup;
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)id;
    }
}

/* Fail-closed handle resolution: ONLY explicit `KONT_GPU_BUF_DUMMY` resolves to
 * `dummy_buf`; any freed/quarantined/out-of-bounds handle returns `nil` (`-9`). */
