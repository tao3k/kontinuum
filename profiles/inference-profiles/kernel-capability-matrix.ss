;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Idiomatic POO + `:clan/poo/mop` Kernel Capability Matrix & Completeness Contract
;;; (`profiles/inference-profiles/kernel-capability-matrix.ss`):
;;;
;;;   Eliminates silent dtype/op/regime drift (such as `Q4_0` silently falling off
;;;   `FastCommodity B=1`, `FusedQKV`, and `FusedSwiGLU`) by governing EVERY frontier
;;;   and quantized weight dtype from ONE single-source table (`+dtype-capability-specs+`)
;;;   and enforcing `TargetKernelMatrixContract` (`KernelMatrixCompletenessConstraint`)
;;;   fail-closed via `.new/checked` and CLOS multi-argument `.defgeneric`/`.defmethod`.

(import (only-in :clan/poo/object .def .o .@ .cc .call .mix)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defgeneric .defmethod .new/checked prototype-instance?)
        (only-in :clan/poo/types/object-contract diagnose)
        (only-in :tao3k/kontinuum/compiler/abi/spec-tables +dtype-capability-specs+)
        "types.ss"
        "configs.ss")

(export DtypeCapability.
        DtypeCapabilityClass
        TargetKernelMatrix.
        TargetKernelMatrixClass
        +canonical-frontier-dtype-rows+
        +canonical-frontier-dtype-syms+
        AppleM2ProCapabilityMatrix.
        AppleM4MaxCapabilityMatrix.
        CudaSm90CapabilityMatrix.
        PortableCpuCapabilityMatrix.
        matrix-row-for-dtype
        matrix-supports?
        resolve-kernel-capability)

;;; =========================================================================
;;; 1. DtypeCapability. Prototype & Checked Class (Built from Single-Source Table)
;;; =========================================================================

(.def (DtypeCapability. self [ProfileBase.])
  .contract: DtypeCapabilityContract
  dtype-sym: 'bf16
  c-enum: 'KONT_DTYPE_BF16
  ext-slot: 0
  msl-name: "bf16"
  block-elems: 16
  tiled-amx?: #t
  fused-swiglu?: #t
  fused-multi?: #t
  fast-b1-gemv?: #t
  fast-b1-swiglu?: #t
  fast-b1-multi?: #t
  audit-0ulp?: #t
  max-sram-bytes: 16384
  .supports-op?: (lambda (op)
                   (case op
                     ((tiled-amx)      (.@ self tiled-amx?))
                     ((fused-swiglu)   (.@ self fused-swiglu?))
                     ((fused-multi)    (.@ self fused-multi?))
                     ((fast-b1-gemv)   (.@ self fast-b1-gemv?))
                     ((fast-b1-swiglu) (.@ self fast-b1-swiglu?))
                     ((fast-b1-multi)  (.@ self fast-b1-multi?))
                     ((audit-0ulp)     (.@ self audit-0ulp?))
                     (else #f)))
  .lower: (lambda ()
            (.call self .validate)
            `((dtype-sym . ,(.@ self dtype-sym))
              (c-enum . ,(.@ self c-enum))
              (ext-slot . ,(.@ self ext-slot))
              (msl-name . ,(.@ self msl-name))
              (block-elems . ,(.@ self block-elems))
              (max-sram-bytes . ,(.@ self max-sram-bytes)))))

(def DtypeCapabilityClass
  (make-checked-profile-class DtypeCapability. DtypeCapabilityContract 'DtypeCapabilityClass))

;; Project every row of Plane-1 `+dtype-capability-specs+` directly into a
;; construction-time contract-validated `DtypeCapability.` POO object.
(def (spec-row->dtype-capability row)
  (let* ((slot     (list-ref row 0))
         (dsym     (list-ref row 1))
         (cenum    (string->symbol (list-ref row 2)))
         (msl      (list-ref row 3))
         (belm     (list-ref row 7))
         (sram     (list-ref row 8))
         (caps     (list-ref row 9))
         (has?     (lambda (c) (if (memq c caps) #t #f))))
    (.new/checked DtypeCapabilityClass
      dtype-sym: dsym
      c-enum: cenum
      ext-slot: slot
      msl-name: msl
      block-elems: belm
      tiled-amx?: (has? 'tiled-amx)
      fused-swiglu?: (has? 'fused-swiglu)
      fused-multi?: (has? 'fused-multi)
      fast-b1-gemv?: (has? 'fast-b1-gemv)
      fast-b1-swiglu?: (has? 'fast-b1-swiglu)
      fast-b1-multi?: (has? 'fast-b1-multi)
      audit-0ulp?: (has? 'audit-0ulp)
      max-sram-bytes: sram)))

(def +canonical-frontier-dtype-rows+
  (map spec-row->dtype-capability +dtype-capability-specs+))

(def +canonical-frontier-dtype-syms+
  (map (lambda (r) (.@ r dtype-sym)) +canonical-frontier-dtype-rows+))

;;; =========================================================================
;;; 2. TargetKernelMatrix. Prototype Hierarchy + Completeness Contract
;;; =========================================================================

(.def (TargetKernelMatrix. self [ProfileBase.])
  .contract: TargetKernelMatrixContract
  profile-id: 'apple8-m2pro-kernel-matrix
  backend: 'apple-metal
  silicon-target: 'apple8-m2pro
  max-sram-bytes: 32768
  require-full-fast-b1?: #t
  require-full-fusion?: #t
  required-dtypes: +canonical-frontier-dtype-syms+
  dtype-rows: +canonical-frontier-dtype-rows+
  .row-for: (lambda (dtype-sym)
              (let lp ((xs (.@ self dtype-rows)))
                (cond
                 ((null? xs) #f)
                 ((eq? (.@ (car xs) dtype-sym) dtype-sym) (car xs))
                 (else (lp (cdr xs))))))
  .supports?: (lambda (dtype-sym op)
                (let ((r (.call self .row-for dtype-sym)))
                  (and r (.call r .supports-op? op))))
  .lower: (lambda ()
            (.call self .validate)
            `((profile-id . ,(.@ self profile-id))
              (backend . ,(.@ self backend))
              (silicon-target . ,(.@ self silicon-target))
              (max-sram-bytes . ,(.@ self max-sram-bytes))
              (dtype-count . ,(length (.@ self dtype-rows)))
              (dtypes . ,(map (lambda (r) (.call r .lower)) (.@ self dtype-rows))))))

(def TargetKernelMatrixClass
  (make-checked-profile-class TargetKernelMatrix. TargetKernelMatrixContract 'TargetKernelMatrixClass))

(.def (AppleM2ProCapabilityMatrix. @ TargetKernelMatrix.)
  profile-id: 'apple8-m2pro-kernel-matrix
  backend: 'apple-metal
  silicon-target: 'apple8-m2pro
  max-sram-bytes: 32768
  require-full-fast-b1?: #t
  require-full-fusion?: #t)

(.def (AppleM4MaxCapabilityMatrix. @ AppleM2ProCapabilityMatrix.)
  profile-id: 'apple9-m4max-kernel-matrix
  silicon-target: 'apple9-m3m4)

(.def (CudaSm90CapabilityMatrix. @ TargetKernelMatrix.)
  profile-id: 'cuda-sm90-kernel-matrix
  backend: 'cuda
  silicon-target: 'cuda-sm90
  max-sram-bytes: 49152
  require-full-fast-b1?: #f
  require-full-fusion?: #t)

(.def (PortableCpuCapabilityMatrix. @ TargetKernelMatrix.)
  profile-id: 'portable-cpu-kernel-matrix
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  max-sram-bytes: 32768
  require-full-fast-b1?: #f
  require-full-fusion?: #f)

;;; =========================================================================
;;; 3. `:clan/poo/mop` Single- & Multi-Argument Dispatch (with Audit0ULP Guard)
;;; =========================================================================

(.defgeneric (matrix-row-for-dtype target dtype-sym) slot: .row-for)
(.defgeneric (matrix-supports? target dtype-sym op) slot: .supports?)

;; Multi-argument CLOS generic resolving `(target, dtype, op, regime)` -> route descriptor.
;; `(qualifier around)` enforces Lean `AuditNonDowngrade`: `audit` regime can NEVER
;; execute a `fast-b1-*` FastCommodity kernel and automatically routes to certified 0-ULP!
(.defgeneric resolve-kernel-capability (target dtype-sym op regime))

(.defmethod (resolve-kernel-capability (target (prototype TargetKernelMatrix.))
                                       dtype-sym
                                       op
                                       (regime (eql 'audit)))
  (qualifier around)
  (let ((safe-op (case op
                   ((fast-b1-gemv)   'tiled-amx)
                   ((fast-b1-swiglu) 'fused-swiglu)
                   ((fast-b1-multi)  'fused-multi)
                   (else op))))
    (call-next-method target dtype-sym safe-op 'audit)))

(.defmethod (resolve-kernel-capability (target (prototype TargetKernelMatrix.))
                                       dtype-sym
                                       op
                                       regime)
  (.call target .validate)
  (let ((row (.call target .row-for dtype-sym)))
    (unless row
      (error "TargetKernelMatrix fail-closed: unregistered weight dtype"
             (.@ target profile-id) dtype-sym))
    (unless (.call row .supports-op? op)
      (error "TargetKernelMatrix fail-closed: unsupported (dtype, op) cell"
             (.@ target profile-id) dtype-sym op regime))
    (let ((target-sym (.@ target silicon-target))
          (dtype-val  dtype-sym)
          (slot-val   (.@ row ext-slot))
          (msl-val    (.@ row msl-name))
          (op-val     op)
          (reg-val    regime)
          (audit-val  (or (eq? regime 'audit)
                          (not (memq op '(fast-b1-gemv fast-b1-swiglu fast-b1-multi)))))
          (sram-val   (.@ row max-sram-bytes)))
      (.o target: target-sym
          dtype: dtype-val
          ext-slot: slot-val
          msl-name: msl-val
          op: op-val
          regime: reg-val
          audit-0ulp?: audit-val
          max-sram-bytes: sram-val))))
