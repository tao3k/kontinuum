;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/state
;;; Feature:   Core `epistemic-bridge` state record, zero-closure
;;;            `unwind-protect` locking, unified Still-Slab ownership shared
;;;            with `epistemic-serving-plane` (zero split-brain), seqlock
;;;            128B still slot-metadata slab (`epistemic-slot-slab`), exact-once
;;;            atomic shutdown coupled to `frontier-governance-close!`,
;;;            wait-free triple-epoch snapshot, and global/bridge-scoped
;;;            fact observer registries.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/decode/features/epistemic-frame-scheduler/scheduler
        :tao3k/kontinuum/runtime/decode/features/epistemic-slot-slab/slab
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath))

(export
  +epistemic-cone-bits+
  +epistemic-default-est-weight-bytes+
  +epistemic-zero-fwht+
  with-bridge-lock
  (struct-out epistemic-bridge)
  fact-id->cone-mask
  %island-code->name
  %epistemic-total-http-hits
  epistemic-bridge-create
  default-epistemic-bridge
  reset-default-epistemic-bridge!
  epistemic-bridge-close!
  epistemic-bridge-closed?
  epistemic-bridge-epochs
  epistemic-bridge-unified-slabs?
  epistemic-register-fact-observer!
  epistemic-unregister-fact-observer!
  epistemic-register-bridge-observer!
  epistemic-unregister-bridge-observer!
  %epistemic-notify-fact-observers!)

(def +epistemic-cone-bits+ 52) ;; stay strictly inside 56-bit world-drift mask
(def +epistemic-default-est-weight-bytes+ 20000000) ;; 20 MB per avoided neural forward pass
(def +epistemic-zero-fwht+ (fwht-pack-five-lanes (make-u8vector 32 0)))

;; Escape-safe owned-mutex acquisition via `:std/sync/mutex-guard`.
(defrules with-bridge-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

(defstruct epistemic-bridge
  ((mu                        : :t)
   (frame-sched               : epistemic-frame-scheduler)
   (frontier                  : frontier-governance-coord)
   (serving-plane             : epistemic-serving-plane)
   (distiller                 : probationary-distiller)
   (long-horizon              : :t)                  ;; aliased directly to `sp.coord` (0 split-brain)
   (resume-ring               : :t)
   (branch-gov                : :t)
   (world-drift               : :t)
   (effect-ledger             : :t)                  ;; aliased directly to `sp.effect-ledger` (0 split-brain)
   (handoff-firewall          : :t)                  ;; aliased directly to `sp.handoff-firewall` (0 split-brain)
   (config-fence              : :t)                  ;; aliased directly to `sp.config-fence` (0 split-brain)
   (lease-slab                : :t)
   (slot-cap                  : :fixnum)
   (slot-slab                 : epistemic-slot-slab) ;; 128B still seqlock slot metadata + 52-word bit-epochs
   (slot-rewind-epochs        : :s64vector)          ;; still-pinned per-slot rewind epoch
   (slot-motif-ids            : :s64vector)          ;; still-pinned per-slot frontier motif ID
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
   (dirty-mask-box            : :t)                  ;; atomic mirror of world-drift dirty mask
   (world-epoch-box           : :t)                  ;; atomic mirror of world-drift epoch
   (rewind-epoch-box          : :t)                  ;; atomic mirror of frontier rewind epoch
   (cached-slab-gen-box       : :t)                  ;; atomic mirror of hydrated/sealed PackStore gen
   (short-circuit-enabled-box : :t)                  ;; 1 = enabled, 0 = dynamically disabled via Runtime.config
   (active-slice-us-box       : :t)                  ;; synced from Runtime.config ServingConfigDomain
   (closed-b                  : :t)                  ;; exact-once atomic shutdown fence (0 = open, 1 = closed)
   (dynamic-config-rt         : :t)                  ;; optional attached dynamic-config runtime handle
   (dynamic-config-gen-box    : :t)                  ;; last synced dynamic-config generation
   (dynamic-config-syncs      : :t)                  ;; total hot-reload applications
   (l2-auto-promotions        : :t)                  ;; total L2 -> L0 k>=3 upward promotions
   (bridge-observers          : :t))                 ;; bridge-scoped observer list (guarded by `mu`)
  final: #t)

;; Deterministic 1-bit surgical cone mask in [0, 51] derived from fact ID string.
(def (fact-id->cone-mask (fact-id : :string)) => :fixnum
  (let ((h (if (fx= (string-length fact-id) 0)
             +fnv32-offset+
             (fnv32-string fact-id +fnv32-offset+ #x3FFFFFFF))))
    (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +epistemic-cone-bits+))))

(def (%island-code->name (code : :fixnum)) => :string
  (cond ((fx= code 0) "host_cpu")
        ((fx= code 2) "matrix_cube")
        (else "vector_simd")))

(def (%epistemic-total-http-hits (br : epistemic-bridge)) => :fixnum
  (fx+ (coherent-lease-http-hits (epistemic-bridge-lease-slab br))
       (padded-cpu-stripe-sum (epistemic-bridge-http-hit-stripes br))))

(def (epistemic-bridge-create
       (tlb-cap : :fixnum := 64)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (lpool #f)
       (store-dir : :string := (host-cache-subpath "epistemic-slab"))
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
         (wd  (world-drift-create (fx- (fxarithmetic-shift-left 1 +epistemic-cone-bits+) 1)))
         (el  (epistemic-serving-plane-effect-ledger sp))
         (hf  (epistemic-serving-plane-handoff-firewall sp))
         (cf  (epistemic-serving-plane-config-fence sp))
         (cl  (coherent-lease-create #t +TQCE-PROJ-DFA+ 8))
         (ss  (epistemic-slot-slab-create cap))
         (hs  (make-padded-cpu-stripes)))
    (make-epistemic-bridge
      (make-completion-fifo-gate 'epistemic-bridge)
      fs fg sp (probationary-distiller-create 256 3) lh rr bg wd el hf cf cl cap
      ss (##still-copy (make-s64vector cap 0)) (##still-copy (make-s64vector cap 0))
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (car hs) (cdr hs) (make-atomic-fxbox 1) thermal-cap-mw
      (make-atomic-fxbox 0) (make-atomic-fxbox (world-drift-epoch wd))
      (make-atomic-fxbox (frontier-rewind-epoch fg)) (make-atomic-fxbox 0)
      (make-atomic-fxbox 1) (make-atomic-fxbox 1200) (make-atomic-fxbox 0) #f
      (make-atomic-fxbox -1) (make-atomic-fxbox 0) (make-atomic-fxbox 0) '())))

(def %default-epistemic-bridge-mu (make-completion-fifo-gate 'default-epistemic-bridge))
(def %default-epistemic-bridge-box (make-atomic-box #f))

(def (default-epistemic-bridge)
  (let ((cur (atomic-box-ref %default-epistemic-bridge-box (memory-order acquire))))
    (if (epistemic-bridge? cur)
      cur
      (with-bridge-lock %default-epistemic-bridge-mu
        (or (atomic-box-ref %default-epistemic-bridge-box (memory-order acquire))
            (let ((nb (epistemic-bridge-create)))
              (atomic-box-set! %default-epistemic-bridge-box nb (memory-order release))
              nb))))))

(def (reset-default-epistemic-bridge!
       (store-dir : :string := (host-cache-subpath "epistemic-slab")))
  (with-bridge-lock %default-epistemic-bridge-mu
    (let ((nb (epistemic-bridge-create 64 +SILICON-TDP-CAP-MW+ #f store-dir)))
      (atomic-box-set! %default-epistemic-bridge-box nb (memory-order release))
      nb)))

;; Exact-once atomic shutdown fence coupled to `frontier-governance-close!`.
(def (epistemic-bridge-closed? (br : epistemic-bridge)) => :boolean
  (or (##fx= (atomic-fxbox-ref (epistemic-bridge-closed-b br) (memory-order acquire)) 1)
      (frontier-governance-closed? (epistemic-bridge-frontier br))))

(def (epistemic-bridge-close! (br : epistemic-bridge)) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap! (epistemic-bridge-closed-b br) 1 (memory-order acquire-release)) 0)))
    (frontier-governance-close! (epistemic-bridge-frontier br))
    first?))

;; Wait-free snapshot of `(values world-epoch policy-epoch rewind-epoch)`.
(def (epistemic-bridge-epochs (br : epistemic-bridge))
  (values (atomic-fxbox-ref (epistemic-bridge-world-epoch-box br) (memory-order acquire))
          (coherent-lease-policy-epoch (epistemic-bridge-lease-slab br))
          (frontier-rewind-epoch (epistemic-bridge-frontier br))))

;; Verify single shared state identity between bridge and serving plane (zero split-brain).
(def (epistemic-bridge-unified-slabs? (br : epistemic-bridge)) => :boolean
  (let ((sp (epistemic-bridge-serving-plane br)))
    (and (eq? (epistemic-bridge-long-horizon br) (epistemic-serving-plane-coord sp))
         (eq? (epistemic-bridge-effect-ledger br) (epistemic-serving-plane-effect-ledger sp))
         (eq? (epistemic-bridge-handoff-firewall br) (epistemic-serving-plane-handoff-firewall sp))
         (eq? (epistemic-bridge-config-fence br) (epistemic-serving-plane-config-fence sp)))))

;; Thread-safe global & bridge-scoped fact mutation / semantic policy-bump observer registries.
(def %epistemic-fact-observers-mu (make-completion-fifo-gate 'epistemic-fact-observers))
(def %epistemic-fact-observers-box (make-atomic-box '()))

(def (epistemic-register-fact-observer! (id : :symbol) (fn : :procedure)) => :void
  (with-bridge-lock %epistemic-fact-observers-mu
    (let ((cur (atomic-box-ref %epistemic-fact-observers-box (memory-order acquire))))
      (atomic-box-set! %epistemic-fact-observers-box
                       (cons (cons id fn) (filter (lambda (p) (not (eq? (car p) id))) cur))
                       (memory-order release))))
  (void))

(def (epistemic-unregister-fact-observer! (id : :symbol)) => :void
  (with-bridge-lock %epistemic-fact-observers-mu
    (let ((cur (atomic-box-ref %epistemic-fact-observers-box (memory-order acquire))))
      (atomic-box-set! %epistemic-fact-observers-box
                       (filter (lambda (p) (not (eq? (car p) id))) cur)
                       (memory-order release))))
  (void))

(def (epistemic-register-bridge-observer! (br : epistemic-bridge)
                                          (id : :symbol) (fn : :procedure)) => :void
  (with-bridge-lock (epistemic-bridge-mu br)
    (let ((cur (epistemic-bridge-bridge-observers br)))
      (set! (epistemic-bridge-bridge-observers br)
            (cons (cons id fn) (filter (lambda (p) (not (eq? (car p) id))) cur)))))
  (void))

(def (epistemic-unregister-bridge-observer! (br : epistemic-bridge)
                                            (id : :symbol)) => :void
  (with-bridge-lock (epistemic-bridge-mu br)
    (let ((cur (epistemic-bridge-bridge-observers br)))
      (set! (epistemic-bridge-bridge-observers br)
            (filter (lambda (p) (not (eq? (car p) id))) cur))))
  (void))

(def (%epistemic-notify-fact-observers! op mask fact-id world-epoch (br #f))
  (let ((gobs (atomic-box-ref %epistemic-fact-observers-box (memory-order acquire)))
        (bobs (if (epistemic-bridge? br)
                (with-bridge-lock (epistemic-bridge-mu br)
                  (epistemic-bridge-bridge-observers br))
                '())))
    (for-each (lambda (p)
                (with-catch
                  (lambda (e)
                    (display (string-append "[epistemic-bridge] observer fault ("
                                            (symbol->string (car p)) "): "
                                            (error-message e) "\n")
                             (host-console-error-port)))
                  (lambda () ((cdr p) op mask fact-id world-epoch))))
              gobs)
    (for-each (lambda (p)
                (with-catch
                  (lambda (e)
                    (display (string-append "[epistemic-bridge] bridge-observer fault ("
                                            (symbol->string (car p)) "): "
                                            (error-message e) "\n")
                             (host-console-error-port)))
                  (lambda () ((cdr p) op mask fact-id world-epoch))))
              bobs)))
