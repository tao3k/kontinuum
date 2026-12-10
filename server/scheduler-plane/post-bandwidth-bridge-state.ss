;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-bridge-state
;;; Feature:   Core `post-bandwidth-live-bridge` state record, zero-closure
;;;            `unwind-protect` locking, unified Still-Slab ownership shared
;;;            with `epistemic-serving-plane` (zero split-brain), seqlock
;;;            128B still slot-metadata slab (`pb-slot-slab`), exact-once
;;;            atomic shutdown coupled to `frontier-governance-close!`,
;;;            wait-free triple-epoch snapshot, and global/bridge-scoped
;;;            fact observer registries.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-slot-slab
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
        :tao3k/kontinuum/server/kv-tiering-plane/lineage-pool
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor)

(export
  +pb-cone-bits+
  +pb-default-est-weight-bytes+
  +pb-zero-fwht+
  with-bridge-lock
  (struct-out post-bandwidth-live-bridge)
  fact-id->cone-mask
  %island-code->name
  %pb-total-http-hits
  post-bandwidth-live-bridge-create
  default-post-bandwidth-live-bridge
  reset-default-post-bandwidth-live-bridge!
  post-bandwidth-bridge-close!
  post-bandwidth-bridge-closed?
  post-bandwidth-bridge-epochs
  post-bandwidth-bridge-unified-slabs?
  post-bandwidth-register-fact-observer!
  post-bandwidth-unregister-fact-observer!
  post-bandwidth-register-bridge-observer!
  post-bandwidth-unregister-bridge-observer!
  %pb-notify-fact-observers!)

(def +pb-cone-bits+ 52) ;; stay strictly inside 56-bit world-drift mask
(def +pb-default-est-weight-bytes+ 20000000) ;; 20 MB per avoided neural forward pass
(def +pb-zero-fwht+ (fwht-pack-five-lanes (make-u8vector 32 0)))

;; Escape-safe owned-mutex acquisition via `:std/sync/mutex-guard`.
(defrules with-bridge-lock ()
  ((_ mu body ...)
   (with-owned-mutex-wait mu body ...)))

(defstruct post-bandwidth-live-bridge
  ((mu                        : :t)
   (frame-sched               : epistemic-frame-scheduler)
   (frontier                  : frontier-governance-coord)
   (serving-plane             : epistemic-serving-plane)
   (distiller                 : probationary-distiller)
   (long-horizon              : :t)            ;; aliased directly to `sp.coord` (0 split-brain)
   (resume-ring               : :t)
   (branch-gov                : :t)
   (world-drift               : :t)
   (effect-ledger             : :t)            ;; aliased directly to `sp.effect-ledger` (0 split-brain)
   (handoff-firewall          : :t)            ;; aliased directly to `sp.handoff-firewall` (0 split-brain)
   (config-fence              : :t)            ;; aliased directly to `sp.config-fence` (0 split-brain)
   (lease-slab                : :t)
   (slot-cap                  : :fixnum)
   (slot-slab                 : pb-slot-slab)  ;; 128B still seqlock slot metadata + 52-word bit-epochs
   (slot-rewind-epochs        : :s64vector)    ;; still-pinned per-slot rewind epoch
   (slot-motif-ids            : :s64vector)    ;; still-pinned per-slot frontier motif ID
   (slot-next                 : :t)
   (scheduler-ticks           : :t)
   (fact-mutations-seen       : :t)
   (dirty-blocks-seen         : :t)
   (frontier-blocks-seen      : :t)
   (l2-stale-epoch-blocks     : :t)
   (http-hit-stripes          : :vector)
   (http-hit-pads             : :vector)
   (last-island-code          : :t)
   (thermal-cap-mw            : :fixnum)
   (dirty-mask-box            : :t)            ;; atomic mirror of world-drift dirty mask
   (world-epoch-box           : :t)            ;; atomic mirror of world-drift epoch
   (rewind-epoch-box          : :t)            ;; atomic mirror of frontier rewind epoch
   (cached-slab-gen-box       : :t)            ;; atomic mirror of hydrated/sealed PackStore gen
   (short-circuit-enabled-box : :t)            ;; 1 = enabled, 0 = dynamically disabled via Runtime.config
   (active-slice-us-box       : :t)            ;; synced from Runtime.config ServingConfigDomain
   (closed-b                  : :t)            ;; exact-once atomic shutdown fence (0 = open, 1 = closed)
   (dynamic-config-rt         : :t)            ;; optional attached dynamic-config runtime handle
   (dynamic-config-gen-box    : :t)            ;; last synced dynamic-config generation
   (dynamic-config-syncs      : :t)            ;; total hot-reload applications
   (l2-auto-promotions        : :t)            ;; total L2 -> L0 k>=3 upward promotions
   (bridge-observers          : :t))           ;; bridge-scoped observer list (guarded by `mu`)
  final: #t)

;; Deterministic 1-bit surgical cone mask in [0, 51] derived from fact ID string.
(def (fact-id->cone-mask (fact-id : :string)) => :fixnum
  (let ((h (if (fx= (string-length fact-id) 0)
             +fnv32-offset+
             (fnv32-string fact-id +fnv32-offset+ #x3FFFFFFF))))
    (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +pb-cone-bits+))))

(def (%island-code->name (code : :fixnum)) => :string
  (cond ((fx= code 0) "host_cpu")
        ((fx= code 2) "matrix_cube")
        (else "vector_simd")))

(def (%pb-total-http-hits (br : post-bandwidth-live-bridge)) => :fixnum
  (fx+ (coherent-lease-http-hits (post-bandwidth-live-bridge-lease-slab br))
       (padded-cpu-stripe-sum (post-bandwidth-live-bridge-http-hit-stripes br))))

(def (post-bandwidth-live-bridge-create
       (tlb-cap : :fixnum := 64)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (lpool #f)
       (store-dir : :string := ".cache/epistemic-slab")
       (model-id : :string := "kontinuum-default")
       (grammar-id : :string := "openai-canonical-v1")
       (abi-id : :string := "kontinuum-abi-v1"))
  (let* ((cap (fxmax 16 tlb-cap))
         (lp  (or lpool (ensure-lineage-pool!)))
         (fs  (epistemic-frame-scheduler-create cap))
         (fg  (frontier-governance-create 64 512 #b0111 #b1111 lp))
         (sp  (epistemic-serving-plane-create
                "kontinuum-live-bridge" store-dir model-id grammar-id abi-id cap))
         ;; Single source of truth shared directly with `epistemic-serving-plane`.
         (lh  (epistemic-serving-plane-coord sp))
         (rr  (resume-ring-create +HLHR-DEFAULT-MAX-SLOTS+ +HLHR-DEFAULT-SLOT-BYTES+))
         (bg  (branch-gov-create +SLBI-DEFAULT-MAX-BRANCHES+))
         (wd  (world-drift-create (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (el  (epistemic-serving-plane-effect-ledger sp))
         (hf  (epistemic-serving-plane-handoff-firewall sp))
         (cf  (epistemic-serving-plane-config-fence sp))
         (cl  (coherent-lease-create #t +TQCE-PROJ-DFA+ 8))
         (ss  (pb-slot-slab-create cap))
         (hs  (make-padded-cpu-stripes)))
    (make-post-bandwidth-live-bridge
      (make-mutex 'post-bandwidth-live-bridge)
      fs fg sp (probationary-distiller-create 256 3) lh rr bg wd el hf cf cl cap
      ss (##still-copy (make-s64vector cap 0)) (##still-copy (make-s64vector cap 0))
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (car hs) (cdr hs) (make-atomic-fxbox 1) thermal-cap-mw
      (make-atomic-fxbox 0) (make-atomic-fxbox (world-drift-epoch wd))
      (make-atomic-fxbox (frontier-rewind-epoch fg)) (make-atomic-fxbox 0)
      (make-atomic-fxbox 1) (make-atomic-fxbox 1200) (make-atomic-fxbox 0) #f
      (make-atomic-fxbox -1) (make-atomic-fxbox 0) (make-atomic-fxbox 0) '())))

(def %default-pb-bridge-mu (make-mutex 'default-pb-bridge))
(def %default-pb-bridge-box (make-atomic-box #f))

(def (default-post-bandwidth-live-bridge)
  (let ((cur (atomic-box-ref %default-pb-bridge-box (memory-order acquire))))
    (if (post-bandwidth-live-bridge? cur)
      cur
      (with-bridge-lock %default-pb-bridge-mu
        (or (atomic-box-ref %default-pb-bridge-box (memory-order acquire))
            (let ((nb (post-bandwidth-live-bridge-create)))
              (atomic-box-set! %default-pb-bridge-box nb (memory-order release))
              nb))))))

(def (reset-default-post-bandwidth-live-bridge!
       (store-dir : :string := ".cache/epistemic-slab"))
  (with-bridge-lock %default-pb-bridge-mu
    (let ((nb (post-bandwidth-live-bridge-create 64 +SILICON-TDP-CAP-MW+ #f store-dir)))
      (atomic-box-set! %default-pb-bridge-box nb (memory-order release))
      nb)))

;; Exact-once atomic shutdown fence coupled to `frontier-governance-close!`.
(def (post-bandwidth-bridge-closed? (br : post-bandwidth-live-bridge)) => :boolean
  (or (##fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-closed-b br) (memory-order acquire)) 1)
      (frontier-governance-closed? (post-bandwidth-live-bridge-frontier br))))

(def (post-bandwidth-bridge-close! (br : post-bandwidth-live-bridge)) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap! (post-bandwidth-live-bridge-closed-b br) 1 (memory-order acquire-release)) 0)))
    (frontier-governance-close! (post-bandwidth-live-bridge-frontier br))
    first?))

;; Wait-free snapshot of `(values world-epoch policy-epoch rewind-epoch)`.
(def (post-bandwidth-bridge-epochs (br : post-bandwidth-live-bridge))
  (values (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
          (coherent-lease-policy-epoch (post-bandwidth-live-bridge-lease-slab br))
          (frontier-rewind-epoch (post-bandwidth-live-bridge-frontier br))))

;; Verify single shared state identity between bridge and serving plane (zero split-brain).
(def (post-bandwidth-bridge-unified-slabs? (br : post-bandwidth-live-bridge)) => :boolean
  (let ((sp (post-bandwidth-live-bridge-serving-plane br)))
    (and (eq? (post-bandwidth-live-bridge-long-horizon br) (epistemic-serving-plane-coord sp))
         (eq? (post-bandwidth-live-bridge-effect-ledger br) (epistemic-serving-plane-effect-ledger sp))
         (eq? (post-bandwidth-live-bridge-handoff-firewall br) (epistemic-serving-plane-handoff-firewall sp))
         (eq? (post-bandwidth-live-bridge-config-fence br) (epistemic-serving-plane-config-fence sp)))))

;; Thread-safe global & bridge-scoped fact mutation / semantic policy-bump observer registries.
(def %pb-fact-observers-mu (make-mutex 'pb-fact-observers))
(def %pb-fact-observers-box (make-atomic-box '()))

(def (post-bandwidth-register-fact-observer! (id : :symbol) (fn : :procedure)) => :void
  (with-bridge-lock %pb-fact-observers-mu
    (let ((cur (atomic-box-ref %pb-fact-observers-box (memory-order acquire))))
      (atomic-box-set! %pb-fact-observers-box
                       (cons (cons id fn) (filter (lambda (p) (not (eq? (car p) id))) cur))
                       (memory-order release))))
  (void))

(def (post-bandwidth-unregister-fact-observer! (id : :symbol)) => :void
  (with-bridge-lock %pb-fact-observers-mu
    (let ((cur (atomic-box-ref %pb-fact-observers-box (memory-order acquire))))
      (atomic-box-set! %pb-fact-observers-box
                       (filter (lambda (p) (not (eq? (car p) id))) cur)
                       (memory-order release))))
  (void))

(def (post-bandwidth-register-bridge-observer! (br : post-bandwidth-live-bridge)
                                               (id : :symbol) (fn : :procedure)) => :void
  (with-bridge-lock (post-bandwidth-live-bridge-mu br)
    (let ((cur (post-bandwidth-live-bridge-bridge-observers br)))
      (set! (post-bandwidth-live-bridge-bridge-observers br)
            (cons (cons id fn) (filter (lambda (p) (not (eq? (car p) id))) cur)))))
  (void))

(def (post-bandwidth-unregister-bridge-observer! (br : post-bandwidth-live-bridge)
                                                 (id : :symbol)) => :void
  (with-bridge-lock (post-bandwidth-live-bridge-mu br)
    (let ((cur (post-bandwidth-live-bridge-bridge-observers br)))
      (set! (post-bandwidth-live-bridge-bridge-observers br)
            (filter (lambda (p) (not (eq? (car p) id))) cur))))
  (void))

(def (%pb-notify-fact-observers! op mask fact-id world-epoch (br #f))
  (let ((gobs (atomic-box-ref %pb-fact-observers-box (memory-order acquire)))
        (bobs (if (post-bandwidth-live-bridge? br)
                (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                  (post-bandwidth-live-bridge-bridge-observers br))
                '())))
    (for-each (lambda (p) (with-catch (lambda (_e) #f) (lambda () ((cdr p) op mask fact-id world-epoch)))) gobs)
    (for-each (lambda (p) (with-catch (lambda (_e) #f) (lambda () ((cdr p) op mask fact-id world-epoch)))) bobs)))
