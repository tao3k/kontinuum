;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `EMUU-KV` x `S2` Holographic Lookahead Co-Routing, Zero-Serialization
;;; In-Process Proof-Carrying Online Super-Wave Self-Evolution & CEGAR
;;; Progressive Bitplane Compound Shannon Coding-Gain Engine
;;; (`std/algorithms/holographic-corouting-evolution.ss`).
;;;
;;; Directly implements the machine-verified laws of:
;;;   - `BeyondTransformerEdvm/HolographicCoRoutingAndProofCarryingAdmission.lean` (`HCPA-1..3`)
;;;   - `BeyondTransformerEdvm/CrossArchFederationAndSelfEvolution.lean` (`Dim V`)
;;;   - `BeyondTransformerEdvm/ProgressiveBitplanePagingAndCompoundShannonGain.lean` (`TMBP-1..2`)
;;;
;;; Key Algebraic Guarantees:
;;;   1. `HCPA-1a / 1b` Holographic Co-Routing: Plane-0 `<= 128 B` clause
;;;      expert-affinity holograms resolved at `SGPT` cut time overlap cold
;;;      `S2` expert DMA behind compute (`max(comp, dma) + res < comp + dma + res`)
;;;      while enforcing fail-closed `DRed` liveness (`0` zombie DMA bytes),
;;;      exact `(modelEpoch, plasticityEpoch)` match, and protected Base-Core
;;;      partition `[0 .. baseCoreCap)` (`0` Base-Core evictions).
;;;   2. `HCPA-2a / 2b` & `Dim V` Proof-Carrying Online Super-Wave Evolution:
;;;      In-process Lake-locked `FormalProofKernelCap.` (`attestDigest` TOCTOU
;;;      lock `verifiedDigest == candidateDigest` + `O(1)` `1/5` `closePending`
;;;      selective recertification, `0` IPC serialization bytes), strict wave
;;;      reduction (`0 < candidateWaves < baselineWaves`), SRAM ceiling
;;;      compliance, `Ordered-Spine 0-ULP`, conformal risk `<= 105 mnats`, and
;;;      turn-quiescent atomic seqlock catalog swap (`inFlightGpuWaves == 0`,
;;;      `0` mid-wave tearing).
;;;   3. `TMBP-1..2` CEGAR Progressive Bitplane (`MSB -> LSB`) Exact Winner &
;;;      Multi-Axis Compound Roofline Auditor.
;;;
;;; Strictly ZERO C/FFI, ZERO upward runtime imports, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-attest-digest)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!))

(export
  ;; Constitutional bounds & obligation bitmasks
  +holo-plane0-max-bytes+
  +holo-tau-cert-mnats+
  +holo-obl-bit-coroute-env+
  +holo-obl-bit-base-core+
  +holo-obl-bit-plane0-cap+
  +holo-obl-bit-quiescent-swap+
  +holo-obl-bit-shadow-risk+
  +holo-full-obligation-mask+
  +holo-obligation-dep-masks+
  ;; HCPA-1 structs & functions
  (struct-out holo-epoch-envelope)
  (struct-out holo-clause-hologram)
  (struct-out holo-prefetch-descriptor)
  (struct-out holo-corouting-plan)
  (struct-out holo-corouting-index)
  holo-divorced-reactive-wall-us
  holo-corouted-wall-us
  holo-overlap-savings-us
  holo-prefetch-admissible?
  holo-index-create
  holo-index-envelope
  holo-index-register-hologram!
  holo-index-dred-retract-clause!
  holo-index-bump-model-epoch!
  holo-index-bump-plasticity-epoch!
  holo-index-plan-lookahead-prefetches!
  holo-index-stats
  ;; HCPA-2/3 & Dim V structs & functions
  (struct-out superwave-catalog-entry)
  (struct-out superwave-candidate-proposal)
  (struct-out superwave-swap-verdict)
  (struct-out quiescent-superwave-catalog)
  superwave-compute-canonical-digest
  superwave-evolution-admissible?
  superwave-catalog-create
  superwave-catalog-register-rule!
  superwave-catalog-registered-rules
  superwave-catalog-enter-wave!
  superwave-catalog-exit-wave!
  superwave-catalog-in-flight-waves
  superwave-catalog-read-consistent
  superwave-catalog-propose-and-swap!
  superwave-catalog-stats
  ;; TMBP-1..2 CEGAR bitplane & compound roofline
  cegar-msb-margin-certified?
  cegar-progressive-select-winner
  compound-roofline-audit
  ;; POO prototype
  HolographicCoroutingEvolutionEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(def +holo-plane0-max-bytes+        128)
(def +holo-tau-cert-mnats+          105)
(def +holo-obl-bit-coroute-env+     #b00001)
(def +holo-obl-bit-base-core+       #b00010)
(def +holo-obl-bit-plane0-cap+      #b00100)
(def +holo-obl-bit-quiescent-swap+  #b01000)
(def +holo-obl-bit-shadow-risk+     #b10000)
(def +holo-full-obligation-mask+    #b11111)
(def +holo-obligation-dep-masks+
  (list +holo-obl-bit-coroute-env+
        +holo-obl-bit-base-core+
        +holo-obl-bit-plane0-cap+
        +holo-obl-bit-quiescent-swap+
        +holo-obl-bit-shadow-risk+))

;; ── 1. Law `HCPA-1`: `EMUU-KV` x `S2` Holographic Lookahead Co-Routing ─────

(defstruct holo-epoch-envelope
  ((active-model-epoch      : :fixnum)
   (active-plasticity-epoch : :fixnum)
   (base-core-cap           : :fixnum)
   (total-s2-slots          : :fixnum))
  final: #t)

(defstruct holo-clause-hologram
  ((clause-id           : :fixnum)
   (dred-live?          : :boolean)
   (model-epoch         : :fixnum)
   (plasticity-epoch    : :fixnum)
   (hologram-bytes      : :fixnum)
   (expert-ids          : :list)
   (staged-expert-bytes : :fixnum)
   (target-s2-slot      : :fixnum))
  final: #t)

(defstruct holo-prefetch-descriptor
  ((clause-id           : :fixnum)
   (expert-ids          : :list)
   (target-s2-slot      : :fixnum)
   (staged-expert-bytes : :fixnum))
  final: #t)

(defstruct holo-corouting-plan
  ((admitted-descriptors : :list)
   (rejected-zombies     : :fixnum)
   (rejected-stale-epoch : :fixnum)
   (rejected-base-core   : :fixnum)
   (rejected-oversized   : :fixnum)
   (divorced-wall-us     : :fixnum)
   (corouted-wall-us     : :fixnum)
   (saved-wall-us        : :fixnum)
   (staged-total-bytes   : :fixnum))
  final: #t)

(defstruct holo-corouting-index
  ((model-epoch-af      : AtomicFxBox)
   (plasticity-epoch-af : AtomicFxBox)
   (base-core-cap       : :fixnum)
   (total-s2-slots      : :fixnum)
   (entries-box         : :t)            ;; atomic-box holding alist (clause-id . holo-clause-hologram)
   (next-dyn-cursor-af  : AtomicFxBox)
   (admitted-cnt-af     : AtomicFxBox)
   (zombie-rej-af       : AtomicFxBox)
   (stale-rej-af        : AtomicFxBox)
   (basecore-rej-af     : AtomicFxBox)
   (saved-us-total-af   : AtomicFxBox))
  final: #t)

(def (holo-divorced-reactive-wall-us (compute-us : :fixnum)
                                     (prefetched-dma-us : :fixnum)
                                     (residual-dma-us : :fixnum)) => :fixnum
  (fx+ (fxmax 0 compute-us)
       (fx+ (fxmax 0 prefetched-dma-us)
            (fxmax 0 residual-dma-us))))

(def (holo-corouted-wall-us (compute-us : :fixnum)
                            (prefetched-dma-us : :fixnum)
                            (residual-dma-us : :fixnum)) => :fixnum
  (fx+ (fxmax (fxmax 0 compute-us) (fxmax 0 prefetched-dma-us))
       (fxmax 0 residual-dma-us)))

(def (holo-overlap-savings-us (compute-us : :fixnum)
                              (prefetched-dma-us : :fixnum)
                              (residual-dma-us : :fixnum)) => :fixnum
  (fx- (holo-divorced-reactive-wall-us compute-us prefetched-dma-us residual-dma-us)
       (holo-corouted-wall-us compute-us prefetched-dma-us residual-dma-us)))

;; Exact mirror of Lean `admitHolographicPrefetch`: fail-closed on retracted
;; `DRed` clauses, stale model/plasticity epochs, oversized Plane-0 headers
;; (`> 128 B`), zero payload, or Base-Core encroachment (`slot < baseCoreCap`).
(def (holo-prefetch-admissible? (env : holo-epoch-envelope)
                                (hint : holo-clause-hologram)) => :boolean
  (and (holo-clause-hologram-dred-live? hint)
       (fx= (holo-clause-hologram-model-epoch hint)
            (holo-epoch-envelope-active-model-epoch env))
       (fx= (holo-clause-hologram-plasticity-epoch hint)
            (holo-epoch-envelope-active-plasticity-epoch env))
       (fx> (holo-clause-hologram-hologram-bytes hint) 0)
       (fx<= (holo-clause-hologram-hologram-bytes hint) +holo-plane0-max-bytes+)
       (fx> (holo-clause-hologram-staged-expert-bytes hint) 0)
       (fx>= (holo-clause-hologram-target-s2-slot hint)
             (holo-epoch-envelope-base-core-cap env))
       (fx< (holo-clause-hologram-target-s2-slot hint)
            (holo-epoch-envelope-total-s2-slots env))))

(def (holo-index-create (initial-model-epoch : :fixnum)
                        (initial-plasticity-epoch : :fixnum)
                        (base-core-cap : :fixnum)
                        (total-s2-slots : :fixnum)) => holo-corouting-index
  (let* ((bc  (fxmax 1 base-core-cap))
         (tot (fxmax (fx+ bc 1) total-s2-slots)))
    (make-holo-corouting-index
      (make-atomic-fxbox (fxmax 0 initial-model-epoch))
      (make-atomic-fxbox (fxmax 0 initial-plasticity-epoch))
      bc
      tot
      (make-atomic-box '())
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (holo-index-envelope (idx : holo-corouting-index)) => holo-epoch-envelope
  (make-holo-epoch-envelope
    (atomic-fxbox-ref (holo-corouting-index-model-epoch-af idx))
    (atomic-fxbox-ref (holo-corouting-index-plasticity-epoch-af idx))
    (holo-corouting-index-base-core-cap idx)
    (holo-corouting-index-total-s2-slots idx)))

(def (%holo-alist-put (entries : :list) (clause-id : :fixnum) (h : holo-clause-hologram)) => :list
  (let lp ((xs entries) (acc '()) (found? #f))
    (cond
      ((null? xs)
       (if found? (reverse acc) (cons (cons clause-id h) (reverse acc))))
      ((fx= (caar xs) clause-id)
       (lp (cdr xs) (cons (cons clause-id h) acc) #t))
      (else
       (lp (cdr xs) (cons (car xs) acc) found?)))))

(def (%holo-next-dynamic-slot! (idx : holo-corouting-index)) => :fixnum
  (let* ((bc   (holo-corouting-index-base-core-cap idx))
         (tot  (holo-corouting-index-total-s2-slots idx))
         (span (fxmax 1 (fx- tot bc)))
         (cur  (atomic-fxbox-fetch-add! (holo-corouting-index-next-dyn-cursor-af idx) 1)))
    (fx+ bc (fxmodulo (fxmax 0 cur) span))))

;; Registers a Plane-0 `<= 128 B` clause expert-affinity hologram.
;; When `requested-slot < 0`, allocates an elastic slot strictly in
;; `[baseCoreCap .. totalS2Slots)`. Explicit slots (including red-team probes)
;; are preserved verbatim so `holo-prefetch-admissible?` enforces the fence.
(def (holo-index-register-hologram! (idx : holo-corouting-index)
                                    (clause-id : :fixnum)
                                    (expert-ids : :list)
                                    (hologram-bytes : :fixnum)
                                    (staged-expert-bytes : :fixnum)
                                    (requested-slot -1)
                                    (model-epoch-override -1)
                                    (plasticity-epoch-override -1))
  (let* ((m-ep (if (fx>= model-epoch-override 0)
                 model-epoch-override
                 (atomic-fxbox-ref (holo-corouting-index-model-epoch-af idx))))
         (p-ep (if (fx>= plasticity-epoch-override 0)
                 plasticity-epoch-override
                 (atomic-fxbox-ref (holo-corouting-index-plasticity-epoch-af idx))))
         (slot (if (fx>= requested-slot 0)
                 requested-slot
                 (%holo-next-dynamic-slot! idx)))
         (h    (make-holo-clause-hologram
                 clause-id #t m-ep p-ep hologram-bytes expert-ids
                 staged-expert-bytes slot))
         (box  (holo-corouting-index-entries-box idx)))
    (let cas-lp ()
      (let* ((old (atomic-box-ref box))
             (nxt (%holo-alist-put old clause-id h)))
        (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
          h
          (cas-lp))))))

;; Fail-closed `DRed` clause retraction: marks `dred-live? = #f` so subsequent
;; `SGPT` cut lookaheads stage ZERO zombie cold-expert DMA bytes.
(def (holo-index-dred-retract-clause! (idx : holo-corouting-index)
                                      (clause-id : :fixnum)) => :boolean
  (let ((box (holo-corouting-index-entries-box idx)))
    (let cas-lp ()
      (let* ((old   (atomic-box-ref box))
             (found (assv clause-id old)))
        (if (not found)
          #f
          (let* ((h   (cdr found))
                 (nh  (make-holo-clause-hologram
                        (holo-clause-hologram-clause-id h)
                        #f
                        (holo-clause-hologram-model-epoch h)
                        (holo-clause-hologram-plasticity-epoch h)
                        (holo-clause-hologram-hologram-bytes h)
                        (holo-clause-hologram-expert-ids h)
                        (holo-clause-hologram-staged-expert-bytes h)
                        (holo-clause-hologram-target-s2-slot h)))
                 (nxt (%holo-alist-put old clause-id nh)))
            (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
              #t
              (cas-lp))))))))

(def (holo-index-bump-model-epoch! (idx : holo-corouting-index)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (holo-corouting-index-model-epoch-af idx) 1) 1))

(def (holo-index-bump-plasticity-epoch! (idx : holo-corouting-index)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (holo-corouting-index-plasticity-epoch-af idx) 1) 1))

;; Plans overlapped cold-expert DMA prefetches for resolved `SGPT` clause IDs.
(def (holo-index-plan-lookahead-prefetches! (idx : holo-corouting-index)
                                            (clause-ids : :list)
                                            (compute-window-us : :fixnum)
                                            (per-hint-dma-us : :fixnum)
                                            (residual-dma-us : :fixnum))
  => holo-corouting-plan
  (let* ((env     (holo-index-envelope idx))
         (entries (atomic-box-ref (holo-corouting-index-entries-box idx))))
    (let lp ((cids clause-ids)
             (admitted-rev '())
             (rej-z 0) (rej-s 0) (rej-bc 0) (rej-ov 0)
             (staged-bytes 0))
      (if (null? cids)
        (let* ((descs      (reverse admitted-rev))
               (n-ok       (length descs))
               (pref-dma   (fx* n-ok (fxmax 0 per-hint-dma-us)))
               (div-us     (holo-divorced-reactive-wall-us compute-window-us pref-dma residual-dma-us))
               (co-us      (holo-corouted-wall-us compute-window-us pref-dma residual-dma-us))
               (saved-us   (fx- div-us co-us)))
          (when (fx> n-ok 0)
            (atomic-fxbox-fetch-add! (holo-corouting-index-admitted-cnt-af idx) n-ok))
          (when (fx> rej-z 0)
            (atomic-fxbox-fetch-add! (holo-corouting-index-zombie-rej-af idx) rej-z))
          (when (fx> rej-s 0)
            (atomic-fxbox-fetch-add! (holo-corouting-index-stale-rej-af idx) rej-s))
          (when (fx> rej-bc 0)
            (atomic-fxbox-fetch-add! (holo-corouting-index-basecore-rej-af idx) rej-bc))
          (when (fx> saved-us 0)
            (atomic-fxbox-fetch-add! (holo-corouting-index-saved-us-total-af idx) saved-us))
          (make-holo-corouting-plan
            descs rej-z rej-s rej-bc rej-ov div-us co-us saved-us staged-bytes))
        (let ((pair (assv (car cids) entries)))
          (if (not pair)
            (lp (cdr cids) admitted-rev rej-z rej-s rej-bc rej-ov staged-bytes)
            (let ((h (cdr pair)))
              (cond
                ((holo-prefetch-admissible? env h)
                 (let ((d (make-holo-prefetch-descriptor
                            (holo-clause-hologram-clause-id h)
                            (holo-clause-hologram-expert-ids h)
                            (holo-clause-hologram-target-s2-slot h)
                            (holo-clause-hologram-staged-expert-bytes h))))
                   (lp (cdr cids)
                       (cons d admitted-rev)
                       rej-z rej-s rej-bc rej-ov
                       (fx+ staged-bytes (holo-clause-hologram-staged-expert-bytes h)))))
                ((not (holo-clause-hologram-dred-live? h))
                 (lp (cdr cids) admitted-rev (fx+ rej-z 1) rej-s rej-bc rej-ov staged-bytes))
                ((or (not (fx= (holo-clause-hologram-model-epoch h)
                               (holo-epoch-envelope-active-model-epoch env)))
                     (not (fx= (holo-clause-hologram-plasticity-epoch h)
                               (holo-epoch-envelope-active-plasticity-epoch env))))
                 (lp (cdr cids) admitted-rev rej-z (fx+ rej-s 1) rej-bc rej-ov staged-bytes))
                ((or (fx< (holo-clause-hologram-target-s2-slot h)
                          (holo-epoch-envelope-base-core-cap env))
                     (fx>= (holo-clause-hologram-target-s2-slot h)
                           (holo-epoch-envelope-total-s2-slots env)))
                 (lp (cdr cids) admitted-rev rej-z rej-s (fx+ rej-bc 1) rej-ov staged-bytes))
                (else
                 (lp (cdr cids) admitted-rev rej-z rej-s rej-bc (fx+ rej-ov 1) staged-bytes))))))))))

(def (holo-index-stats (idx : holo-corouting-index)) => :list
  (list (cons 'model-epoch      (atomic-fxbox-ref (holo-corouting-index-model-epoch-af idx)))
        (cons 'plasticity-epoch (atomic-fxbox-ref (holo-corouting-index-plasticity-epoch-af idx)))
        (cons 'base-core-cap    (holo-corouting-index-base-core-cap idx))
        (cons 'total-s2-slots   (holo-corouting-index-total-s2-slots idx))
        (cons 'hologram-count   (length (atomic-box-ref (holo-corouting-index-entries-box idx))))
        (cons 'admitted-count   (atomic-fxbox-ref (holo-corouting-index-admitted-cnt-af idx)))
        (cons 'zombie-rejected  (atomic-fxbox-ref (holo-corouting-index-zombie-rej-af idx)))
        (cons 'stale-rejected   (atomic-fxbox-ref (holo-corouting-index-stale-rej-af idx)))
        (cons 'basecore-rej     (atomic-fxbox-ref (holo-corouting-index-basecore-rej-af idx)))
        (cons 'saved-wall-us    (atomic-fxbox-ref (holo-corouting-index-saved-us-total-af idx)))))

;; ── 2. Law `HCPA-2/3` & `Dim V`: Proof-Carrying Online Super-Wave Evolution ─

(defstruct superwave-catalog-entry
  ((recipe-tag       : :symbol)
   (active-waves     : :fixnum)
   (sram-bytes       : :fixnum)
   (attested-digest  : :string)
   (generation       : :fixnum)
   (cert-mask        : :fixnum))
  final: #t)

(defstruct superwave-candidate-proposal
  ((proposal-id          : :fixnum)
   (recipe-tag           : :symbol)
   (ordered-spine-0ulp?  : :boolean)
   (candidate-waves      : :fixnum)
   (baseline-waves       : :fixnum)
   (candidate-sram       : :fixnum)
   (sram-cap             : :fixnum)
   (shadow-risk-mnats    : :fixnum)
   (tau-cert-mnats       : :fixnum)
   (changed-slot-mask    : :fixnum)
   (serialized-ipc-bytes : :fixnum)
   (candidate-digest     : :string)
   (recipe-canonical-str : :string))
  final: #t)

(defstruct superwave-swap-verdict
  ((admitted?        : :boolean)
   (reason           : :symbol)
   (verified-digest  : :string)
   (pending-mask     : :fixnum)
   (recert-mask      : :fixnum)
   (seqlock-gen      : :fixnum)
   (active-waves     : :fixnum))
  final: #t)

(defstruct quiescent-superwave-catalog
  ((seqlock-af         : AtomicFxBox)   ;; even = stable, odd = writer active
   (in-flight-waves-af : AtomicFxBox)
   (active-entry-box   : :t)            ;; atomic-box holding superwave-catalog-entry
   (cert-mask-af       : AtomicFxBox)
   (swaps-committed-af : AtomicFxBox)
   (rej-toctou-af      : AtomicFxBox)
   (rej-midwave-af     : AtomicFxBox)
   (rej-regression-af  : AtomicFxBox)
   (rej-risk-af        : AtomicFxBox)
   (recert-ops-af      : AtomicFxBox)
   (rules-box          : :t))           ;; atomic-box holding open alist (rule-sym . pred)
  final: #t)

;; Computes zero-serialization in-process `LeanPoo` digest (`attestDigest`) over
;; canonical recipe identity (`0` IPC/JSON bytes).
(def (superwave-compute-canonical-digest (recipe-canonical-str : :string)) => :string
  (if (active-formal-proof-kernel-capability)
    (formal-proof-kernel-attest-digest recipe-canonical-str)
    ""))

;; Pure decision predicate mirroring Lean `admitSuperWaveEvolution` and
;; `admitProofCarryingQuiescentSwap`.
(def (superwave-evolution-admissible? (ordered-spine-0ulp? : :boolean)
                                      (candidate-waves : :fixnum)
                                      (baseline-waves : :fixnum)
                                      (candidate-sram : :fixnum)
                                      (sram-cap : :fixnum)
                                      (shadow-risk-mnats : :fixnum)
                                      (tau-cert-mnats : :fixnum)
                                      (in-flight-waves : :fixnum)
                                      (serialized-ipc-bytes : :fixnum)) => :boolean
  (and ordered-spine-0ulp?
       (fx> candidate-waves 0)
       (fx< candidate-waves baseline-waves)
       (fx>= candidate-sram 0)
       (fx<= candidate-sram sram-cap)
       (fx>= shadow-risk-mnats 0)
       (fx<= shadow-risk-mnats tau-cert-mnats)
       (fx<= tau-cert-mnats +holo-tau-cert-mnats+)
       (fx= in-flight-waves 0)
       (fx= serialized-ipc-bytes 0)))

(def (superwave-catalog-create (initial-tag : :symbol)
                               (initial-waves : :fixnum)
                               (initial-sram : :fixnum)) => quiescent-superwave-catalog
  (let* ((w0     (fxmax 1 initial-waves))
         (s0     (fxmax 0 initial-sram))
         (canon  (string-append "superwave:" (symbol->string initial-tag)
                                ":w=" (number->string w0)
                                ":sram=" (number->string s0)))
         (dig    (superwave-compute-canonical-digest canon))
         (entry  (make-superwave-catalog-entry
                   initial-tag w0 s0 dig 0 +holo-full-obligation-mask+)))
    (make-quiescent-superwave-catalog
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-box entry)
      (make-atomic-fxbox +holo-full-obligation-mask+)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-box
        (list (cons 'ordered-spine-0ulp
                    (lambda (p) (superwave-candidate-proposal-ordered-spine-0ulp? p)))
              (cons 'strict-wave-reduction
                    (lambda (p)
                      (and (fx> (superwave-candidate-proposal-candidate-waves p) 0)
                           (fx< (superwave-candidate-proposal-candidate-waves p)
                                (superwave-candidate-proposal-baseline-waves p)))))
              (cons 'sram-ceiling
                    (lambda (p)
                      (fx<= (superwave-candidate-proposal-candidate-sram p)
                            (superwave-candidate-proposal-sram-cap p)))))))))

;; Open extensible evolution rule registration (zero fixed-cardinality lock-in).
(def (superwave-catalog-register-rule! (cat : quiescent-superwave-catalog)
                                       (rule-name : :symbol)
                                       (pred : :procedure)) => :boolean
  (let ((box (quiescent-superwave-catalog-rules-box cat)))
    (let cas-lp ()
      (let* ((old (atomic-box-ref box))
             (nxt (cons (cons rule-name pred)
                        (let filt ((xs old) (acc '()))
                          (cond
                            ((null? xs) (reverse acc))
                            ((eq? (caar xs) rule-name) (filt (cdr xs) acc))
                            (else (filt (cdr xs) (cons (car xs) acc))))))))
        (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
          #t
          (cas-lp))))))

(def (superwave-catalog-registered-rules (cat : quiescent-superwave-catalog)) => :list
  (map car (atomic-box-ref (quiescent-superwave-catalog-rules-box cat))))

(def (superwave-catalog-enter-wave! (cat : quiescent-superwave-catalog)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-in-flight-waves-af cat) 1) 1))

(def (superwave-catalog-exit-wave! (cat : quiescent-superwave-catalog)) => :fixnum
  (let ((af (quiescent-superwave-catalog-in-flight-waves-af cat)))
    (let cas-lp ()
      (let* ((cur (atomic-fxbox-ref af))
             (nxt (fxmax 0 (fx- cur 1))))
        (if (fx= (atomic-fxbox-compare-and-swap! af cur nxt (memory-order acquire-release)) cur)
          nxt
          (cas-lp))))))

(def (superwave-catalog-in-flight-waves (cat : quiescent-superwave-catalog)) => :fixnum
  (atomic-fxbox-ref (quiescent-superwave-catalog-in-flight-waves-af cat)))

;; Lock-free seqlock consistent snapshot reader (`0` OS mutexes, retries if writer odd).
(def (superwave-catalog-read-consistent (cat : quiescent-superwave-catalog))
  => superwave-catalog-entry
  (let ((seq-af (quiescent-superwave-catalog-seqlock-af cat))
        (ebox   (quiescent-superwave-catalog-active-entry-box cat)))
    (let lp ((spins 0))
      (let ((s1 (atomic-fxbox-ref seq-af)))
        (if (not (fx= (fxand s1 1) 0))
          (begin
            (when (fx> spins 4) (host-thread-yield!))
            (lp (fx+ spins 1)))
          (let* ((entry (atomic-box-ref ebox))
                 (s2    (atomic-fxbox-ref seq-af)))
            (if (fx= s1 s2)
              entry
              (lp (fx+ spins 1)))))))))

(def (%check-open-rules (rules : :list) (p : superwave-candidate-proposal)) => :boolean
  (let lp ((rs rules))
    (cond
      ((null? rs) #t)
      (((cdar rs) p) (lp (cdr rs)))
      (else #f))))

;; Evaluates an online Super-Wave evolution candidate via live Lake-locked
;; `FormalProofKernelCap.` (`attestDigest` + `pendingMask` + `closePending`),
;; rejecting TOCTOU drift, IPC marshaling, mid-wave tearing, wave regressions,
;; SRAM overflow, or risk breach fail-closed.
(def (superwave-catalog-propose-and-swap! (cat : quiescent-superwave-catalog)
                                          (p : superwave-candidate-proposal))
  => superwave-swap-verdict
  (let* ((cur-entry  (superwave-catalog-read-consistent cat))
         (cur-waves  (superwave-catalog-entry-active-waves cur-entry))
         (cur-seq    (atomic-fxbox-ref (quiescent-superwave-catalog-seqlock-af cat)))
         (in-flight  (superwave-catalog-in-flight-waves cat))
         (verified   (superwave-compute-canonical-digest
                       (superwave-candidate-proposal-recipe-canonical-str p)))
         (cand-dig   (superwave-candidate-proposal-candidate-digest p))
         (ipc-bytes  (superwave-candidate-proposal-serialized-ipc-bytes p))
         (risk       (superwave-candidate-proposal-shadow-risk-mnats p))
         (tau        (superwave-candidate-proposal-tau-cert-mnats p))
         (rules-ok?  (%check-open-rules
                       (atomic-box-ref (quiescent-superwave-catalog-rules-box cat)) p)))
    (cond
      ;; 1. Zero-serialization & TOCTOU digest lock (`HCPA-2a / 2b`)
      ((or (not (active-formal-proof-kernel-capability))
           (fx= (string-length verified) 0)
           (not (fx= ipc-bytes 0))
           (not (string=? verified cand-dig)))
       (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-rej-toctou-af cat) 1)
       (make-superwave-swap-verdict #f 'toctou-or-ipc-rejected verified 0 0 cur-seq cur-waves))
      ;; 2. Turn-quiescent gate (`inFlightGpuWaves == 0`, zero mid-wave tearing)
      ((not (fx= in-flight 0))
       (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-rej-midwave-af cat) 1)
       (make-superwave-swap-verdict #f 'midwave-non-quiescent-rejected verified 0 0 cur-seq cur-waves))
      ;; 3. Conformal shadow risk gate (`<= tau <= 105 mnats`)
      ((or (fx< risk 0) (fx> risk tau) (fx> tau +holo-tau-cert-mnats+))
       (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-rej-risk-af cat) 1)
       (make-superwave-swap-verdict #f 'shadow-risk-exceeded verified 0 0 cur-seq cur-waves))
      ;; 4. Strict Super-Wave dominance (`0 < cand < base`, `sram <= cap`, `0-ULP`, open rules)
      ((or (not rules-ok?)
           (not (superwave-evolution-admissible?
                  (superwave-candidate-proposal-ordered-spine-0ulp? p)
                  (superwave-candidate-proposal-candidate-waves p)
                  (fxmin (superwave-candidate-proposal-baseline-waves p) cur-waves)
                  (superwave-candidate-proposal-candidate-sram p)
                  (superwave-candidate-proposal-sram-cap p)
                  risk tau in-flight ipc-bytes)))
       (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-rej-regression-af cat) 1)
       (make-superwave-swap-verdict #f 'superwave-regression-or-rule-rejected verified 0 0 cur-seq cur-waves))
      ;; 5. Live `LeanPoo` `O(1)` selective `closePending` recertification + atomic Seqlock swap
      (else
       (let* ((old-mask (atomic-fxbox-ref (quiescent-superwave-catalog-cert-mask-af cat)))
              (changed  (fxand (superwave-candidate-proposal-changed-slot-mask p)
                               +holo-full-obligation-mask+))
              (pending  (formal-proof-kernel-pending-mask
                          +holo-obligation-dep-masks+ changed))
              (recert   (formal-proof-kernel-close-pending-mask
                          old-mask +holo-full-obligation-mask+ pending pending)))
         (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-recert-ops-af cat) 1)
         (if (not (fx= recert +holo-full-obligation-mask+))
           (make-superwave-swap-verdict #f 'obligation-closure-failed verified pending recert cur-seq cur-waves)
           ;; Double-check quiescence under seqlock transition (even -> odd -> even)
           (let ((seq-af (quiescent-superwave-catalog-seqlock-af cat)))
             (let acquire ()
               (let ((s (atomic-fxbox-ref seq-af)))
                 (cond
                   ((not (fx= (fxand s 1) 0))
                    (host-thread-yield!)
                    (acquire))
                   ((not (fx= (superwave-catalog-in-flight-waves cat) 0))
                    (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-rej-midwave-af cat) 1)
                    (make-superwave-swap-verdict #f 'midwave-non-quiescent-rejected verified pending recert s cur-waves))
                   ((fx= (atomic-fxbox-compare-and-swap! seq-af s (fx+ s 1) (memory-order acquire-release)) s)
                    ;; Inside odd write section: publish new immutable catalog entry
                    (let* ((next-gen (fx+ (superwave-catalog-entry-generation cur-entry) 1))
                           (next-w   (superwave-candidate-proposal-candidate-waves p))
                           (next-ent (make-superwave-catalog-entry
                                       (superwave-candidate-proposal-recipe-tag p)
                                       next-w
                                       (superwave-candidate-proposal-candidate-sram p)
                                       verified
                                       next-gen
                                       recert)))
                      (atomic-box-set! (quiescent-superwave-catalog-active-entry-box cat) next-ent)
                      (atomic-fxbox-set! (quiescent-superwave-catalog-cert-mask-af cat) recert)
                      (atomic-fxbox-set! seq-af (fx+ s 2))
                      (atomic-fxbox-fetch-add! (quiescent-superwave-catalog-swaps-committed-af cat) 1)
                      (make-superwave-swap-verdict #t 'committed verified pending recert (fx+ s 2) next-w)))
                   (else (acquire))))))))))))

(def (superwave-catalog-stats (cat : quiescent-superwave-catalog)) => :list
  (let ((ent (superwave-catalog-read-consistent cat)))
    (list (cons 'recipe-tag         (superwave-catalog-entry-recipe-tag ent))
          (cons 'active-waves       (superwave-catalog-entry-active-waves ent))
          (cons 'sram-bytes         (superwave-catalog-entry-sram-bytes ent))
          (cons 'generation         (superwave-catalog-entry-generation ent))
          (cons 'seqlock-version    (atomic-fxbox-ref (quiescent-superwave-catalog-seqlock-af cat)))
          (cons 'in-flight-waves    (superwave-catalog-in-flight-waves cat))
          (cons 'swaps-committed    (atomic-fxbox-ref (quiescent-superwave-catalog-swaps-committed-af cat)))
          (cons 'rejected-toctou    (atomic-fxbox-ref (quiescent-superwave-catalog-rej-toctou-af cat)))
          (cons 'rejected-midwave   (atomic-fxbox-ref (quiescent-superwave-catalog-rej-midwave-af cat)))
          (cons 'rejected-regress   (atomic-fxbox-ref (quiescent-superwave-catalog-rej-regression-af cat)))
          (cons 'rejected-risk      (atomic-fxbox-ref (quiescent-superwave-catalog-rej-risk-af cat)))
          (cons 'recert-ops         (atomic-fxbox-ref (quiescent-superwave-catalog-recert-ops-af cat))))))

;; ── 3. Law `TMBP-1..2`: `CEGAR` Progressive Bitplane & Compound Roofline ───

;; Exact mirror of Lean `cegarMsbMarginCertified`: certifies `MSB`-only winner
;; (`0` `LSB` bytes read) iff `msb-best - msb-runner > 2 * eps-rem`.
(def (cegar-msb-margin-certified? (msb-best : :fixnum)
                                  (msb-runner : :fixnum)
                                  (eps-rem : :fixnum)) => :boolean
  (fx> (fx- msb-best msb-runner) (fx* 2 (fxmax 0 eps-rem))))

;; Returns `(values winner-id escalated-lsb?)`.
(def (cegar-progressive-select-winner (best-id : :fixnum)
                                      (runner-id : :fixnum)
                                      (msb-best : :fixnum)
                                      (msb-runner : :fixnum)
                                      (lsb-best : :fixnum)
                                      (lsb-runner : :fixnum)
                                      (eps-rem : :fixnum))
  (if (cegar-msb-margin-certified? msb-best msb-runner eps-rem)
    (values best-id #f)
    (let ((full-best   (fx+ msb-best lsb-best))
          (full-runner (fx+ msb-runner lsb-runner)))
      (values (if (fx< full-runner full-best) best-id runner-id) #t))))

;; Computes exact 4-axis multiplicative compound EDVM roofline dominance.
(def (compound-roofline-audit (coalesced-agents : :fixnum)
                              (concept-span : :fixnum)
                              (total-super32-pages : :fixnum)
                              (mounted-super32-pages : :fixnum)
                              (full-bitplane-bytes : :fixnum)
                              (effective-bitplane-bytes : :fixnum)) => :list
  (let* ((k     (fxmax 1 coalesced-agents))
         (s     (fxmax 1 concept-span))
         (ptot  (fxmax 1 total-super32-pages))
         (pmnt  (fxmin ptot (fxmax 1 mounted-super32-pages)))
         (bfull (fxmax 1 full-bitplane-bytes))
         (beff  (fxmin bfull (fxmax 1 effective-bitplane-bytes)))
         (dense (* k s ptot bfull))
         (edvm  (* pmnt beff))
         (ratio (fl/ (exact->inexact dense) (exact->inexact edvm))))
    (list (cons 'dense-dram-bytes   dense)
          (cons 'edvm-dram-bytes    edvm)
          (cons 'strict-dominance?  (< edvm dense))
          (cons 'reduction-factor   ratio))))

;; ── 4. POO Prototype ───────────────────────────────────────────────────────

(.def (HolographicCoroutingEvolutionEngine. @ AlgorithmEngineBase.)
  feature: 'holographic-corouting-evolution
  plane0-max-bytes: +holo-plane0-max-bytes+
  tau-cert-mnats: +holo-tau-cert-mnats+
  full-obligation-mask: +holo-full-obligation-mask+
  (prefetch-admissible? := holo-prefetch-admissible?)
  (create-corouting-index := holo-index-create)
  (register-hologram! := holo-index-register-hologram!)
  (dred-retract-clause! := holo-index-dred-retract-clause!)
  (plan-lookahead-prefetches! := holo-index-plan-lookahead-prefetches!)
  (compute-canonical-digest := superwave-compute-canonical-digest)
  (create-superwave-catalog := superwave-catalog-create)
  (register-evolution-rule! := superwave-catalog-register-rule!)
  (propose-and-swap! := superwave-catalog-propose-and-swap!)
  (cegar-select-winner := cegar-progressive-select-winner)
  (compound-roofline-audit := compound-roofline-audit))
