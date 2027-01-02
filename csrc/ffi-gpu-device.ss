;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sole Minimal Zero-Graph Blind GPU Device & Dispatch-Tape FFI
;;; (`csrc/ffi-gpu-device.ss` -> `csrc/include/kont_gpu_device.h`, ADR-0207).
;;;
;;; Strictly 13 raw GPU hardware primitives across the entire repository
;;; (ZERO GGUF parsing, ZERO SHM/OS/CPU FFI, ZERO graph, ZERO opcodes,
;;; ZERO raw hand-written C shim strings — all homogeneous vector & 256B
;;; blind-tape bounds shims are lowered and audited at macro-expansion time
;;; via `compiler/abi/c/` CST!):
;;;   - Device lifecycle & UMA/private buffers + polymorphic vector read/write/copy
;;;   - Zero-copy file byte-range weight binding (`c-kont-gpu-dev-bind-file-range`)
;;;   - Dynamic shader libraries/PSOs & blind 256B dispatch/blit tape tickets

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-gpu-device#"
  (headers "kont_gpu_device.h" "<stdlib.h>" "<string.h>")
  (ptr-types kont_gpu_device_t)
  (decls
    "#if !defined(__APPLE__) && !defined(__linux__)
      kont_gpu_device_t *kont_gpu_dev_create(void) { return NULL; }
      void     kont_gpu_dev_close(kont_gpu_device_t *d) { (void)d; }
      int32_t  kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t nb, uint32_t k) { (void)d;(void)nb;(void)k; return -1; }
      int32_t  kont_gpu_dev_bind_file_range(kont_gpu_device_t *d, const char *p, uint64_t o, uint64_t bl) { (void)d;(void)p;(void)o;(void)bl; return -1; }
      int32_t  kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t b, uint64_t off, const void *s, uint64_t nb) { (void)d;(void)b;(void)off;(void)s;(void)nb; return -1; }
      int32_t  kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t b, uint64_t off, void *dst, uint64_t nb) { (void)d;(void)b;(void)off;(void)dst;(void)nb; return -1; }
      int32_t  kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so, kont_gpu_device_t *dd, uint32_t db, uint64_t doff, uint64_t nb) { (void)sd;(void)sb;(void)so;(void)dd;(void)db;(void)doff;(void)nb; return -1; }
      int32_t  kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t s, const char *src, int32_t fm) { (void)d;(void)s;(void)src;(void)fm; return -1; }
      int32_t  kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t s, const char *fn, int32_t hc0, uint32_t c0, int32_t hc1, uint32_t c1) { (void)d;(void)s;(void)fn;(void)hc0;(void)c0;(void)hc1;(void)c1; return -1; }
      int32_t  kont_gpu_dev_submit_tape(kont_gpu_device_t *d, const void *t, uint32_t nd) { (void)d;(void)t;(void)nd; return -1; }
      int32_t  kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t tk) { (void)d;(void)tk; return -1; }
      int32_t  kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t tk) { (void)d;(void)tk; return -1; }
      void     kont_gpu_dev_release_tickets(kont_gpu_device_t *d) { (void)d; }
     #endif")
  (c-ast
    (c-inline-fn (void *) gd_homog_vec_ptr ((___SCMOBJ v))
      (decl ___SCMOBJ ___temp v)
      (expr-stmt (cast void ___temp))
      (if (call ___U8VECTORP v)  ((return (cast (void *) (call ___BODY_AS v ___tU8VECTOR)))))
      (if (call ___U32VECTORP v) ((return (cast (void *) (call ___BODY_AS v ___tU32VECTOR)))))
      (if (call ___S32VECTORP v) ((return (cast (void *) (call ___BODY_AS v ___tS32VECTOR)))))
      (if (call ___F32VECTORP v) ((return (cast (void *) (call ___BODY_AS v ___tF32VECTOR)))))
      (if (call ___U64VECTORP v) ((return (cast (void *) (call ___BODY_AS v ___tU64VECTOR)))))
      (return (cast (void *) (int 0))))

    (c-inline-fn uint64_t gd_homog_vec_nbytes ((___SCMOBJ v))
      (decl ___SCMOBJ ___temp v)
      (expr-stmt (cast void ___temp))
      (if (call ___U8VECTORP v)  ((return (cast uint64_t (call ___U8VECTORSIZE v)))))
      (if (call ___U32VECTORP v) ((return (* (cast uint64_t (call ___U32VECTORSIZE v)) (cast uint64_t (u 4))))))
      (if (call ___S32VECTORP v) ((return (* (cast uint64_t (call ___S32VECTORSIZE v)) (cast uint64_t (u 4))))))
      (if (call ___F32VECTORP v) ((return (* (cast uint64_t (call ___F32VECTORSIZE v)) (cast uint64_t (u 4))))))
      (if (call ___U64VECTORP v) ((return (* (cast uint64_t (call ___U64VECTORSIZE v)) (cast uint64_t (u 8))))))
      (return (cast uint64_t (u 0))))

    (c-inline-fn int32_t gd_write_buf_shim
      (((kont_gpu_device_t *) d) (uint32_t bid) (uint64_t off) (___SCMOBJ src) (uint64_t nb))
      (decl (void *) p (call gd_homog_vec_ptr src))
      (decl uint64_t cap (call gd_homog_vec_nbytes src))
      (if (or (not d) (or (not p) (> nb cap)))
        ((return (int -1))))
      (return (call kont_gpu_dev_write_buf d bid off p nb)))

    (c-inline-fn int32_t gd_read_buf_shim
      (((kont_gpu_device_t *) d) (uint32_t bid) (uint64_t off) (___SCMOBJ dst) (uint64_t nb))
      (decl (void *) p (call gd_homog_vec_ptr dst))
      (decl uint64_t cap (call gd_homog_vec_nbytes dst))
      (if (or (not d) (or (not p) (> nb cap)))
        ((return (int -1))))
      (return (call kont_gpu_dev_read_buf d bid off p nb)))

    (c-inline-fn int32_t gd_submit_tape_shim
      (((kont_gpu_device_t *) d) (___SCMOBJ tape_u8) (uint32_t nd))
      (decl ___SCMOBJ ___temp tape_u8)
      (expr-stmt (cast void ___temp))
      (if (or (not d)
              (or (not (call ___U8VECTORP tape_u8))
                  (> (* (cast uint64_t nd) (cast uint64_t KONT_GPU_DISP_BYTES))
                     (cast uint64_t (call ___U8VECTORSIZE tape_u8)))))
        ((return (int -1))))
      (return (call kont_gpu_dev_submit_tape
                    d
                    (cast (const void *) (call ___BODY_AS tape_u8 ___tU8VECTOR))
                    nd))))
  (fns
    ;; Sole 13 blind GPU hardware primitives across the entire repository
    (c-kont-gpu-dev-create          () kont_gpu_device_t* "kont_gpu_dev_create")
    (c-kont-gpu-dev-close           (kont_gpu_device_t*) void "kont_gpu_dev_close")
    (c-kont-gpu-dev-alloc-buf       (kont_gpu_device_t* unsigned-int64 unsigned-int32) int32 "kont_gpu_dev_alloc_buf")
    (c-kont-gpu-dev-bind-file-range (kont_gpu_device_t* nonnull-UTF-8-string unsigned-int64 unsigned-int64) int32 "kont_gpu_dev_bind_file_range")
    (c-kont-gpu-dev-write-buf       (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int64) int32 "gd_write_buf_shim")
    (c-kont-gpu-dev-read-buf        (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int64) int32 "gd_read_buf_shim")
    (c-kont-gpu-dev-copy-buf        (kont_gpu_device_t* unsigned-int32 unsigned-int64 kont_gpu_device_t* unsigned-int32 unsigned-int64 unsigned-int64) int32 "kont_gpu_dev_copy_buf")
    (c-kont-gpu-dev-load-library    (kont_gpu_device_t* unsigned-int32 nonnull-char-string int32) int32 "kont_gpu_dev_load_library")
    (c-kont-gpu-dev-resolve-pso     (kont_gpu_device_t* unsigned-int32 nonnull-char-string int32 unsigned-int32 int32 unsigned-int32) int32 "kont_gpu_dev_resolve_pso")
    (c-kont-gpu-dev-submit-tape     (kont_gpu_device_t* scheme-object unsigned-int32) int32 "gd_submit_tape_shim")
    (c-kont-gpu-dev-poll-ticket     (kont_gpu_device_t* int32) int32 "kont_gpu_dev_poll_ticket")
    (c-kont-gpu-dev-wait-ticket     (kont_gpu_device_t* int32) int32 "kont_gpu_dev_wait_ticket")
    (c-kont-gpu-dev-release-tickets (kont_gpu_device_t*) void "kont_gpu_dev_release_tickets")))
