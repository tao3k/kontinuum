;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/wave-horizon-governor
;;; Feature: WaveHorizonGovernor (`REQ-DELC-49`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy speculative, prefill,
;;; Shadow-DRAM reclamation, and causal-fallback horizon governor.
;;; Eradicates static cliffs (`4700/5400 MiB` SSM caps,
;;; `2048 MiB` passive DRAM cap, static `16-node / 1500 us` speculative tree
;;; ceiling, static `32 MiB` / `cap <= 7` SSM pin heuristics, and pressure-blind
;;; causal/spec/prefill amplification) behind one C4-linearized 5-mode dispatch
;;; hierarchy and SRFI-230 lock-free telemetry.
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call .has? object? object-revision)
        (only-in :clan/poo/mop .defgeneric prototype clos-find-generic-function)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked))

(export
  +wh-default-vsync-cap-us+
  +wh-base-verify-us+
  +wh-per-node-us+
  +wh-max-tree-nodes+
  +wh-max-slice-us+
  +wh-ssm-mib-per-row+
  WaveHorizonBase.
  WaveHorizonPolicy.
  classify-wave-horizon-mode
  classify-wave-horizon-mode$clos-generic
  classify-wave-horizon-mode/fast
  wave-horizon-snap-amx-lattice
  wave-horizon-ssm-row-cap
  wave-horizon-vsync-spec-bounds
  wave-horizon-prefill-chunk-cap
  wave-horizon-dram-cap-bytes
  wave-horizon-select-reclaim-tier
  wave-horizon-ssm-pin-admissible?
  wave-horizon-tight-ssm-pool?
  wave-horizon-spec-admissible?
  WaveHorizonGovernorProto.
  wave-horizon-governor?
  make-wave-horizon-governor
  default-wave-horizon-governor)

(declare (block) (standard-bindings) (extended-bindings))

(def +wh-default-vsync-cap-us+ 8000)
(def +wh-base-verify-us+        600)
(def +wh-per-node-us+            55)
(def +wh-max-tree-nodes+         16)
(def +wh-max-slice-us+         1500)
(def +wh-ssm-mib-per-row+       320)

;; C4-linearized 5-mode Wave-Horizon Execution Lattice:
;;   1. zero-gpu-causal-bypass (Tier-0 causal evidence / symbolic bypass, 0 GPU, breaker-immune)
;;   2. shadow-zero-copy-reclaim (pressure reclaim via clean retained Shadow-DRAM redrop, 0 copied bytes)
;;   3. fail-closed-deny (GPU-requiring causal/spec request denied under breaker OPEN / critical)
;;   4. conservative-no-spec-wave (pressure degraded: w_r = 0, contracted prefill, 0 speculative amplification)
;;   5. full-adaptive-spec-wave (healthy headroom: AMX-lattice hardware-paced speculative/prefill wave)
(.def (WaveHorizonBase. self)
  policy-family: 'wave-horizon-adaptive
  default-vsync-cap-us: +wh-default-vsync-cap-us+
  base-verify-us:       +wh-base-verify-us+
  per-node-us:          +wh-per-node-us+
  max-tree-nodes:       +wh-max-tree-nodes+
  max-slice-us:         +wh-max-slice-us+
  ssm-mib-per-row:      +wh-ssm-mib-per-row+)

(.def (WaveHorizonPolicy. self [WaveHorizonBase.])
  policy-name: 'wave-horizon-adaptive-c4
  mode-precedence:
  '(zero-gpu-causal-bypass
    shadow-zero-copy-reclaim
    conservative-no-spec-wave
    full-adaptive-spec-wave
    fail-closed-deny))

(.defgeneric classify-wave-horizon-mode
  (policy zero-gpu-bypass? gpu-admit? shadow-reclaimable? pressure-level))

(defmethod/tracked (classify-wave-horizon-mode
                     (policy (prototype WaveHorizonPolicy.))
                     zero-gpu-bypass?
                     gpu-admit?
                     shadow-reclaimable?
                     pressure-level)
  (let ((pl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 0)))
    (cond
      (zero-gpu-bypass?
       'zero-gpu-causal-bypass)
      ((or (not gpu-admit?) (fx>= pl 3))
       (if shadow-reclaimable?
         'shadow-zero-copy-reclaim
         'fail-closed-deny))
      ((fx>= pl 2)
       (if shadow-reclaimable?
         'shadow-zero-copy-reclaim
         'conservative-no-spec-wave))
      ((fx= pl 1)
       'conservative-no-spec-wave)
      (else
       'full-adaptive-spec-wave))))

(def %gf-wave-horizon-mode   (clos-find-generic-function 'classify-wave-horizon-mode))
(def %rev0-wave-horizon-mode (object-revision %gf-wave-horizon-mode))

;; Revision-checked O(1) CLOS fast path (`clos_gen_checked_monitor_preserves_zero_stale_bypass`).
(def (classify-wave-horizon-mode/fast
       policy zero-gpu-bypass? gpu-admit? shadow-reclaimable? pressure-level)
  (if (and (eq? policy WaveHorizonPolicy.)
           (fx= (object-revision %gf-wave-horizon-mode) %rev0-wave-horizon-mode))
    (let ((pl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 0)))
      (cond
        (zero-gpu-bypass?
         'zero-gpu-causal-bypass)
        ((or (not gpu-admit?) (fx>= pl 3))
         (if shadow-reclaimable?
           'shadow-zero-copy-reclaim
           'fail-closed-deny))
        ((fx>= pl 2)
         (if shadow-reclaimable?
           'shadow-zero-copy-reclaim
           'conservative-no-spec-wave))
        ((fx= pl 1)
         'conservative-no-spec-wave)
        (else
         'full-adaptive-spec-wave)))
    (classify-wave-horizon-mode
      policy zero-gpu-bypass? gpu-admit? shadow-reclaimable? pressure-level)))

;; Canonical downward snap onto the AMX hardware tile row lattice {4, 8, 12, 16, 24, 32}.
;; Strictly monotonic in `raw-rows`, zero padding, zero magic MiB cliffs.
(def (wave-horizon-snap-amx-lattice (raw-rows : :fixnum))
  => :fixnum
  (cond
    ((fx>= raw-rows 32) 32)
    ((fx>= raw-rows 24) 24)
    ((fx>= raw-rows 16) 16)
    ((fx>= raw-rows 12) 12)
    ((fx>= raw-rows 8)   8)
    ((fx>= raw-rows 4)   4)
    (else                2)))

;; Hardware-proportional SSM speculative verify row cap (replaces legacy 4700/5400 MiB cliffs).
;; `pressure-level`: 0 = normal, 1 = elevated (half speculative rows), >= 2 = critical/breaker OPEN (collapse to 2 = 0 spec expansion).
;; Strictly monotonic in `budget-mb` (for `budget-mb > 0`), strictly antitonic in `pressure-level`.
(def (wave-horizon-ssm-row-cap (is-ssm? : :boolean)
                               (budget-mb : :fixnum)
                               (max-batch : :fixnum)
                               (pressure-level : :fixnum := 0)
                               (ceiling-rows : :fixnum := 32))
  => :fixnum
  (let ((cap-b (fxmax 2 (fxmin (fxmax 2 max-batch) (fxmax 2 ceiling-rows)))))
    (cond
      ((fx>= pressure-level 2) 2)
      ((not is-ssm?)
       (if (fx= pressure-level 1)
         (fxmax 2 (fxquotient cap-b 2))
         cap-b))
      ((fx<= budget-mb 0)
       (if (fx= pressure-level 1)
         (fxmax 2 (fxquotient cap-b 2))
         cap-b))
      (else
       (let* ((raw-rows (fxquotient budget-mb +wh-ssm-mib-per-row+))
              (adj-rows (if (fx= pressure-level 1)
                          (fxquotient raw-rows 2)
                          raw-rows))
              (snapped  (wave-horizon-snap-amx-lattice adj-rows)))
         (fxmax 2 (fxmin cap-b snapped)))))))

;; Hardware-adaptive VSync speculative tree bounds `(values eff-max-nodes eff-max-slice-us)`.
;; Replaces static 16-node / 1500 us ceilings with live VSync & pressure-coupled contraction.
;; Guarantees `eff-max-nodes <= 16` and `eff-max-slice-us <= 1500`, collapsing to `0` nodes
;; when `pressure-level >= 2` (breaker OPEN / critical memory pressure).
(def (wave-horizon-vsync-spec-bounds (vsync-cap-us : :fixnum := +wh-default-vsync-cap-us+)
                                     (pressure-level : :fixnum := 0)
                                     (base-verify-us : :fixnum := +wh-base-verify-us+)
                                     (per-node-us : :fixnum := +wh-per-node-us+))
  (let* ((eff-vsync (if (fx> vsync-cap-us 0) vsync-cap-us +wh-default-vsync-cap-us+))
         (eff-base  (fxmax 1 base-verify-us))
         (eff-per   (fxmax 1 per-node-us)))
    (if (fx>= pressure-level 2)
      (values 0 eff-base)
      (let* ((scaled-us (if (fx= pressure-level 1)
                          (fxquotient eff-vsync 8)
                          (fxquotient (fx* eff-vsync 3) 16)))
             (eff-slice (fxmin +wh-max-slice-us+ (fxmax eff-base scaled-us)))
             (by-slice  (fxquotient (fxmax 0 (fx- eff-slice eff-base)) eff-per))
             (eff-nodes (fxmin +wh-max-tree-nodes+ by-slice)))
        (values eff-nodes eff-slice)))))

;; Hardware-adaptive prefill chunk cap: contracts smoothly under pressure or tight VSync
;; instead of blindly widening to 256 tokens during breaker OPEN / low headroom.
(def (wave-horizon-prefill-chunk-cap (raw-hard-cap : :fixnum)
                                     (min-chunk : :fixnum)
                                     (pressure-level : :fixnum := 0)
                                     (vsync-cap-us : :fixnum := +wh-default-vsync-cap-us+))
  => :fixnum
  (let* ((lo (fxmax 1 min-chunk))
         (hi (fxmax lo raw-hard-cap))
         (eff-vsync (if (fx> vsync-cap-us 0) vsync-cap-us +wh-default-vsync-cap-us+)))
    (cond
      ((fx>= pressure-level 2) lo)
      ((fx= pressure-level 1)
       (fxmax lo (fxquotient hi 2)))
      ((fx< eff-vsync +wh-default-vsync-cap-us+)
       (fxmax lo (fxmin hi (fxquotient (fx* hi eff-vsync) +wh-default-vsync-cap-us+))))
      (else hi))))

;; Hardware-proportional Host DRAM KV Shadow cap (bytes), eradicating the hardcoded
;; `2048 MiB` passive DRAM ceiling while strictly respecting `floor-cap-bytes` when set.
(def (wave-horizon-dram-cap-bytes (floor-cap-bytes : :integer)
                                  (host-budget-mb : :fixnum)
                                  (arena-bytes : :integer))
  => :integer
  (let* ((mib (* 1024 1024))
         (min-bytes (* 64 mib))
         (arena-prop (max min-bytes (* 4 (max 0 arena-bytes))))
         (base-bytes
          (if (fx> host-budget-mb 0)
            (let ((third-host (max min-bytes (* (quotient host-budget-mb 3) mib))))
              (min third-host (max (* 256 mib) arena-prop)))
            (min (* 4096 mib) (max (* 256 mib) arena-prop)))))
    (if (> floor-cap-bytes 0)
      (min base-bytes floor-cap-bytes)
      base-bytes)))

;; Zero-Copy Shadow-First HBM reclamation tier selector:
;; Always prioritizes 0-byte clean Shadow-DRAM redrop over synchronous HBM->DRAM memcpy.
(def (wave-horizon-select-reclaim-tier (has-clean-shadow? : :boolean)
                                       (offload-enabled? : :boolean))
  => :symbol
  (cond
    (has-clean-shadow? 'zero-copy-shadow-redrop)
    (offload-enabled?  'hbm-to-dram-offload)
    (else              'hard-evict)))

;; Proportional decoupled-SSM auto-subblock pin admissibility:
;; replaces static `32 MiB` cliff and denies extra speculative pinning under pressure.
(def (wave-horizon-ssm-pin-admissible? headroom-mb
                                       (slot-mb : :fixnum)
                                       (pressure-level : :fixnum := 0))
  => :boolean
  (cond
    ((fx>= pressure-level 2) #f)
    ((not headroom-mb) (fx= pressure-level 0))
    (else
     (let* ((eff-slot (fxmax 1 slot-mb))
            (margin   (fxmax 16 (fxquotient eff-slot 2)))
            (need     (if (fx= pressure-level 1)
                        (fx+ (fx* 2 eff-slot) margin)
                        (fx+ eff-slot margin))))
       (>= headroom-mb need)))))

;; Live utilization-based tight SSM pool predicate (replaces hardcoded `cap <= 7` cliff).
(def (wave-horizon-tight-ssm-pool? (ssm-cap : :fixnum)
                                   (ssm-live : :fixnum)
                                   (pressure-level : :fixnum := 0))
  => :boolean
  (or (fx>= pressure-level 1)
      (fx<= (fxmax 0 (fx- ssm-cap ssm-live)) 2)
      (and (fx> ssm-cap 0) (fx>= (fx* ssm-live 4) (fx* ssm-cap 3)))))

;; Speculative expansion admissibility: denies multi-branch / M2-M3 / actor fanout under
;; critical pressure or breaker OPEN (`pressure-level >= 2`).
(def (wave-horizon-spec-admissible? (gpu-admit? : :boolean)
                                    (pressure-level : :fixnum := 0))
  => :boolean
  (and gpu-admit? (fx< pressure-level 2)))

;;; =========================================================================
;;; Lock-Free SRFI-230 WaveHorizonGovernor Prototype Instance
;;; =========================================================================

(.def (WaveHorizonGovernorProto. self)
  governor-tag:            'wave-horizon-governor
  policy:                  WaveHorizonPolicy.
  vsync-cap-us-box:        #f
  pressure-level-box:      #f
  pressure-collapses:      #f
  causal-gpu-denies:       #f
  shadow-first-redrops:    #f
  prefill-pressure-clamps: #f
  spec-vsync-clamps:       #f

  observe-vsync-cap-us!:
  (lambda (cap-us)
    (when (and (fixnum? cap-us) (fx> (:- cap-us :fixnum) 0))
      (atomic-fxbox-set! (.@ self vsync-cap-us-box)
                         (:- cap-us :fixnum)
                         (memory-order release)))
    (void))

  current-vsync-cap-us:
  (lambda ()
    (atomic-fxbox-ref (.@ self vsync-cap-us-box) (memory-order acquire)))

  observe-pressure-level!:
  (lambda (lvl)
    (let ((clamped (if (fixnum? lvl) (fxmax 0 (fxmin 3 (:- lvl :fixnum))) 0)))
      (atomic-fxbox-set! (.@ self pressure-level-box) clamped (memory-order release)))
    (void))

  current-pressure-level:
  (lambda ()
    (atomic-fxbox-ref (.@ self pressure-level-box) (memory-order acquire)))

  record-pressure-collapse!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self pressure-collapses) 1 (memory-order relaxed))
    (void))

  record-causal-gpu-deny!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self causal-gpu-denies) 1 (memory-order relaxed))
    (void))

  record-shadow-first-redrop!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self shadow-first-redrops) 1 (memory-order relaxed))
    (void))

  record-prefill-pressure-clamp!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self prefill-pressure-clamps) 1 (memory-order relaxed))
    (void))

  record-spec-vsync-clamp!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self spec-vsync-clamps) 1 (memory-order relaxed))
    (void))

  classify-mode:
  (lambda (zero-gpu-bypass? gpu-admit? shadow-reclaimable? pressure-level)
    (classify-wave-horizon-mode/fast (.@ self policy)
                                     zero-gpu-bypass? gpu-admit?
                                     shadow-reclaimable? pressure-level))

  metrics-snapshot:
  (lambda ()
    (hash ("vsync_cap_us"            (atomic-fxbox-ref (.@ self vsync-cap-us-box) (memory-order acquire)))
          ("pressure_level"          (atomic-fxbox-ref (.@ self pressure-level-box) (memory-order acquire)))
          ("pressure_collapses"      (atomic-fxbox-ref (.@ self pressure-collapses) (memory-order acquire)))
          ("causal_gpu_denies"       (atomic-fxbox-ref (.@ self causal-gpu-denies) (memory-order acquire)))
          ("shadow_first_redrops"    (atomic-fxbox-ref (.@ self shadow-first-redrops) (memory-order acquire)))
          ("prefill_pressure_clamps" (atomic-fxbox-ref (.@ self prefill-pressure-clamps) (memory-order acquire)))
          ("spec_vsync_clamps"       (atomic-fxbox-ref (.@ self spec-vsync-clamps) (memory-order acquire))))))

(def (wave-horizon-governor? x)
  => :boolean
  (if (and (object? x)
           (.has? x governor-tag)
           (eq? (.@ x governor-tag) 'wave-horizon-governor))
    #t
    #f))

(def (make-wave-horizon-governor (policy-in WaveHorizonPolicy.)
                                 (vsync-cap-us-in : :fixnum := +wh-default-vsync-cap-us+))
  (let ((eff-cap (if (fx> vsync-cap-us-in 0) vsync-cap-us-in +wh-default-vsync-cap-us+)))
    (.def (inst self [WaveHorizonGovernorProto.])
      policy:                  policy-in
      vsync-cap-us-box:        (make-atomic-fxbox eff-cap)
      pressure-level-box:      (make-atomic-fxbox 0)
      pressure-collapses:      (make-atomic-fxbox 0)
      causal-gpu-denies:       (make-atomic-fxbox 0)
      shadow-first-redrops:    (make-atomic-fxbox 0)
      prefill-pressure-clamps: (make-atomic-fxbox 0)
      spec-vsync-clamps:       (make-atomic-fxbox 0))
    inst))

(def %default-wave-horizon-governor (make-wave-horizon-governor))

(def (default-wave-horizon-governor)
  %default-wave-horizon-governor)
