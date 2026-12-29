;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Model Lifecycle Capability Slice
;;; (`std/contracts/model-lifecycle-capability.ss`).
;;;
;;; Replaces the unsynchronized mutable `*model-load-hooks*` and
;;; `*model-destroy-hooks*` `set!` list globals in
;;; `runtime/inference-engine/model-objects.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol:
;;;   - `ModelLifecycleCap.` (`runtime.model-lifecycle`) checked by
;;;     `:clan/poo/type` `Record` `ProcedureType` + CLOS `contract-and`,
;;;   - `DefaultRegistryModelLifecycle.` backed by idempotent, duplicate-free
;;;     wait-free CAS hook sets (`register-model-load-hook-cap!`,
;;;     `register-model-destroy-hook-cap!`, `unregister-model-load-hook-cap!`,
;;;     `unregister-model-destroy-hook-cap!`),
;;;   - Actor-scoped `with-model-lifecycle-capability` override isolating
;;;     concurrent tests without mutating or leaking global hooks.
;;;
;;; Proven in `RuntimeDiMopAndBuildSpecSafety.lean` (Theorems 1..3) and
;;; `runtime_di_mop_and_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix .has? .get .slot? .ref object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss"
        (only-in "host-console-port-capability.ss" host-console-error-port))

(export
  (struct-out layer-weights)
  (struct-out looped-adapter)
  ssm-snapshot-bytes-calc
  model-instance?
  model-prop
  model-set-prop!
  model-n-layers
  model-hidden-dim
  model-logical-cache-slots
  model-ssm-n-heads
  model-ssm-head-k-dim
  model-ssm-head-v-dim
  model-ssm-conv-kernel
  model-ssm-snapshot-bytes
  model-ssm-decoupled
  model-loop-passes
  ModelLifecycleContract
  ModelLifecycleCap.
  DefaultRegistryModelLifecycle.
  make-model-lifecycle-capability
  model-lifecycle-capability?
  register-model-lifecycle-capability!
  unregister-model-lifecycle-capability!
  active-model-lifecycle-capability
  with-model-lifecycle-capability
  register-model-load-hook-cap!
  unregister-model-load-hook-cap!
  model-load-hook-count
  register-model-destroy-hook-cap!
  unregister-model-destroy-hook-cap!
  model-destroy-hook-count
  invoke-model-load-hooks-capability!
  invoke-model-destroy-hooks-capability!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct layer-weights
  (kind
   rms-att rms-ffn post-attn-norm post-ffn-norm
   ;; GQA
   wq wk wv wo bq bk bv q-norm k-norm v-norm
   ;; MLA
   mla-wq mla-wdkv mla-kv-norm mla-wkr mla-wuk mla-wuv
   ;; SSM / GDN
   ssm-wqkv ssm-wz ssm-wa ssm-wb ssm-conv-w ssm-a-bias ssm-a-scale ssm-norm-w
   ;; Dense FFN
   w-gate w-up w-down
   ;; Sparse MoE
   moe-router moe-router-bias moe-w-gate moe-w-up moe-w-down
   moe-sh-gate moe-sh-up moe-sh-down)
  transparent: #t
  id: tao3k/kontinuum#layer-weights)

(defstruct looped-adapter
  (core-start core-end n-core max-passes active-passes alloc-passes
   entry-rank mixer-rank lora-rank lora-alpha coda-lora-layers
   loop-cd-omega zero-init? zero-copy-bytes
   gate-scale entry-proj mixer-proj)
  transparent: #t
  id: tao3k/kontinuum#looped-adapter)

(def (%align-up-64 n)
  (if (<= n 0) 0 (bitwise-and (+ n 63) (bitwise-not 63))))

(def (ssm-snapshot-bytes-calc n-k-heads n-v-heads head-k-dim head-v-dim conv-k state-mode)
  (let* ((d-k        (* n-k-heads head-k-dim))
         (d-v        (* n-v-heads head-v-dim))
         (d-qkv      (+ (* 2 d-k) d-v))
         (conv-bytes (* (max 0 (- conv-k 1)) d-qkv 4))
         (st-elems   (* n-v-heads head-k-dim head-v-dim))
         (st-bytes   (cond
                       ((and (fx= state-mode 2) (fx= head-k-dim 128))
                        (+ st-elems (* n-v-heads head-v-dim 4)))
                       ((fx= state-mode 1) (* st-elems 2))
                       (else (* st-elems 4)))))
    (%align-up-64 (+ conv-bytes st-bytes))))

(def (model-instance? x)
  (and (object? x)
       (.has? x model-tag)
       (eq? (.get x model-tag) 'kont-model)))

(def (model-prop m key (default #f))
  (if (not (model-instance? m))
    default
    (let* ((st (.get m state-box))
           (v  (hash-ref st key '%missing)))
      (if (not (eq? v '%missing))
        v
        (if (.slot? m key) (.ref m key) default)))))

(def (model-set-prop! m key val)
  (when (model-instance? m)
    (hash-put! (.get m state-box) key val)))

(def (model-n-layers m)       (model-prop m 'n-layers 0))
(def (model-hidden-dim m)     (model-prop m 'hidden-dim 0))
(def (model-ssm-n-heads m)    (model-prop m 'ssm-n-heads 0))
(def (model-ssm-head-k-dim m) (model-prop m 'ssm-head-k-dim 0))
(def (model-ssm-head-v-dim m) (model-prop m 'ssm-head-v-dim 0))
(def (model-ssm-conv-kernel m)(model-prop m 'ssm-conv-kernel 0))
(def (model-ssm-decoupled m)  (model-prop m 'ssm-decoupled 0))

(def (model-ssm-snapshot-bytes m)
  (if (or (not (model-instance? m)) (not (fx= (model-prop m 'state-kind) 2))) 0
    (ssm-snapshot-bytes-calc (model-prop m 'ssm-n-k-heads (model-prop m 'ssm-n-heads 0))
      (model-prop m 'ssm-n-heads 0) (model-prop m 'ssm-head-k-dim 0)
      (model-prop m 'ssm-head-v-dim 0) (model-prop m 'ssm-conv-kernel 0) (model-prop m 'ssm-state-mode 0))))

(def (model-logical-cache-slots m)
  (if (not (model-instance? m)) 0
    (let ((nl (model-prop m 'n-layers 0)) (ad (model-prop m 'loop-adapter #f)))
      (if (and ad (> (looped-adapter-alloc-passes ad) 1))
        (+ nl (* (- (looped-adapter-alloc-passes ad) 1) (looped-adapter-n-core ad))) nl))))

(def (model-loop-passes m)
  (let ((ad (model-prop m 'loop-adapter #f)))
    (if ad (looped-adapter-active-passes ad) 1)))

(def %model-load-hooks-box    (make-atomic-box '()))
(def %model-destroy-hooks-box (make-atomic-box '()))

(def (%cas-add-hook! abox (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref abox (memory-order acquire)))
           (nxt (if (memq fn cur) cur (cons fn cur))))
      (unless (or (eq? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         abox cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (%cas-remove-hook! abox (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref abox (memory-order acquire)))
           (nxt (let rem ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (car xs) fn) (rem (cdr xs) acc))
                        (else (rem (cdr xs) (cons (car xs) acc)))))))
      (unless (or (equal? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         abox cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (register-model-load-hook-cap! (fn : :procedure)) => :void
  (%cas-add-hook! %model-load-hooks-box fn))

(def (unregister-model-load-hook-cap! (fn : :procedure)) => :void
  (%cas-remove-hook! %model-load-hooks-box fn))

(def (model-load-hook-count) => :fixnum
  (length (atomic-box-ref %model-load-hooks-box (memory-order acquire))))

(def (register-model-destroy-hook-cap! (fn : :procedure)) => :void
  (%cas-add-hook! %model-destroy-hooks-box fn))

(def (unregister-model-destroy-hook-cap! (fn : :procedure)) => :void
  (%cas-remove-hook! %model-destroy-hooks-box fn))

(def (model-destroy-hook-count) => :fixnum
  (length (atomic-box-ref %model-destroy-hooks-box (memory-order acquire))))

(def (%run-default-model-load-hooks! m path) => :void
  (for-each
    (lambda (fn)
      (with-catch
        (lambda (e)
          (display "[model-objects] load-hook fault: " (host-console-error-port))
          (display-exception e (host-console-error-port)))
        (lambda () (fn m path))))
    (atomic-box-ref %model-load-hooks-box (memory-order acquire)))
  (void))

(def (%run-default-model-destroy-hooks! m) => :void
  (for-each
    (lambda (fn)
      (with-catch
        (lambda (e)
          (display "[model-objects] destroy-hook fault: " (host-console-error-port))
          (display-exception e (host-console-error-port)))
        (lambda () (fn m))))
    (atomic-box-ref %model-destroy-hooks-box (memory-order acquire)))
  (void))

(define-type ModelLifecycleContract
  (.mix (Record on-model-load!:    [ProcedureType]
                on-model-destroy!: [ProcedureType])
        CapabilitySliceContract))

(.def (ModelLifecycleCap. self [CapabilitySliceBase.])
  feature-name: 'model-lifecycle-capability
  slice-name:   'runtime.model-lifecycle
  .contract:    ModelLifecycleContract)

(.def (DefaultRegistryModelLifecycle. self [ModelLifecycleCap.])
  provider-id:       'default-registry-model-lifecycle
  registered?:       #t
  on-model-load!:    %run-default-model-load-hooks!
  on-model-destroy!: %run-default-model-destroy-hooks!)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ModelLifecycleCap.)))
      (qualifier policy-append)
      '(clos-mop-model-lifecycle
        deduplicated-cas-hook-registry
        scoped-actor-isolation))))

(def (make-model-lifecycle-capability (id : :symbol) %on-load! %on-destroy!)
  (let ((cap (.mix (.o provider-id:       id
                       registered?:       #t
                       on-model-load!:    %on-load!
                       on-model-destroy!: %on-destroy!)
                   ModelLifecycleCap.)))
    (.call cap .validate!)
    cap))

(def (model-lifecycle-capability? x) => :boolean
  (capability-slice-instance? x ModelLifecycleCap.))

(def (register-model-lifecycle-capability! cap)
  (unless (model-lifecycle-capability? cap)
    (error "register-model-lifecycle-capability!: expected ModelLifecycleCap." cap))
  (register-capability-slice! 'runtime.model-lifecycle cap))

(def (unregister-model-lifecycle-capability!)
  (unregister-capability-slice! 'runtime.model-lifecycle))

(def (active-model-lifecycle-capability)
  (or (active-capability-slice 'runtime.model-lifecycle)
      DefaultRegistryModelLifecycle.))

(def (with-model-lifecycle-capability cap thunk)
  (unless (model-lifecycle-capability? cap)
    (error "with-model-lifecycle-capability: expected ModelLifecycleCap." cap))
  (with-capability-slice 'runtime.model-lifecycle cap thunk))

(def (invoke-model-load-hooks-capability! m path) => :void
  (let ((cap (active-capability-slice 'runtime.model-lifecycle)))
    (if cap
      ((.@ cap on-model-load!) m path)
      (%run-default-model-load-hooks! m path)))
  (void))

(def (invoke-model-destroy-hooks-capability! m) => :void
  (let ((cap (active-capability-slice 'runtime.model-lifecycle)))
    (if cap
      ((.@ cap on-model-destroy!) m)
      (%run-default-model-destroy-hooks! m)))
  (void))

(for-each materialize-capability-slice! (list ModelLifecycleCap. DefaultRegistryModelLifecycle.))
