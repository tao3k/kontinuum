;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Third Blind Substrate FFI Pillar: Zero-Serialization Formal Proof Microkernel
;;; (`csrc/ffi-proof-kernel.ss` -> `csrc/include/kont_proof_kernel_actuator.h`).
;;;
;;; Symmetric sibling of `csrc/ffi-gpu-device.ss` (13 GPU primitives) and
;;; `csrc/ffi-interconnect.ss` (7 Interconnect primitives):
;;;   - Hotpath `closePending`, `oblAffected`, `u64vector` scan, and borrowed
;;;     `lean_object*` `ByteArray` slab scan compile via `(gvm-inline-fns ...)`
;;;     directly into `##c-code` inside the GVM host function (`~3-12 ns` in AOT,
;;;     ZERO `___CFUN_` wrapper frame, ZERO heap allocation, ZERO GC pressure,
;;;     ZERO atomic RC cache-line bouncing across `-:pN` SMP threads).
;;;   - Outer `lean_object*` handle lifetime is owned symbiotically by Gambit's
;;;     GC foreign-pointer release hook (`kont_pk_gsc_release_obj`) or marked
;;;     persistent (`m_rc == 0`) for immortal boot tables/graphs.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-proof-kernel#"
  (headers "kont_proof_kernel_actuator.h")
  (decls
    "static ___SCMOBJ kont_pk_gsc_release_obj(void *p) { if (p != NULL) { kont_pk_release_handle((kont_lean_obj_t *)p); } return ___FIX(___NO_ERR); }"
    "static inline int64_t kont_pk_pending_slab_scm_fx(___SCMOBJ fobj, int64_t touched_fx) { ___SCMOBJ ___temp = fobj; (void)___temp; if (!___FOREIGNP(fobj)) return INT64_C(-1); return kont_pk_pending_slab_ptr_fx(___CAST(const kont_lean_obj_t *, ___FOREIGN_PTR_FIELD(fobj)), touched_fx); }"
    "static inline kont_lean_obj_t *kont_pk_make_slab_shim(___SCMOBJ u64v, uint32_t n, int32_t persistent) { ___SCMOBJ ___temp = u64v; (void)___temp; if (!___U64VECTORP(u64v)) return NULL; uint32_t cap = (uint32_t)___U64VECTORSIZE(u64v); uint32_t lim = (n < cap) ? n : cap; return kont_pk_make_u64_slab_from_buf(___CAST(const uint64_t *, ___BODY_AS(u64v, ___tU64VECTOR)), lim, persistent); }"
    "static inline int64_t kont_pk_eval_oracle_law_scm(const char *law_name, ___SCMOBJ u64v, int32_t n) { ___SCMOBJ ___temp = u64v; (void)___temp; if (n <= 0) return kont_pk_eval_oracle_law_buf(law_name, NULL, 0u); if (!___U64VECTORP(u64v)) return INT64_C(-9223372036854775807); uint32_t cap = (uint32_t)___U64VECTORSIZE(u64v); uint32_t lim = ((uint32_t)n < cap) ? (uint32_t)n : cap; return kont_pk_eval_oracle_law_buf(law_name, ___CAST(const uint64_t *, ___BODY_AS(u64v, ___tU64VECTOR)), lim); }")
  (types
    (kont_lean_obj (pointer "kont_lean_obj_t" (kont_lean_obj) "kont_pk_gsc_release_obj")))
  (gvm-inline-fns
    (c-kont-pk-abi-version      () -> fixnum kont_pk_abi_version_fx)
    (c-kont-pk-obl-affected-fx  ((dep fixnum) (touched fixnum)) -> bool kont_pk_obl_affected_fx)
    (c-kont-pk-close-pending-fx ((prev fixnum) (full fixnum) (pend fixnum) (disch fixnum)) -> fixnum kont_pk_close_pending_fx)
    (c-kont-pk-pending-u64v-fx  ((u64v u64vector) (n fixnum) (touched fixnum)) -> fixnum kont_pk_pending_u64v_fx)
    (c-kont-pk-pending-slab-fx  ((slab scmobj) (touched fixnum)) -> fixnum kont_pk_pending_slab_scm_fx))
  (fns
    (c-kont-pk-make-u64-slab     (scheme-object unsigned-int32 int32) kont_lean_obj "kont_pk_make_slab_shim")
    (c-kont-pk-str-list-nil      () kont_lean_obj "kont_pk_str_list_nil")
    (c-kont-pk-str-list-cons     (UTF-8-string kont_lean_obj) kont_lean_obj "kont_pk_str_list_cons")
    (c-kont-pk-str-list-nonempty (kont_lean_obj) int32 "kont_pk_str_list_nonempty")
    (c-kont-pk-str-list-head     (kont_lean_obj) UTF-8-string "kont_pk_str_list_head")
    (c-kont-pk-str-list-tail     (kont_lean_obj) kont_lean_obj "kont_pk_str_list_tail")
    (c-kont-pk-c3-graph-cons     (UTF-8-string kont_lean_obj kont_lean_obj) kont_lean_obj "kont_pk_c3_graph_cons")
    (c-kont-pk-c3-graph-finalize (kont_lean_obj int32) kont_lean_obj "kont_pk_c3_graph_finalize")
    (c-kont-pk-c4-graph-of-c3    (kont_lean_obj int32) kont_lean_obj "kont_pk_c4_graph_of_c3")
    (c-kont-pk-c3-linearize      (kont_lean_obj UTF-8-string) kont_lean_obj "kont_pk_c3_linearize")
    (c-kont-pk-except-status     (kont_lean_obj) int32 "kont_pk_except_status")
    (c-kont-pk-except-payload    (kont_lean_obj) kont_lean_obj "kont_pk_except_payload")
    (c-kont-pk-string-cstr       (kont_lean_obj) UTF-8-string "kont_pk_string_cstr")
    (c-kont-pk-impact-nodes      (kont_lean_obj kont_lean_obj) kont_lean_obj "kont_pk_impact_nodes")
    (c-kont-pk-quint-op          (int32 UTF-8-string UTF-8-string UTF-8-string) UTF-8-string "kont_pk_quint_op_cstr")
    (c-kont-pk-eval-oracle-law   (UTF-8-string scheme-object int32) int64 "kont_pk_eval_oracle_law_scm")))
