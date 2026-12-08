;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware/OS-Only Domain FFI (`csrc/ffi-shm.ss`, ADR-0188):
;;;   - 5 minimal domain-agnostic POSIX `mmap` OS syscall primitives
;;;     (file-backed `MAP_SHARED` cross-process page sharing and anonymous
;;;     page-aligned `MAP_PRIVATE | MAP_ANON` VM staging buffers).
;;;   - 3 Apple Silicon OS `sysctl`/Mach QoS probes.
;;;   - 6 OpenJev-4B Metal/CPU neural decision-head bindings.
;;;
;;; All slab-ring state machines, batch orchestration, striped AEAD TCP lanes,
;;; and Castagnoli CRC32C-64 digests live in pure Scheme.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-shm#"
  (headers "<fcntl.h>" "<stdatomic.h>" "<stdint.h>" "<string.h>" "<sys/mman.h>" "<sys/stat.h>" "<unistd.h>" "kont_silicon_concurrency.h" "kont_idwr.h" "kont_idwr_head.h")
  (ptr-types kont_openjev_head_t kont_metal_openjev_head_t)
  (decls
    "static int32_t kont_mmap_open_shim(const char *path, uint64_t total_bytes, int32_t mode, ___SCMOBJ out_u64) {
      if ((size_t)___U64VECTORSIZE(out_u64) < 2u) return 0;
      uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR));
      if (mode == 2) {
        long ps = sysconf(_SC_PAGESIZE);
        uint64_t pg = (ps > 0) ? (uint64_t)ps : 4096ULL;
        uint64_t req = (total_bytes == 0ULL) ? pg : total_bytes;
        uint64_t sz = ((req + pg - 1ULL) / pg) * pg;
        void *p = mmap(NULL, (size_t)sz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) return 0;
        op[0] = (uint64_t)(uintptr_t)p;
        op[1] = sz;
        return 1;
      }
      if (!path || !path[0]) return 0;
      int do_create = (mode == 1);
      int fd = do_create ? open(path, O_RDWR | O_CREAT | O_TRUNC, 0600) : open(path, O_RDWR, 0);
      if (fd < 0) return 0;
      uint64_t sz = total_bytes;
      if (do_create) {
        if (sz == 0ULL || ftruncate(fd, (off_t)sz) != 0) { close(fd); unlink(path); return 0; }
      } else {
        struct stat st;
        if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return 0; }
        sz = (uint64_t)st.st_size;
      }
      void *p = mmap(NULL, (size_t)sz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
      close(fd);
      if (p == MAP_FAILED) { if (do_create) unlink(path); return 0; }
      op[0] = (uint64_t)(uintptr_t)p;
      op[1] = sz;
      return 1;
    }"
    "static void kont_mmap_close_shim(uint64_t addr, uint64_t total_bytes, const char *path, int32_t do_unlink) {
      if (addr != 0ULL && total_bytes > 0ULL) munmap((void*)(uintptr_t)addr, (size_t)total_bytes);
      if (do_unlink && path && path[0]) unlink(path);
    }"
    "static uint64_t kont_mmap_atomic_u64_shim(uint64_t addr, uint64_t off, int32_t op, uint64_t expected, uint64_t desired) {
      if (addr == 0ULL) return 0ULL;
      _Atomic uint64_t *p = (_Atomic uint64_t *)((uint8_t *)(uintptr_t)addr + (size_t)off);
      if (op == 0) return atomic_load_explicit(p, memory_order_acquire);
      if (op == 1) { atomic_store_explicit(p, desired, memory_order_release); return desired; }
      if (op == 2) { uint64_t exp = expected; atomic_compare_exchange_strong_explicit(p, &exp, desired, memory_order_acq_rel, memory_order_acquire); return exp; }
      if (op == 3) return atomic_fetch_add_explicit(p, desired, memory_order_relaxed);
      return 0ULL;
    }"
    "static int32_t kont_mmap_copy_u8_shim(uint64_t addr, uint64_t off, ___SCMOBJ u8v, uint32_t u8off, uint32_t len, int32_t dir) {
      if (addr == 0ULL) return 0;
      if (len == 0u) return 1;
      uint8_t *mp = (uint8_t *)(uintptr_t)addr + (size_t)off;
      if (dir == 2) { memset(mp, (int)(u8off & 0xFFu), (size_t)len); return 1; }
      size_t vlen = (size_t)___U8VECTORSIZE(u8v);
      if ((size_t)u8off > vlen || (size_t)len > vlen - (size_t)u8off) return 0;
      uint8_t *vp = ___CAST(uint8_t*, ___BODY_AS(u8v, ___tU8VECTOR)) + (size_t)u8off;
      if (dir == 0) memcpy(mp, vp, (size_t)len);
      else if (dir == 1) memcpy(vp, mp, (size_t)len);
      else return 0;
      return 1;
    }"
    "static void kont_mmap_memcpy_addr_shim(uint64_t dst, uint64_t src, uint64_t len) {
      if (dst != 0ULL && src != 0ULL && len > 0ULL) memcpy((void*)(uintptr_t)dst, (const void*)(uintptr_t)src, (size_t)len);
    }"
    "static int32_t kont_sil_probe_u64_shim(___SCMOBJ out12) { if ((size_t)___U64VECTORSIZE(out12) < 12u) return 0; return kont_silicon_probe_u64(___CAST(uint64_t*, ___BODY_AS(out12, ___tU64VECTOR))); }"
    "static int32_t kont_oj_eval_shim(kont_openjev_head_t *h, ___SCMOBJ qh, ___SCMOBJ oh, uint32_t k, double temp, uint32_t qbits, ___SCMOBJ out_p, ___SCMOBJ out_m) { if (!h || k < 2u || k > 20u || (size_t)___F32VECTORSIZE(qh) < 2560u || (size_t)___F32VECTORSIZE(oh) < (size_t)k*2560u || (size_t)___F32VECTORSIZE(out_p) < 21u || (size_t)___U32VECTORSIZE(out_m) < 3u) return 0; kont_idwr_result_t r; int32_t ok = (qbits == 0u || qbits >= 32u) ? kont_openjev_head_eval_f32(h, ___CAST(const float*, ___BODY_AS(qh, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(oh, ___tF32VECTOR)), k, (float)temp, &r) : kont_openjev_head_eval_quant_f32(h, ___CAST(const float*, ___BODY_AS(qh, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(oh, ___tF32VECTOR)), k, (float)temp, qbits, &r); if (!ok) return 0; float *op = ___CAST(float*, ___BODY_AS(out_p, ___tF32VECTOR)); for (uint32_t i = 0u; i < 20u; ++i) op[i] = r.probs[i]; op[20] = r.confidence; uint32_t *om = ___CAST(uint32_t*, ___BODY_AS(out_m, ___tU32VECTOR)); om[0]=r.chosen_slot; om[1]=r.num_options; om[2]=r.flags; return 1; }"
    "static int32_t kont_metal_oj_eval_shim(kont_metal_openjev_head_t *mh, ___SCMOBJ qh, ___SCMOBJ oh, uint32_t k, double temp, uint32_t nwaves, ___SCMOBJ out_p, ___SCMOBJ out_m, ___SCMOBJ out_hw) { if (!mh || k < 2u || k > 20u || (size_t)___F32VECTORSIZE(qh) < 2560u || (size_t)___F32VECTORSIZE(oh) < (size_t)k*2560u || (size_t)___F32VECTORSIZE(out_p) < 21u || (size_t)___U32VECTORSIZE(out_m) < 3u || (size_t)___F64VECTORSIZE(out_hw) < 1u) return 0; kont_idwr_result_t r; double hw_us = 0.0; if (!kont_metal_openjev_head_eval(mh, ___CAST(const float*, ___BODY_AS(qh, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(oh, ___tF32VECTOR)), k, (float)temp, nwaves, &r, &hw_us)) return 0; float *op = ___CAST(float*, ___BODY_AS(out_p, ___tF32VECTOR)); for (uint32_t i = 0u; i < 20u; ++i) op[i] = r.probs[i]; op[20] = r.confidence; uint32_t *om = ___CAST(uint32_t*, ___BODY_AS(out_m, ___tU32VECTOR)); om[0]=r.chosen_slot; om[1]=r.num_options; om[2]=r.flags; ___CAST(double*, ___BODY_AS(out_hw, ___tF64VECTOR))[0] = hw_us; return 1; }")
  (fns
    ;; Minimal Domain-Agnostic POSIX mmap OS Primitives (5)
    (c-kont-mmap-open                 (nonnull-char-string unsigned-int64 int32 scheme-object) int32 "kont_mmap_open_shim")
    (c-kont-mmap-close                (unsigned-int64 unsigned-int64 nonnull-char-string int32) void "kont_mmap_close_shim")
    (c-kont-mmap-atomic-u64           (unsigned-int64 unsigned-int64 int32 unsigned-int64 unsigned-int64) unsigned-int64 "kont_mmap_atomic_u64_shim")
    (c-kont-mmap-copy-u8              (unsigned-int64 unsigned-int64 scheme-object unsigned-int32 unsigned-int32 int32) int32 "kont_mmap_copy_u8_shim")
    (c-kont-mmap-memcpy-addr          (unsigned-int64 unsigned-int64 unsigned-int64) void "kont_mmap_memcpy_addr_shim")
    ;; Apple Silicon Platform Topology & Mach QoS OS Probes (3)
    (c-kont-silicon-probe-u64         (scheme-object) int32 "kont_sil_probe_u64_shim")
    (c-kont-silicon-apply-lane-qos    (unsigned-int32) int32 "kont_silicon_apply_lane_qos")
    (c-kont-silicon-current-qos       () unsigned-int32 "kont_silicon_current_qos_class")
    ;; Single-Backbone OpenJev-4B Native Metal/CPU Decision Head (6)
    (c-kont-openjev-head-open         (nonnull-char-string) kont_openjev_head_t* "kont_openjev_head_open")
    (c-kont-openjev-head-close        (kont_openjev_head_t*) void "kont_openjev_head_close")
    (c-kont-openjev-head-eval         (kont_openjev_head_t* scheme-object scheme-object unsigned-int32 double unsigned-int32 scheme-object scheme-object) int32 "kont_oj_eval_shim")
    (c-kont-metal-openjev-head-open   (nonnull-char-string) kont_metal_openjev_head_t* "kont_metal_openjev_head_open")
    (c-kont-metal-openjev-head-close  (kont_metal_openjev_head_t*) void "kont_metal_openjev_head_close")
    (c-kont-metal-openjev-head-eval   (kont_metal_openjev_head_t* scheme-object scheme-object unsigned-int32 double unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_metal_oj_eval_shim")))
