;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/vm-residency-governor
;;; Feature: VmResidencyGovernor (`REQ-DELC-54`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy residency governor
;;; unifying six serving planes under a single C4-linearized 5-mode hierarchy:
;;;   `zero-gpu-epistemic-closure > fail-closed-breaker-deny >
;;;    replay-only-demotion > pressure-contracted-vm > adaptive-full-vm`
;;;
;;; Closes 7 zero-legacy concurrency & static-cliff shackles:
;;;   - Continuation-VM prefill static 64-tok chunks, static 600s HBM
;;;             spine pins, and unguarded coalesced feedback GPU waves.
;;;   - Continuation-VM speculative draft width, sub-wave packing, and
;;;             counterfactual top-K fork explosion under pressure/breaker OPEN.
;;;   - External draft secondary-GPU model batch-exec & arena attach
;;;             ignoring host residency breaker/pressure.
;;;   - Spec-tree 32-node actor fanout/verify & prefix-admission
;;;             Tier-3 disk hydration / HBM re-pinning under pressure/OPEN.
;;;   - Unified checkpoint `'keep` HBM COW pinning under pressure/OPEN
;;;             + concurrent non-atomic `release-unified-checkpoint!` double-free.
;;;   - Epistemic Execution Backbone hardcoded 20MB avoided-DRAM
;;;             constant & pressure-blind cold GPU/silicon escalations while
;;;             preserving 100% breaker-immune zero-GPU symbolic closures.
;;;   - Single-authority `:clan/poo` + tracked CLOS-MOP + SRFI-230
;;;             VmResidencyGovernor with zero raw mutexes and zero server imports.
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call object-revision)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/lease/slice-residency-governor
                 slice-residency-state
                 slice-residency-active-footprint-bytes))

(export
  +vrg-prefill-chunk-normal+
  +vrg-prefill-chunk-warn+
  +vrg-prefill-chunk-hard+
  +vrg-spine-ttl-normal-ms+
  +vrg-spine-ttl-warn-ms+
  +vrg-spine-ttl-hard-ms+
  +vrg-spec-draft-warn-cap+
  +vrg-fork-warn-cap+
  +vrg-spec-tree-normal-cap+
  +vrg-spec-tree-warn-cap+
  +vrg-min-avoided-dram-bytes+
  VmResidencyBase.
  VmResidencyPolicy.
  DefaultVmResidencyPolicy.
  classify-vm-residency-mode
  vm-residency-mode-rank
  vm-residency-state
  vm-residency-gpu-wave-admissible?
  vm-residency-current-gpu-wave-admissible?
  vm-residency-prefill-chunk-cap
  vm-residency-coalesced-batch-cap
  vm-residency-spine-ttl-ms
  vm-residency-spine-pin-admissible?
  vm-residency-spec-subwave-cap
  vm-residency-spec-draft-width
  vm-residency-counterfactual-fork-cap
  vm-residency-spec-tree-node-cap
  vm-residency-prefix-hydration-admissible?
  vm-residency-checkpoint-policy
  vm-residency-checkpoint-restore-admissible?
  vm-residency-backbone-avoided-dram-bytes
  vm-residency-select-mode
  vm-residency-select-mode$clos-generic
  vm-residency-select-mode/fast
  vm-residency-policy-capabilities
  vm-residency-policy-capabilities$clos-generic
  vm-residency-policy-admissible?
  vm-residency-policy-admissible?$clos-generic
  vm-residency-policy-admissible?/fast
  VmResidencyGovernorProto.
  make-vm-residency-governor
  default-vm-residency-governor
  vm-residency-governor-record-prefill-denial!
  vm-residency-governor-record-spec-denial!
  vm-residency-governor-record-spec-tree-denial!
  vm-residency-governor-record-prefix-suppression!
  vm-residency-governor-record-ckpt-demotion!
  vm-residency-governor-record-backbone-block!
  vm-residency-governor-record-zero-gpu-closure!
  vm-residency-governor-telemetry
  vm-residency-governor-reset!)

(def +vrg-prefill-chunk-normal+    64)
(def +vrg-prefill-chunk-warn+      32)
(def +vrg-prefill-chunk-hard+      16)
(def +vrg-spine-ttl-normal-ms+ 600000)
(def +vrg-spine-ttl-warn-ms+   180000)
(def +vrg-spine-ttl-hard-ms+    30000)
(def +vrg-spec-draft-warn-cap+      2)
(def +vrg-fork-warn-cap+            2)
(def +vrg-spec-tree-normal-cap+    32)
(def +vrg-spec-tree-warn-cap+       8)
(def +vrg-min-avoided-dram-bytes+ 4194304)

(def (%clamp-lvl (lvl : :fixnum)) => :fixnum
  (cond ((fx<= lvl 0) 0)
        ((fx>= lvl 3) 3)
        (else lvl)))

;; Adapt live residency state from single-authority SliceResidencyGovernor probe
;; (`(values admit-gpu? pressure-level mem-admit?)` -> `(values admit-gpu? mem-admit? pressure-level)`).
(def (vm-residency-state)
  (let-values (((adm? plvl madm?) (slice-residency-state)))
    (values adm? madm? plvl)))

;; Pure integer mode classification (matches Lean 4 `classifyVmMode` 1:1).
;; Precedence:
;;   zero-gpu-epistemic-closure (0) > fail-closed-breaker-deny (1) >
;;   replay-only-demotion (2) > pressure-contracted-vm (3) > adaptive-full-vm (4).
(def (classify-vm-residency-mode (zero-gpu? : :boolean)
                                 (admit-gpu? : :boolean)
                                 (mem-admit? : :boolean)
                                 (lvl : :fixnum)) => :symbol
  (let ((cl (%clamp-lvl lvl)))
    (cond
      (zero-gpu? 'zero-gpu-epistemic-closure)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 'fail-closed-breaker-deny)
      ((fx= cl 2) 'replay-only-demotion)
      ((fx= cl 1) 'pressure-contracted-vm)
      (else 'adaptive-full-vm))))

(def (vm-residency-mode-rank (mode : :symbol)) => :fixnum
  (cond
    ((eq? mode 'zero-gpu-epistemic-closure) 0)
    ((eq? mode 'fail-closed-breaker-deny)   1)
    ((eq? mode 'replay-only-demotion)       2)
    ((eq? mode 'pressure-contracted-vm)     3)
    (else                                   4)))

;; Fail-closed GPU wave admissibility conjunction.
(def (vm-residency-gpu-wave-admissible? (admit-gpu? : :boolean)
                                        (mem-admit? : :boolean)
                                        (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 3)))

(def (vm-residency-current-gpu-wave-admissible?) => :boolean
  (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
        (vm-residency-gpu-wave-admissible? ag? ma? lvl))
      :boolean))

;; Antitone Continuation-VM prefill chunk cap (`64 -> 32 -> 16 -> 0`).
(def (vm-residency-prefill-chunk-cap (req-chunk : :fixnum)
                                     (admit-gpu? : :boolean)
                                     (mem-admit? : :boolean)
                                     (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rc (fxmax 0 req-chunk)))
    (cond
      ((or (fx<= rc 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmin rc +vrg-prefill-chunk-hard+))
      ((fx= cl 1) (fxmin rc +vrg-prefill-chunk-warn+))
      (else (fxmin rc +vrg-prefill-chunk-normal+)))))

;; Antitone coalesced multi-sequence feedback batch cap.
(def (vm-residency-coalesced-batch-cap (req-batch : :fixnum)
                                       (admit-gpu? : :boolean)
                                       (mem-admit? : :boolean)
                                       (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rb (fxmax 0 req-batch)))
    (cond
      ((or (fx<= rb 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmax 1 (fxquotient rb 4)))
      ((fx= cl 1) (fxmax 1 (fxquotient rb 2)))
      (else rb))))

;; Antitone HBM spine TTL (`600000 -> 180000 -> 30000 -> 0 ms`).
(def (vm-residency-spine-ttl-ms (req-ttl : :fixnum)
                                (admit-gpu? : :boolean)
                                (mem-admit? : :boolean)
                                (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rt (fxmax 0 req-ttl)))
    (cond
      ((or (fx<= rt 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmin rt +vrg-spine-ttl-hard-ms+))
      ((fx= cl 1) (fxmin rt +vrg-spine-ttl-warn-ms+))
      (else (fxmin rt +vrg-spine-ttl-normal-ms+)))))

;; New HBM spine pins suppressed under `lvl >= 2` or breaker OPEN.
(def (vm-residency-spine-pin-admissible? (admit-gpu? : :boolean)
                                         (mem-admit? : :boolean)
                                         (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 2)))

;; Antitone Continuation-VM speculative sub-wave batch cap.
(def (vm-residency-spec-subwave-cap (req-cap : :fixnum)
                                    (admit-gpu? : :boolean)
                                    (mem-admit? : :boolean)
                                    (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rc (fxmax 0 req-cap)))
    (cond
      ((or (fx<= rc 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmax 1 (fxquotient rc 4)))
      ((fx= cl 1) (fxmax 1 (fxquotient rc 2)))
      (else rc))))

;; Antitone speculative draft width (`req -> min(req,2) -> 0 -> 0`).
(def (vm-residency-spec-draft-width (req-w : :fixnum)
                                    (admit-gpu? : :boolean)
                                    (mem-admit? : :boolean)
                                    (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rw (fxmax 0 req-w)))
    (cond
      ((or (fx<= rw 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 0)
      ((fx= cl 1) (fxmin rw +vrg-spec-draft-warn-cap+))
      (else rw))))

;; Antitone counterfactual fork cardinality (`k -> min(k,2) -> 1 -> 1`).
(def (vm-residency-counterfactual-fork-cap (req-k : :fixnum)
                                           (admit-gpu? : :boolean)
                                           (mem-admit? : :boolean)
                                           (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rk (fxmax 1 req-k)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmin rk +vrg-fork-warn-cap+))
      (else rk))))

;; Antitone speculative tree node ceiling (`min(32,req) -> min(8,req) -> 1 -> 1`).
(def (vm-residency-spec-tree-node-cap (req-nodes : :fixnum)
                                      (admit-gpu? : :boolean)
                                      (mem-admit? : :boolean)
                                      (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rn (fxmax 1 (fxmin +vrg-spec-tree-normal-cap+ req-nodes))))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmin rn +vrg-spec-tree-warn-cap+))
      (else rn))))

;; Tier-3 NVMe->HBM hydration & re-pinning suppressed under `lvl >= 2` / OPEN.
(def (vm-residency-prefix-hydration-admissible? (admit-gpu? : :boolean)
                                                (mem-admit? : :boolean)
                                                (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 2)))

;; Automatic `'keep -> 'replay` demotion under `lvl >= 2` / breaker OPEN.
(def (vm-residency-checkpoint-policy (req-policy : :symbol)
                                     (admit-gpu? : :boolean)
                                     (mem-admit? : :boolean)
                                     (lvl : :fixnum)) => :symbol
  (cond
    ((eq? req-policy 'replay) 'replay)
    ((or (not admit-gpu?) (not mem-admit?) (fx>= (%clamp-lvl lvl) 2)) 'replay)
    (else 'keep)))

;; `'replay` restore (0 HBM fork) ALWAYS admissible; `'keep` COW fork gated.
(def (vm-residency-checkpoint-restore-admissible? (cut-policy : :symbol)
                                                  (admit-gpu? : :boolean)
                                                  (mem-admit? : :boolean)
                                                  (lvl : :fixnum)) => :boolean
  (if (eq? cut-policy 'replay)
    #t
    (vm-residency-gpu-wave-admissible? admit-gpu? mem-admit? lvl)))

;; Footprint-proportional avoided-DRAM estimate for zero-GPU symbolic closures.
;; Replaces hardcoded legacy `20000000` constant with active footprint + skipped-span scaling.
(def (vm-residency-backbone-avoided-dram-bytes (raw-chars : :fixnum)
                                               (frontier-chars : :fixnum)
                                               (footprint-bytes : :fixnum := 0)) => :fixnum
  (let* ((fp (if (fx> footprint-bytes 0)
               footprint-bytes
               (slice-residency-active-footprint-bytes)))
         (skipped (fxmax 0 (fx- raw-chars frontier-chars)))
         (base (fxmax +vrg-min-avoided-dram-bytes+ (fxquotient fp 64)))
         (span-bonus (fx* skipped 4096)))
    (fxmin fp (fx+ base span-bonus))))

;;; ── Pure-Scheme `:clan/poo` + Tracked CLOS-MOP C4 Policy Hierarchy ───────

(.def (VmResidencyBase. self [])
  feature-name:        'vm-residency-governor
  implementation-name: 'vm-residency-base
  zero-ffi?:           #t
  zero-raw-mutex?:     #t
  fail-closed?:        #t)

(.def (VmResidencyPolicy. self [VmResidencyBase.])
  implementation-name: 'vm-residency-policy
  prefill-warn-cap:    +vrg-prefill-chunk-warn+
  prefill-hard-cap:    +vrg-prefill-chunk-hard+
  spine-ttl-warn-ms:   +vrg-spine-ttl-warn-ms+
  spine-ttl-hard-ms:   +vrg-spine-ttl-hard-ms+
  spec-draft-warn-cap: +vrg-spec-draft-warn-cap+
  spec-tree-warn-cap:  +vrg-spec-tree-warn-cap+)

(.def (DefaultVmResidencyPolicy. self [VmResidencyPolicy.])
  implementation-name: 'default-vm-residency-policy
  zero-gpu-immune?:    #t
  replay-demotion?:    #t)

(.defgeneric vm-residency-select-mode (policy zero-gpu? admit-gpu? mem-admit? lvl))
(.defgeneric vm-residency-policy-capabilities (policy))
(.defgeneric vm-residency-policy-admissible? (policy admit-gpu? mem-admit? lvl))

(defmethod/tracked (vm-residency-select-mode (p (prototype VmResidencyBase.))
                                             zero-gpu? admit-gpu? mem-admit? lvl)
  (classify-vm-residency-mode (and zero-gpu? #t) (and admit-gpu? #t)
                              (and mem-admit? #t) (:- lvl :fixnum)))

(defmethod/tracked (vm-residency-policy-capabilities (p (prototype VmResidencyBase.)))
  '(vm-residency-fail-closed-base))

(defmethod/tracked (vm-residency-policy-capabilities (p (prototype VmResidencyPolicy.)))
  '(vm-residency-fail-closed-base
    continuation-vm-prefill-and-spec-contraction
    spec-tree-and-prefix-hydration-gate
    checkpoint-replay-demotion-and-atomic-release
    epistemic-backbone-zero-gpu-immunity))

(defmethod/tracked (vm-residency-policy-capabilities (p (prototype DefaultVmResidencyPolicy.)))
  '(vm-residency-fail-closed-base
    continuation-vm-prefill-and-spec-contraction
    spec-tree-and-prefix-hydration-gate
    checkpoint-replay-demotion-and-atomic-release
    epistemic-backbone-zero-gpu-immunity
    c4-linearized-five-mode-vm-residency-closure))

(defmethod/tracked (vm-residency-policy-admissible? (p (prototype VmResidencyBase.))
                                                    admit-gpu? mem-admit? lvl)
  (vm-residency-gpu-wave-admissible? (and admit-gpu? #t) (and mem-admit? #t) (:- lvl :fixnum)))

(defmethod/tracked (vm-residency-policy-admissible? (p (prototype DefaultVmResidencyPolicy.))
                                                    admit-gpu? mem-admit? lvl)
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl (:- lvl :fixnum)) 3)))

;; O(1) `(object-revision gf)` fast-path dispatchers (< 20 ns, 0 B/op;
;; `DualChannelClosCoherenceAndDflashTicketLaw.lean`).
(def %vrg-select-mode-base-rev (:- (object-revision vm-residency-select-mode$clos-generic) :fixnum))
(def %vrg-admissible-base-rev  (:- (object-revision vm-residency-policy-admissible?$clos-generic) :fixnum))

(def (vm-residency-select-mode/fast policy (zero-gpu? : :boolean) (admit-gpu? : :boolean)
                                    (mem-admit? : :boolean) (lvl : :fixnum)) => :symbol
  (if (and (or (eq? policy DefaultVmResidencyPolicy.) (eq? policy VmResidencyBase.))
           (##fx= (object-revision vm-residency-select-mode$clos-generic) %vrg-select-mode-base-rev))
    (classify-vm-residency-mode zero-gpu? admit-gpu? mem-admit? lvl)
    (:- (vm-residency-select-mode policy zero-gpu? admit-gpu? mem-admit? lvl) :symbol)))

(def (vm-residency-policy-admissible?/fast policy (admit-gpu? : :boolean) (mem-admit? : :boolean)
                                           (lvl : :fixnum)) => :boolean
  (if (and (or (eq? policy DefaultVmResidencyPolicy.) (eq? policy VmResidencyBase.))
           (##fx= (object-revision vm-residency-policy-admissible?$clos-generic) %vrg-admissible-base-rev))
    (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 3))
    (and (vm-residency-policy-admissible? policy admit-gpu? mem-admit? lvl) #t)))

;;; ── Wait-Free SRFI-230 Governor Prototype & Telemetry ────────────────────

(.def (VmResidencyGovernorProto. self [DefaultVmResidencyPolicy.])
  policy:               DefaultVmResidencyPolicy.
  prefill-denials-box:  (make-atomic-fxbox 0)
  spec-denials-box:     (make-atomic-fxbox 0)
  spec-tree-denials-box: (make-atomic-fxbox 0)
  prefix-suppr-box:     (make-atomic-fxbox 0)
  ckpt-demotions-box:   (make-atomic-fxbox 0)
  backbone-blocks-box:  (make-atomic-fxbox 0)
  zero-gpu-closures-box: (make-atomic-fxbox 0)
  eval-count-box:       (make-atomic-fxbox 0)

  evaluate-mode: (lambda (zero-gpu? admit-gpu? mem-admit? lvl)
                   (atomic-fxbox-fetch-add! (.@ self eval-count-box) 1 (memory-order relaxed))
                   (vm-residency-select-mode/fast (.@ self policy) (and zero-gpu? #t)
                                                  (and admit-gpu? #t) (and mem-admit? #t)
                                                  (:- lvl :fixnum))))

(def (make-vm-residency-governor (pol : :t := DefaultVmResidencyPolicy.))
  (.o (:: @ VmResidencyGovernorProto.)
      policy:                pol
      prefill-denials-box:   (make-atomic-fxbox 0)
      spec-denials-box:      (make-atomic-fxbox 0)
      spec-tree-denials-box: (make-atomic-fxbox 0)
      prefix-suppr-box:      (make-atomic-fxbox 0)
      ckpt-demotions-box:    (make-atomic-fxbox 0)
      backbone-blocks-box:   (make-atomic-fxbox 0)
      zero-gpu-closures-box: (make-atomic-fxbox 0)
      eval-count-box:        (make-atomic-fxbox 0)))

(def default-vm-residency-governor (make-vm-residency-governor))

(def (vm-residency-governor-record-prefill-denial! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov prefill-denials-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-spec-denial! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov spec-denials-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-spec-tree-denial! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov spec-tree-denials-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-prefix-suppression! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov prefix-suppr-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-ckpt-demotion! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov ckpt-demotions-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-backbone-block! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov backbone-blocks-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-record-zero-gpu-closure! (gov : :t := default-vm-residency-governor)) => :void
  (atomic-fxbox-fetch-add! (.@ gov zero-gpu-closures-box) 1 (memory-order relaxed))
  (void))

(def (vm-residency-governor-reset! (gov : :t := default-vm-residency-governor)) => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0 (memory-order release)))
    (list (.@ gov prefill-denials-box)
          (.@ gov spec-denials-box)
          (.@ gov spec-tree-denials-box)
          (.@ gov prefix-suppr-box)
          (.@ gov ckpt-demotions-box)
          (.@ gov backbone-blocks-box)
          (.@ gov zero-gpu-closures-box)
          (.@ gov eval-count-box)))
  (void))

(def (vm-residency-governor-telemetry (gov : :t := default-vm-residency-governor))
  (hash
    ("prefill_denials"     (atomic-fxbox-ref (.@ gov prefill-denials-box) (memory-order acquire)))
    ("spec_denials"        (atomic-fxbox-ref (.@ gov spec-denials-box) (memory-order acquire)))
    ("spec_tree_denials"   (atomic-fxbox-ref (.@ gov spec-tree-denials-box) (memory-order acquire)))
    ("prefix_suppressions" (atomic-fxbox-ref (.@ gov prefix-suppr-box) (memory-order acquire)))
    ("ckpt_demotions"      (atomic-fxbox-ref (.@ gov ckpt-demotions-box) (memory-order acquire)))
    ("backbone_blocks"     (atomic-fxbox-ref (.@ gov backbone-blocks-box) (memory-order acquire)))
    ("zero_gpu_closures"   (atomic-fxbox-ref (.@ gov zero-gpu-closures-box) (memory-order acquire)))
    ("eval_count"          (atomic-fxbox-ref (.@ gov eval-count-box) (memory-order acquire)))))
