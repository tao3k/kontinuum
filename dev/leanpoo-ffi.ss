;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum Zero-Serialization Direct C11 Object & Scalar FFI Binding for `LeanPoo`
;;; (`dev/leanpoo-ffi.ss`, `:tao3k/kontinuum/dev/leanpoo-ffi`).
;;;
;;; Connects Kontinuum directly to `LeanPoo`'s public C11 ABI (`leanpoo_ffi.h` +
;;; `libLeanPoo_LeanPoo.dylib`) in the same address space:
;;;   1. Wraps native `lean_object*` values as GC-finalized Gambit foreign pointers
;;;      (`lean-obj`, using `lean_mark_mt` atomic refcounting + `lean_dec` release)
;;;      and passes unboxed 64-bit bitmasks in CPU registers — ZERO JSON AND ZERO
;;;      BINARY BYTE-PACKING!
;;;   2. Injects into Kontinuum's pure-Scheme Tier-1 `FormalProofKernelCap.` slice
;;;      while keeping `csrc/` sealed at 13 GPU + 7 Interconnect hardware primitives
;;;      and all eight production Scheme planes 100% free of direct C/FFI imports.

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability)

(export
  leanpoo-ffi-abi-version
  leanpoo-ffi-obl-affected64?
  leanpoo-make-u64-table
  leanpoo-pending-mask64/table
  leanpoo-ffi-pending-mask64
  leanpoo-ffi-close-pending64
  leanpoo-make-c3-graph
  leanpoo-make-c4-graph
  leanpoo-c3-linearize/graph
  leanpoo-impact-nodes/graph
  leanpoo-ffi-c3-linearize
  leanpoo-ffi-impact-nodes
  leanpoo-ffi-hash128-hex
  make-native-leanpoo-proof-kernel-capability
  install-native-leanpoo-proof-kernel-capability!)

(declare (block) (standard-bindings) (extended-bindings))

(extern
  %c-abi-version
  %c-obl-affected64
  %c-u64-array-from-u64v
  %c-pending-mask64-handle
  %c-close-pending64
  %c-str-list-nil
  %c-str-list-cons
  %c-str-list-nonempty
  %c-str-list-head
  %c-str-list-tail
  %c-c3-graph-nil
  %c-c3-graph-cons
  %c-c3-graph-reverse
  %c-c4-graph-of-c3
  %c-c3-linearize-handle
  %c-except-is-ok
  %c-except-ok-list
  %c-except-err-code
  %c-except-err-node-str
  %c-string-cstr
  %c-impact-nodes-handle
  %c-hash128-str-obj)

(begin-foreign
  (namespace ("tao3k/kontinuum/dev/leanpoo-ffi#"
              lean-obj
              %c-abi-version
              %c-obl-affected64
              %c-u64-array-from-u64v
              %c-pending-mask64-handle
              %c-close-pending64
              %c-str-list-nil
              %c-str-list-cons
              %c-str-list-nonempty
              %c-str-list-head
              %c-str-list-tail
              %c-c3-graph-nil
              %c-c3-graph-cons
              %c-c3-graph-reverse
              %c-c4-graph-of-c3
              %c-c3-linearize-handle
              %c-except-is-ok
              %c-except-ok-list
              %c-except-err-code
              %c-except-err-node-str
              %c-string-cstr
              %c-impact-nodes-handle
              %c-hash128-str-obj))

  (c-declare #<<END-C
#include "leanpoo_ffi.h"

static ___SCMOBJ gsc_lean_obj_release(void *ptr) {
    if (ptr != NULL) {
        leanpoo_c_release_handle((lean_object *)ptr);
    }
    return ___FIX(___NO_ERR);
}

static lean_object *gsc_u64_array_from_u64v(___SCMOBJ u64v, size_t n) {
    const uint64_t *p = ___CAST(const uint64_t *, ___BODY_AS(u64v, ___tSUBTYPED));
    return leanpoo_c_u64_array_from_buf(p, n);
}
END-C
  )

  (c-define-type lean-obj
    (pointer "lean_object" (lean-obj) "gsc_lean_obj_release"))

  (define %c-abi-version
    (c-lambda () unsigned-int32 "leanpoo_c_abi_version"))
  (define %c-obl-affected64
    (c-lambda (unsigned-int64 unsigned-int64) unsigned-int8 "leanpoo_c_obl_affected64"))
  (define %c-u64-array-from-u64v
    (c-lambda (scheme-object size_t) lean-obj "gsc_u64_array_from_u64v"))
  (define %c-pending-mask64-handle
    (c-lambda (lean-obj unsigned-int64) unsigned-int64 "leanpoo_c_pending_mask64_handle"))
  (define %c-close-pending64
    (c-lambda (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64)
              unsigned-int64 "leanpoo_c_close_pending64"))

  (define %c-str-list-nil
    (c-lambda () lean-obj "leanpoo_c_str_list_nil"))
  (define %c-str-list-cons
    (c-lambda (UTF-8-string lean-obj) lean-obj "leanpoo_c_str_list_cons"))
  (define %c-str-list-nonempty
    (c-lambda (lean-obj) int "leanpoo_c_str_list_nonempty"))
  (define %c-str-list-head
    (c-lambda (lean-obj) UTF-8-string "leanpoo_c_str_list_head"))
  (define %c-str-list-tail
    (c-lambda (lean-obj) lean-obj "leanpoo_c_str_list_tail"))

  (define %c-c3-graph-nil
    (c-lambda () lean-obj "leanpoo_c_c3_graph_nil_handle"))
  (define %c-c3-graph-cons
    (c-lambda (UTF-8-string lean-obj lean-obj) lean-obj "leanpoo_c_c3_graph_cons_handle"))
  (define %c-c3-graph-reverse
    (c-lambda (lean-obj) lean-obj "leanpoo_c_c3_graph_reverse_handle"))
  (define %c-c4-graph-of-c3
    (c-lambda (lean-obj) lean-obj "leanpoo_c_c4_graph_of_c3_handle"))

  (define %c-c3-linearize-handle
    (c-lambda (lean-obj UTF-8-string) lean-obj "leanpoo_c_c3_linearize_handle"))
  (define %c-except-is-ok
    (c-lambda (lean-obj) int "leanpoo_c_except_is_ok"))
  (define %c-except-ok-list
    (c-lambda (lean-obj) lean-obj "leanpoo_c_except_ok_list"))
  (define %c-except-err-code
    (c-lambda (lean-obj) unsigned-int32 "leanpoo_c_except_err_code"))
  (define %c-except-err-node-str
    (c-lambda (lean-obj) lean-obj "leanpoo_c_except_err_node_str"))
  (define %c-string-cstr
    (c-lambda (lean-obj) UTF-8-string "leanpoo_c_string_cstr"))

  (define %c-impact-nodes-handle
    (c-lambda (lean-obj lean-obj) lean-obj "leanpoo_c_impact_nodes_handle"))
  (define %c-hash128-str-obj
    (c-lambda (UTF-8-string) lean-obj "leanpoo_c_hash128_str_obj")))

;; ---------------------------------------------------------------------------
;; Direct Native `lean_object*` Handle Operations (Zero Serialization!)
;; ---------------------------------------------------------------------------

(def (%as-str x)
  (cond ((string? x) x)
        ((symbol? x) (symbol->string x))
        (else (error "leanpoo-ffi: expected string or symbol" x))))

(def (%scm-list->lean-str-list (xs : :list))
  (let build ((rev (reverse xs)) (acc (%c-str-list-nil)))
    (if (null? rev)
      acc
      (build (cdr rev) (%c-str-list-cons (%as-str (car rev)) acc)))))

(def (%lean-str-list->scm-list lobj)
  (let lp ((cur lobj) (acc '()))
    (if (fx= 0 (%c-str-list-nonempty cur))
      (reverse acc)
      (lp (%c-str-list-tail cur)
          (cons (%c-str-list-head cur) acc)))))

(def (leanpoo-ffi-abi-version)
  (%c-abi-version))

(def (leanpoo-ffi-obl-affected64? (dep-mask : :integer) (touched-mask : :integer)) => :boolean
  (not (fx= 0 (%c-obl-affected64 dep-mask touched-mask))))

;; Construct a persistent Lean `Array UInt64` handle directly from a Scheme list or `u64vector`.
(def (leanpoo-make-u64-table masks)
  (let* ((uv (cond ((u64vector? masks) masks)
                   ((list? masks) (list->u64vector masks))
                   (else (error "leanpoo-make-u64-table: expected list or u64vector" masks))))
         (n  (min 64 (u64vector-length uv))))
    (%c-u64-array-from-u64v uv n)))

(def (leanpoo-pending-mask64/table tbl-handle (touched-mask : :integer))
  (%c-pending-mask64-handle tbl-handle touched-mask))

(def (leanpoo-ffi-pending-mask64 dep-masks-or-handle (touched-mask : :integer))
  (let ((tbl (if (or (list? dep-masks-or-handle) (u64vector? dep-masks-or-handle))
               (leanpoo-make-u64-table dep-masks-or-handle)
               dep-masks-or-handle)))
    (%c-pending-mask64-handle tbl touched-mask)))

(def (leanpoo-ffi-close-pending64
       (prev-cert-mask : :integer)
       (full-mask : :integer)
       (pending-mask : :integer)
       (discharged-mask : :integer))
  (%c-close-pending64 prev-cert-mask full-mask pending-mask discharged-mask))

;; Build a persistent `LeanPoo.Prototype.C3.Graph` handle directly in Lean memory.
(def (leanpoo-make-c3-graph (graph : :list))
  (let lp ((xs graph) (acc (%c-c3-graph-nil)))
    (if (null? xs)
      (%c-c3-graph-reverse acc)
      (let* ((entry (car xs))
             (nm (%as-str (car entry)))
             (ps (%scm-list->lean-str-list (cdr entry))))
        (lp (cdr xs) (%c-c3-graph-cons nm ps acc))))))

;; Build a persistent `LeanPoo.C4.Graph` handle from either a `C3.Graph` handle or Scheme alist.
(def (leanpoo-make-c4-graph graph-or-c3-handle)
  (let ((c3h (if (list? graph-or-c3-handle)
               (leanpoo-make-c3-graph graph-or-c3-handle)
               graph-or-c3-handle)))
    (%c-c4-graph-of-c3 c3h)))

(def (leanpoo-c3-linearize/graph c3-handle root)
  (let ((ex (%c-c3-linearize-handle c3-handle (%as-str root))))
    (if (not (fx= 0 (%c-except-is-ok ex)))
      (cons 'ok (%lean-str-list->scm-list (%c-except-ok-list ex)))
      (let ((code (%c-except-err-code ex))
            (node (%c-string-cstr (%c-except-err-node-str ex))))
        (list 'error code node)))))

(def (leanpoo-impact-nodes/graph c4-handle (changed : :list))
  (let ((res (%c-impact-nodes-handle c4-handle (%scm-list->lean-str-list changed))))
    (cons 'ok (%lean-str-list->scm-list res))))

;; Polymorphic entry points accepting EITHER persistent `lean-obj` handles OR Scheme lists.
(def (leanpoo-ffi-c3-linearize root graph-or-handle)
  (let ((c3h (if (list? graph-or-handle)
               (leanpoo-make-c3-graph graph-or-handle)
               graph-or-handle)))
    (leanpoo-c3-linearize/graph c3h root)))

(def (leanpoo-ffi-impact-nodes (changed : :list) graph-or-c4-handle)
  (let ((c4h (if (list? graph-or-c4-handle)
               (leanpoo-make-c4-graph graph-or-c4-handle)
               graph-or-c4-handle)))
    (leanpoo-impact-nodes/graph c4h changed)))

(def (leanpoo-ffi-hash128-hex payload)
  (let ((s (cond ((string? payload) payload)
                 ((u8vector? payload) (utf8->string payload))
                 (else (%as-str payload)))))
    (%c-string-cstr (%c-hash128-str-obj s))))

;; ---------------------------------------------------------------------------
;; Tier-1 `FormalProofKernelCap.` Provider Injection
;; ---------------------------------------------------------------------------

(def (make-native-leanpoo-proof-kernel-capability)
  (make-formal-proof-kernel-capability
    'leanpoo-native-c-abi
    abi-version-fn:           leanpoo-ffi-abi-version
    pending-mask-fn:          leanpoo-ffi-pending-mask64
    close-pending-mask-fn:    leanpoo-ffi-close-pending64
    linearize-inheritance-fn: leanpoo-ffi-c3-linearize
    impacted-nodes-fn:        leanpoo-ffi-impact-nodes
    attest-digest-fn:         leanpoo-ffi-hash128-hex))

(def (install-native-leanpoo-proof-kernel-capability!)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (register-formal-proof-kernel-capability! cap)
    cap))
