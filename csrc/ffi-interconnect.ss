;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sole Minimal Zero-Protocol Blind Interconnect Staging FFI
;;; (`csrc/ffi-interconnect.ss` -> `csrc/include/kont_interconnect_actuator.h`).
;;;
;;; Symmetric sibling of `csrc/ffi-gpu-device.ss`:
;;;   - Strictly 7 raw interconnect hardware primitives (ZERO protocol/routing,
;;;     ZERO gossip/Shannon/Law-3 logic, ZERO `.c` files in `csrc/`, ZERO raw
;;;     hand-written C shim strings — all bounds-checked vector shims are
;;;     lowered and audited at macro-expansion time via `compiler/abi/c/` CST!).
;;;   - Default zero-driver POSIX `mmap(MAP_SHARED)` + C11 Vyukov MPMC ring;
;;;     conditionally compiles Apple TB5 (`-lrdma`), Linux RoCEv2 (`-libverbs`),
;;;     and Huawei Ascend P2P (`-DKONTINUUM_HAVE_ASCEND_P2P`) without changing
;;;     a single line of Scheme control-plane code.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-interconnect#"
  (headers "kont_interconnect_actuator.h")
  (ptr-types kont_ic_handle_t)
  (c-ast
    (c-inline-fn int32_t ic_write_slice_shim
      (((kont_ic_handle_t *) h) (uint32_t off) (___SCMOBJ src) (uint32_t soff) (uint32_t nb))
      (decl ___SCMOBJ ___temp src)
      (expr-stmt (cast void ___temp))
      (if (or (not h) (not (call ___U8VECTORP src)))
        ((return (int -1))))
      (decl uint32_t cap (cast uint32_t (call ___U8VECTORSIZE src)))
      (if (or (> soff cap) (> nb (- cap soff)))
        ((return (int -1))))
      (decl (const uint8_t *) p (+ (cast (const uint8_t *) (call ___BODY_AS src ___tU8VECTOR)) soff))
      (return (call kont_ic_write_slice h off p nb)))

    (c-inline-fn int32_t ic_read_slice_shim
      (((kont_ic_handle_t *) h) (uint32_t off) (___SCMOBJ dst) (uint32_t doff) (uint32_t nb))
      (decl ___SCMOBJ ___temp dst)
      (expr-stmt (cast void ___temp))
      (if (or (not h) (not (call ___U8VECTORP dst)))
        ((return (int -1))))
      (decl uint32_t cap (cast uint32_t (call ___U8VECTORSIZE dst)))
      (if (or (> doff cap) (> nb (- cap doff)))
        ((return (int -1))))
      (decl (uint8_t *) p (+ (cast (uint8_t *) (call ___BODY_AS dst ___tU8VECTOR)) doff))
      (return (call kont_ic_read_slice h off p nb)))

    (c-inline-fn int32_t ic_harvest_cq_shim
      (((kont_ic_handle_t *) h) (int32_t budget) (___SCMOBJ tkts) (___SCMOBJ sts))
      (decl ___SCMOBJ ___temp tkts)
      (expr-stmt (cast void ___temp))
      (if (or (not h) (or (not (call ___U32VECTORP tkts)) (not (call ___U32VECTORP sts))))
        ((return (int -1))))
      (decl int32_t tcap (cast int32_t (call ___U32VECTORSIZE tkts)))
      (decl int32_t scap (cast int32_t (call ___U32VECTORSIZE sts)))
      (decl int32_t lim budget)
      (if (> lim tcap) ((set! lim tcap)))
      (if (> lim scap) ((set! lim scap)))
      (return (call kont_ic_harvest_cq
                    h lim
                    (cast (uint32_t *) (call ___BODY_AS tkts ___tU32VECTOR))
                    (cast (uint32_t *) (call ___BODY_AS sts  ___tU32VECTOR)))))

    (c-inline-fn int32_t ic_probe_caps_shim
      ((___SCMOBJ out_u8))
      (decl ___SCMOBJ ___temp out_u8)
      (expr-stmt (cast void ___temp))
      (if (not (call ___U8VECTORP out_u8))
        ((return (int -1))))
      (return (call kont_ic_probe_caps
                    (cast (uint8_t *) (call ___BODY_AS out_u8 ___tU8VECTOR))
                    (cast uint32_t (call ___U8VECTORSIZE out_u8))))))
  (fns
    ;; Sole 7 blind interconnect hardware primitives across the entire repository
    (c-kont-ic-open        (int32 nonnull-char-string int32) kont_ic_handle_t* "kont_ic_open")
    (c-kont-ic-close       (kont_ic_handle_t*) void "kont_ic_close")
    (c-kont-ic-post-tx     (kont_ic_handle_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_ic_post_tx")
    (c-kont-ic-harvest-cq  (kont_ic_handle_t* int32 scheme-object scheme-object) int32 "ic_harvest_cq_shim")
    (c-kont-ic-write-slice (kont_ic_handle_t* unsigned-int32 scheme-object unsigned-int32 unsigned-int32) int32 "ic_write_slice_shim")
    (c-kont-ic-read-slice  (kont_ic_handle_t* unsigned-int32 scheme-object unsigned-int32 unsigned-int32) int32 "ic_read_slice_shim")
    (c-kont-ic-probe-caps  (scheme-object) int32 "ic_probe_caps_shim")))
