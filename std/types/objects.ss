;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Extensible DType POO/CLOS-MOP Prototype Hierarchy, Tensor/Span
;;; Registry & Still-Slab Layout Facade (`std/types/objects.ss`).
;;;
;;; Formal Feature Name:        'extensible-dtype-prototype-and-still-slab-types
;;; Formal Implementation Name: 'clos-mop-open-dtype-hierarchy-and-zero-ffi-type-registry
;;;
;;; Replaces static closed dtype tables with an open `:clan/poo/object` +
;;; `:clan/poo/mop` prototype hierarchy:
;;;
;;;   DTypeProto.
;;;     ├── FloatDTypeProto.   (F32DType., F16DType., Bf16DType.)
;;;     ├── QuantDTypeProto.   (Fp8E4m3DType., MxFp4DType., Q8_0DType., Q4_0DType.,
;;;     │                       Q4KDType., Q5KDType., Q6KDType., Iq4XsDType., Ptq1DType.)
;;;     └── IntegerDTypeProto. (I32DType., U32DType., U64DType., U8DType.)
;;;
;;; Downstream planes can add brand-new quantization or numeric formats via
;;; `(.def NewDType. [QuantDTypeProto.] ...)` + `(register-dtype-proto! NewDType.)`
;;; + open CLOS `.defmethod`s without modifying `Std.Types`.

(import :std/list/walist
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .has? object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        "types.ss"
        "still-slab.ss")

(export
  ;; Re-export `StillSlabIface`, `:std/iter` slab iterator, seqlock & schema compiler
  (import: "still-slab.ss")

  ;; Open POO DType Prototype Hierarchy
  DTypeProto.
  FloatDTypeProto.
  QuantDTypeProto.
  IntegerDTypeProto.
  F32DType.
  F16DType.
  Bf16DType.
  Fp8E4m3DType.
  MxFp4DType.
  Q8_0DType.
  Q5_0DType.
  Q4_0DType.
  Q4KDType.
  Q5KDType.
  Q6KDType.
  Iq4XsDType.
  Ptq1DType.
  I32DType.
  U32DType.
  U64DType.
  U8DType.

  ;; Open CLOS-MOP Single & Multi-Dispatch DType Generics (+ `$clos-generic`)
  dtype-proto-block-geometry      dtype-proto-block-geometry$clos-generic
  dtype-proto-bytes-for-elems     dtype-proto-bytes-for-elems$clos-generic
  dtype-proto-quantized?          dtype-proto-quantized?$clos-generic
  dtype-proto-zero-ulp-compatible? dtype-proto-zero-ulp-compatible?$clos-generic
  dtype-byte-footprint            dtype-byte-footprint$clos-generic

  ;; Open Extensible Registry & Backward-Compatible Lookup API
  register-dtype-proto!
  dtype-proto-valid?
  dtype-spec-valid?
  dtype-registry-coherent?
  dtype-wire-id->spec
  dtype-wire-id->proto
  dtype-symbol->proto
  dtype-proto-all
  dtype-lookup
  dtype-known?
  dtype-block-elems
  dtype-block-bytes
  dtype-bytes-for-elems
  dtype-bits-per-weight
  dtype-all-specs
  DTypeRegistry.
  TensorViewOps.)

;; ============================================================================
;; 1. Extensible POO DType Prototype Hierarchy
;; ============================================================================

(.def (DTypeProto. self [])
  dtype-name: 'f32
  ggml-wire-id: 0
  block-elems: 1
  block-bytes: 4
  bits-per-weight: 32.0
  quantized?: #f
  to-dtype-spec: (lambda ()
                   (make-dtype-spec (.@ self dtype-name)
                                    (.@ self ggml-wire-id)
                                    (.@ self block-elems)
                                    (.@ self block-bytes)
                                    (.@ self bits-per-weight)
                                    (.@ self quantized?))))

(.def (FloatDTypeProto. self [DTypeProto.])
  quantized?: #f)

(.def (QuantDTypeProto. self [DTypeProto.])
  quantized?: #t)

(.def (IntegerDTypeProto. self [DTypeProto.])
  quantized?: #f)

;; Floating-point prototypes
(.def (F32DType.  self [FloatDTypeProto.]) dtype-name: 'f32  ggml-wire-id: 0  block-elems: 1 block-bytes: 4 bits-per-weight: 32.0)
(.def (F16DType.  self [FloatDTypeProto.]) dtype-name: 'f16  ggml-wire-id: 1  block-elems: 1 block-bytes: 2 bits-per-weight: 16.0)
(.def (Bf16DType. self [FloatDTypeProto.]) dtype-name: 'bf16 ggml-wire-id: 30 block-elems: 1 block-bytes: 2 bits-per-weight: 16.0)

;; Quantized prototypes
(.def (Fp8E4m3DType. self [QuantDTypeProto.]) dtype-name: 'fp8_e4m3 ggml-wire-id: 38 block-elems: 1   block-bytes: 1   bits-per-weight: 8.0)
(.def (MxFp4DType.   self [QuantDTypeProto.]) dtype-name: 'mxfp4    ggml-wire-id: 39 block-elems: 32  block-bytes: 17  bits-per-weight: 4.25)
(.def (Q8_0DType.    self [QuantDTypeProto.]) dtype-name: 'q8_0     ggml-wire-id: 8  block-elems: 32  block-bytes: 34  bits-per-weight: 8.5)
(.def (Q5_0DType.    self [QuantDTypeProto.]) dtype-name: 'q5_0     ggml-wire-id: 6  block-elems: 32  block-bytes: 22  bits-per-weight: 5.5)
(.def (Q4_0DType.    self [QuantDTypeProto.]) dtype-name: 'q4_0     ggml-wire-id: 2  block-elems: 32  block-bytes: 18  bits-per-weight: 4.5)
(.def (Q4KDType.     self [QuantDTypeProto.]) dtype-name: 'q4_k     ggml-wire-id: 12 block-elems: 256 block-bytes: 144 bits-per-weight: 4.5)
(.def (Q5KDType.     self [QuantDTypeProto.]) dtype-name: 'q5_k     ggml-wire-id: 13 block-elems: 256 block-bytes: 176 bits-per-weight: 5.5)
(.def (Q6KDType.     self [QuantDTypeProto.]) dtype-name: 'q6_k     ggml-wire-id: 14 block-elems: 256 block-bytes: 210 bits-per-weight: 6.5625)
(.def (Iq4XsDType.   self [QuantDTypeProto.]) dtype-name: 'iq4_xs   ggml-wire-id: 23 block-elems: 256 block-bytes: 136 bits-per-weight: 4.25)
(.def (Ptq1DType.    self [QuantDTypeProto.]) dtype-name: 'ptq1_0   ggml-wire-id: 40 block-elems: 128 block-bytes: 28  bits-per-weight: 1.75)

;; Integer prototypes
(.def (I32DType. self [IntegerDTypeProto.]) dtype-name: 'i32 ggml-wire-id: 26 block-elems: 1 block-bytes: 4 bits-per-weight: 32.0)
(.def (U32DType. self [IntegerDTypeProto.]) dtype-name: 'u32 ggml-wire-id: 27 block-elems: 1 block-bytes: 4 bits-per-weight: 32.0)
(.def (U64DType. self [IntegerDTypeProto.]) dtype-name: 'u64 ggml-wire-id: 28 block-elems: 1 block-bytes: 8 bits-per-weight: 64.0)
(.def (U8DType.  self [IntegerDTypeProto.]) dtype-name: 'u8  ggml-wire-id: 29 block-elems: 1 block-bytes: 1 bits-per-weight: 8.0)

;; ============================================================================
;; 2. Open CLOS-MOP Single & 2-Arg Multi-Dispatch DType Generics
;; ============================================================================

(.defgeneric dtype-proto-block-geometry (dtype))
(.defgeneric dtype-proto-bytes-for-elems (dtype n-elems))
(.defgeneric dtype-proto-quantized? (dtype))
(.defgeneric dtype-proto-zero-ulp-compatible? (weight-dtype accum-dtype))

(.defmethod (dtype-proto-block-geometry (dt (prototype DTypeProto.)))
  (cons (.@ dt block-bytes) (.@ dt block-elems)))

(.defmethod (dtype-proto-bytes-for-elems (dt (prototype DTypeProto.)) n-elems)
  (if (fx<= n-elems 0)
    0
    (let ((be (.@ dt block-elems))
          (bb (.@ dt block-bytes)))
      (unless (and (fixnum? be) (fx> be 0) (fixnum? bb) (fx> bb 0))
        (error "dtype-proto-bytes-for-elems: invalid block geometry" be bb))
      (fx* (fxquotient (fx+ n-elems (fx- be 1)) be) bb))))

(.defmethod (dtype-proto-quantized? (dt (prototype DTypeProto.))) #f)
(.defmethod (dtype-proto-quantized? (dt (prototype QuantDTypeProto.))) #t)

;; 2-argument CLOS multi-dispatch `(weight-dtype, accumulator-dtype)`:
;; Default fail-closed (`#f`); FP32 accumulator guarantees 0-ULP parity across
;; all float and quantized weights; exact integer-to-integer preserves parity.
(.defmethod (dtype-proto-zero-ulp-compatible? (w (prototype DTypeProto.))
                                              (a (prototype DTypeProto.)))
  #f)

(.defmethod (dtype-proto-zero-ulp-compatible? (w (prototype FloatDTypeProto.))
                                              (a (prototype F32DType.)))
  #t)

(.defmethod (dtype-proto-zero-ulp-compatible? (w (prototype QuantDTypeProto.))
                                              (a (prototype F32DType.)))
  #t)

(.defmethod (dtype-proto-zero-ulp-compatible? (w (prototype IntegerDTypeProto.))
                                              (a (prototype IntegerDTypeProto.)))
  (eq? (.@ w dtype-name) (.@ a dtype-name)))

;; ============================================================================
;; 3. Open Extensible Wait-Free Atomic Coherent 3-Table Registry
;; ============================================================================
;; Single atomic snapshot bundles `(protos, specs, by-wire-id)` so concurrent
;; readers observe `dom(protos) = dom(specs)` and bijective `wire-id -> sym`
;; in O(1) without locks, linear scans, or torn visibility
;; (`ConcurrentRegistryCoherenceSafety.lean`).

(def (dtype-spec-valid? sp) => :boolean
  (and (dtype-spec? sp)
       (symbol? (dtype-spec-name sp))
       (let ((wid (dtype-spec-ggml-wire-id sp))
             (be  (dtype-spec-block-elems sp))
             (bb  (dtype-spec-block-bytes sp))
             (bpw (dtype-spec-bits-per-weight sp)))
         (and (fixnum? wid) (fx>= wid 0)
              (fixnum? be)  (fx> be 0)
              (fixnum? bb)  (fx> bb 0)
              (real? bpw)   (finite? bpw) (> bpw 0.0)
              (boolean? (dtype-spec-quantized? sp))))))

(def (dtype-proto-valid? proto) => :boolean
  (and (object? proto)
       (.has? proto dtype-name)
       (.has? proto ggml-wire-id)
       (.has? proto block-elems)
       (.has? proto block-bytes)
       (.has? proto bits-per-weight)
       (let ((sym (.@ proto dtype-name))
             (wid (.@ proto ggml-wire-id))
             (be  (.@ proto block-elems))
             (bb  (.@ proto block-bytes))
             (bpw (.@ proto bits-per-weight)))
         (and (symbol? sym)
              (fixnum? wid) (fx>= wid 0)
              (fixnum? be)  (fx> be 0)
              (fixnum? bb)  (fx> bb 0)
              (real? bpw)   (finite? bpw) (> bpw 0.0)))))

(defstruct %dtype-registry-snap (protos specs by-wire-id) final: #t)

(def %dtype-registry-box
  (make-atomic-box
    (make-%dtype-registry-snap
      (make-hash-table-eq)
      (make-hash-table-eq)
      (make-hash-table-eq))))

(def (register-dtype-proto! proto)
  (unless (object? proto)
    (error "register-dtype-proto!: expected POO prototype object" proto))
  (force-object proto)
  (unless (dtype-proto-valid? proto)
    (error "register-dtype-proto!: invalid dtype prototype geometry or metadata" proto))
  (let* ((sym (.@ proto dtype-name))
         (wid (.@ proto ggml-wire-id))
         ;; Pre-materialize CLOS-MOP dispatch metadata before atomic publication
         ;; so concurrent cold-start callers never race on lazy `specializers`.
         (_bg (dtype-proto-block-geometry proto))
         (_q? (dtype-proto-quantized? proto))
         (_z? (dtype-proto-zero-ulp-compatible? proto F32DType.))
         (sp  (make-dtype-spec sym
                               wid
                               (.@ proto block-elems)
                               (.@ proto block-bytes)
                               (exact->inexact (.@ proto bits-per-weight))
                               _q?)))
    (let retry ()
      (let* ((cur  (atomic-box-ref %dtype-registry-box (memory-order acquire)))
             (ow   (%dtype-registry-snap-by-wire-id cur))
             (hit  (hash-get ow wid)))
        (when (and hit (not (eq? (dtype-spec-name hit) sym)))
          (error "register-dtype-proto!: conflicting ggml-wire-id already registered"
                 wid (dtype-spec-name hit) sym))
        (let* ((np    (hash-copy (%dtype-registry-snap-protos cur)))
               (ns    (hash-copy (%dtype-registry-snap-specs cur)))
               (nw    (hash-copy ow))
               (prev  (hash-get ns sym)))
          (when (and prev (not (fx= (dtype-spec-ggml-wire-id prev) wid)))
            (hash-remove! nw (dtype-spec-ggml-wire-id prev)))
          (hash-put! np sym proto)
          (hash-put! ns sym sp)
          (hash-put! nw wid sp)
          (let ((nxt (make-%dtype-registry-snap np ns nw)))
            (if (eq? (atomic-box-compare-and-swap! %dtype-registry-box cur nxt
                                                   (memory-order acquire-release))
                     cur)
              proto
              (retry))))))))

(for-each register-dtype-proto!
          (list F32DType. F16DType. Bf16DType.
                Fp8E4m3DType. MxFp4DType. Q8_0DType. Q5_0DType. Q4_0DType.
                Q4KDType. Q5KDType. Q6KDType. Iq4XsDType. Ptq1DType.
                I32DType. U32DType. U64DType. U8DType.))

(def (dtype-symbol->proto (sym : :symbol))
  (hash-get (%dtype-registry-snap-protos
              (atomic-box-ref %dtype-registry-box (memory-order acquire)))
            sym))

(def (dtype-proto-all) => :list
  (hash-values (%dtype-registry-snap-protos
                 (atomic-box-ref %dtype-registry-box (memory-order acquire)))))

(def (dtype-lookup (sym : :symbol))
  (hash-get (%dtype-registry-snap-specs
              (atomic-box-ref %dtype-registry-box (memory-order acquire)))
            sym))

(def (dtype-wire-id->spec (wid : :fixnum))
  (hash-get (%dtype-registry-snap-by-wire-id
              (atomic-box-ref %dtype-registry-box (memory-order acquire)))
            wid))

(def (dtype-wire-id->proto (wid : :fixnum))
  (let* ((snap (atomic-box-ref %dtype-registry-box (memory-order acquire)))
         (sp   (hash-get (%dtype-registry-snap-by-wire-id snap) wid)))
    (and sp (hash-get (%dtype-registry-snap-protos snap) (dtype-spec-name sp)))))

(def (dtype-registry-coherent?) => :boolean
  (let* ((snap (atomic-box-ref %dtype-registry-box (memory-order acquire)))
         (ps   (%dtype-registry-snap-protos snap))
         (ss   (%dtype-registry-snap-specs snap))
         (ws   (%dtype-registry-snap-by-wire-id snap))
         (n    (hash-length ps)))
    (if (and (fx> n 0)
             (fx= n (hash-length ss))
             (fx= n (hash-length ws))
             (let lp ((ks (hash-keys ps)))
               (cond
                 ((null? ks) #t)
                 (else
                   (let* ((k  (car ks))
                          (sp (hash-get ss k)))
                     (and sp
                          (dtype-spec-valid? sp)
                          (eq? (dtype-spec-name sp) k)
                          (eq? (hash-get ws (dtype-spec-ggml-wire-id sp)) sp)
                          (lp (cdr ks))))))))
      #t #f)))

(def (dtype-known? (sym : :symbol)) => :boolean
  (if (hash-get (%dtype-registry-snap-protos
                  (atomic-box-ref %dtype-registry-box (memory-order acquire)))
                sym)
    #t #f))

(def (dtype-block-elems (sym : :symbol)) => :fixnum
  (let ((sp (dtype-lookup sym)))
    (if sp (dtype-spec-block-elems sp)
      (error "unknown dtype symbol" sym))))

(def (dtype-block-bytes (sym : :symbol)) => :fixnum
  (let ((sp (dtype-lookup sym)))
    (if sp (dtype-spec-block-bytes sp)
      (error "unknown dtype symbol" sym))))

(def (dtype-bits-per-weight (sym : :symbol)) => :flonum
  (let ((sp (dtype-lookup sym)))
    (if sp (dtype-spec-bits-per-weight sp)
      (error "unknown dtype symbol" sym))))

(def (dtype-bytes-for-elems (sym : :symbol) (n-elems : :fixnum)) => :fixnum
  (let ((sp (dtype-lookup sym)))
    (unless sp (error "unknown dtype symbol" sym))
    (if (fx<= n-elems 0)
      0
      (let ((be (dtype-spec-block-elems sp))
            (bb (dtype-spec-block-bytes sp)))
        (fx* (fxquotient (fx+ n-elems (fx- be 1)) be) bb)))))

(def (dtype-all-specs) => :list
  (hash-values (%dtype-registry-snap-specs
                 (atomic-box-ref %dtype-registry-box (memory-order acquire)))))

(defmethod {:json dtype-spec}
  (lambda (self)
    (using (d self :- dtype-spec)
      (walist (list (cons "name" (symbol->string d.name))
                    (cons "ggml_wire_id" d.ggml-wire-id)
                    (cons "block_elems" d.block-elems)
                    (cons "block_bytes" d.block-bytes)
                    (cons "bits_per_weight" d.bits-per-weight)
                    (cons "quantized" d.quantized?)))))
  rebind: #t)

(def (%build-dtype-spec-index specs)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (sp)
                (when (dtype-spec? sp)
                  (hash-put! ht (dtype-spec-name sp) sp)))
              specs)
    ht))

(def (%dtype-spec-bytes-for-elems spec n-elems)
  (if (fx<= n-elems 0)
    0
    (let ((be (dtype-spec-block-elems spec))
          (bb (dtype-spec-block-bytes spec)))
      (fx* (fxquotient (fx+ n-elems (fx- be 1)) be) bb))))

(.def (DTypeRegistry. self)
  specs: (dtype-all-specs)
  ;; Memoized O(1) eq? index recomputed automatically for open-recursive children
  ;; overriding `specs: => ...` (eliminating O(N) linear scans).
  spec-index: (%build-dtype-spec-index (.@ self specs))
  lookup: (lambda (sym)
            (if (eq? self DTypeRegistry.)
              (dtype-lookup sym)
              (or (hash-get (.@ self spec-index) sym)
                  (dtype-lookup sym))))
  proto: (lambda (sym) (dtype-symbol->proto sym))
  register!: (lambda (proto) (register-dtype-proto! proto))
  known?: (lambda (sym) (if (.call self lookup sym) #t #f))
  block-elems: (lambda (sym)
                 (let ((sp (.call self lookup sym)))
                   (unless sp (error "unknown dtype symbol" sym))
                   (dtype-spec-block-elems sp)))
  block-bytes: (lambda (sym)
                 (let ((sp (.call self lookup sym)))
                   (unless sp (error "unknown dtype symbol" sym))
                   (dtype-spec-block-bytes sp)))
  bytes-for-elems: (lambda (sym n)
                     (let ((sp (.call self lookup sym)))
                       (unless sp (error "unknown dtype symbol" sym))
                       (%dtype-spec-bytes-for-elems sp n)))
  bits-per-weight: (lambda (sym)
                     (let ((sp (.call self lookup sym)))
                       (unless sp (error "unknown dtype symbol" sym))
                       (dtype-spec-bits-per-weight sp)))
  all-specs: (lambda ()
               (if (eq? self DTypeRegistry.)
                 (dtype-all-specs)
                 (.@ self specs)))
  all-protos: (lambda () (dtype-proto-all)))

(.defgeneric dtype-byte-footprint (registry sym n-elems))
(.defmethod (dtype-byte-footprint (registry (prototype DTypeRegistry.)) sym n-elems)
  (.call registry bytes-for-elems sym n-elems))
(dtype-byte-footprint DTypeRegistry. 'f32 1)

(def TensorViewOps.
  (let ((%tv-make make-tensor-view)
        (%tv-numel tensor-view-numel)
        (%tv-valid? tensor-view-valid?)
        (%bs-make make-valid-byte-span)
        (%bs-valid? byte-span-valid?)
        (%rs-make make-valid-range-slice)
        (%rs-len range-slice-len)
        (%rs-disjoint? range-slices-disjoint?))
    (.o make-view: %tv-make
        numel: %tv-numel
        valid?: %tv-valid?
        make-byte-span: %bs-make
        byte-span-valid?: %bs-valid?
        make-range-slice: %rs-make
        range-slice-len: %rs-len
        range-slices-disjoint?: %rs-disjoint?)))

(for-each force-object
          (list DTypeProto.
                FloatDTypeProto.
                QuantDTypeProto.
                IntegerDTypeProto.
                DTypeRegistry.
                TensorViewOps.))
