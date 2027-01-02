;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-certified-holographic
;;;
;;; Single-Source-of-Truth Closed-Loop Attachment of:
;;;   1. Law 7 Continuous `InformationCertificate.` Unified Batched / Tree / M-Cone
;;;      (`B = 1..16`, `is_tree in {0, 1, 2}`) `CertifiedSuper32AttentionBank.`, and
;;;   2. Law 8 Read-Only `B >= 1` `HolographicRouterTap.`
;;; directly onto `EpistemicChatSession.` (`epistemic-chat-driver`) and
;;; `EpistemicChatIcsBridge.` via their canonical three-plane `C4RewriterStack.`!
;;;
;;; Formal Proofs:
;;;   - `BatchedCertifiedSuper32AndStackSafety.lean` (Theorems BC-0..BC-6 & `[RED-NEG-BC-1..5]`)
;;;   - `IcsBatchedCertifiedSuper32StackSpec.lean` (`LeanPoo.Quint` dual `Protocol` + 4 delta mutants).
;;;
;;; Architectural Properties:
;;;   - ZERO binary Dual Mode: one continuous `InformationCertificate.` lattice
;;;     (`ZeroUlpExactCert.`, `ArgmaxInvariantCert.`, `BoundedKlCert.`, `CanonicalQuotientCert.`)
;;;     governs BOTH `B = 1` streaming decode AND `B = 2..16` (`Trace-JIT`, Tree Verify,
;;;     and single-request `K = 1` `M-Cone` parallel subgoals!).
;;;   - Three-plane `C4RewriterStack.` composition guarantees deterministic canonical order
;;;     across `op-rewriter`, `pre-submit-hook`, and `post-op-hook`, surviving `PVM`
;;;     suspension and sibling attach/detach in any permutation.
;;;   - Strictly idempotent leak-free detach + free (`0` leaked GPU buffers).
;;;   - Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes, ZERO host paths.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/calibrated-pruner-and-resident-dflash-policy
                 zpr-pruner-calibrated-entropy-bits)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-certificate!)
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-session)

(export
  epistemic-chat-certified-super32-bank
  epistemic-chat-holographic-tap
  epistemic-chat-holographic-moe-corouter
  epistemic-chat-attach-certified-super32!
  epistemic-chat-set-certified-certificate!
  epistemic-chat-set-certified-org-anchors!
  epistemic-chat-detach-certified-super32!
  epistemic-chat-certified-super32-stats
  with-epistemic-chat-certified-super32
  epistemic-chat-attach-holographic-tap!
  epistemic-chat-read-holographic-tap-coords!
  epistemic-chat-detach-holographic-tap!
  epistemic-chat-holographic-tap-stats
  with-epistemic-chat-holographic-tap
  epistemic-chat-attach-holographic-moe-corouter!
  epistemic-chat-sync-holographic-moe-coords!
  epistemic-chat-clear-holographic-slc-ring!
  epistemic-chat-set-holographic-slc-ring-enabled!
  epistemic-chat-apply-entropy-governor-wave!
  epistemic-chat-detach-holographic-moe-corouter!
  epistemic-chat-holographic-moe-corouter-stats
  with-epistemic-chat-holographic-moe-corouter
  epistemic-chat-logit-entropy-sensor
  epistemic-chat-attach-logit-entropy-sensor!
  epistemic-chat-detach-logit-entropy-sensor!
  epistemic-chat-poll-entropy!
  epistemic-chat-poll-dual-sensor-entropy!
  epistemic-chat-logit-entropy-sensor-stats
  with-epistemic-chat-logit-entropy-sensor
  epistemic-chat-attach-autonomous-entropy-loop!
  epistemic-chat-detach-autonomous-entropy-loop!
  with-epistemic-chat-autonomous-entropy-loop
  epistemic-chat-ics-attach-certified-holographic!
  epistemic-chat-ics-detach-certified-holographic!
  epistemic-chat-ics-certified-holographic-stats
  EpistemicChatCertifiedHolographic.)

;; Return the active Law 7 `certified-super32-bank` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-certified-super32-bank (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-certified-super32 (epistemic-chat-driver-c4-stack drv)))

;; Return the active Law 8 `holographic-router-tap` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-holographic-tap (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-holographic-tap (epistemic-chat-driver-c4-stack drv)))

;; Return the active Law 7 × Law 8 `holographic-moe-corouter` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-holographic-moe-corouter (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-holographic-moe-corouter (epistemic-chat-driver-c4-stack drv)))

;; Return the active Law 1 `logit-entropy-sensor` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-logit-entropy-sensor (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-logit-entropy-sensor (epistemic-chat-driver-c4-stack drv)))

;; Law 33 (`HR-1b`/`HR-1c`): Propagate active `InformationCertificate.` to Law 32's
;; zero-copy Dual-Regime expert-slab driver in O(1) (`0` GPU alloc, `0` tape recompile!).
(def (%sync-pre-wired-slab-cert! (drv : epistemic-chat-driver) cert) => :boolean
  (let* ((prog (jacobi-device-driver-prog (epistemic-chat-driver-jdrv drv)))
         (pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if pdrv
      (begin (pre-wired-expert-slab-driver-set-certificate! pdrv cert) #t)
      #f)))

;; Attach (or reconfigure) Law 7 continuous-certificate `CertifiedSuper32AttentionBank.`
;; (`B = 1..16`, `is_tree in {0, 1, 2}`) onto `drv`'s `C4RewriterStack.`.
;; Returns the active `certified-super32-bank`, or `#f` if the model has zero Global FP16 layers.
(def (epistemic-chat-attach-certified-super32!
       (drv : epistemic-chat-driver)
       certificate:  (cert ZeroUlpExactCert.)
       sink-blocks:  (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-certified-super32-bank drv))
           (bank (or cur
                     (certified-super32-bank-discover!
                       prog
                       certificate:  cert
                       sink-blocks:  sink-blks
                       local-blocks: local-blks))))
      (if (or (not (certified-super32-bank? bank))
              (fx<= (vector-length (certified-super32-bank-layers (:- bank certified-super32-bank))) 0))
        (begin
          (when (and (not cur) (certified-super32-bank? bank))
            (certified-super32-bank-free! (:- bank certified-super32-bank)))
          #f)
        (let ((b (:- bank certified-super32-bank)))
          (certified-super32-bank-set-certificate! b cert)
          (%sync-pre-wired-slab-cert! drv cert)
          (c4-rewriter-stack-set-certified-super32! d.c4-stack tenc b)
          b)))))

;; Dynamically morph the continuous `InformationCertificate.` IN-PLACE on GPU
;; (`wave_ctrl` for Law 7 `CertifiedSuper32`, `ctrl_buf` for Law 8 `HolographicMoeCoRouter.`,
;; and Law 33 `PreWiredExpertSlabDriver.` Resident-First mass floor) with ZERO CPU tape
;; recompiles (`Theorem ZM-1b`), invoking `c4-rewriter-stack-sync!` ONLY on Split-K promotion!
(def (epistemic-chat-set-certified-certificate!
       (drv : epistemic-chat-driver)
       cert) => :boolean
  (let ((b  (epistemic-chat-certified-super32-bank drv))
        (cr (epistemic-chat-holographic-moe-corouter drv))
        (pw (%sync-pre-wired-slab-cert! drv cert)))
    (if (and (not b) (not cr) (not pw))
      #f
      (using (d drv :- epistemic-chat-driver)
        (let ((need-sync? #f))
          (when b
            (when (certified-super32-bank-set-certificate! (:- b certified-super32-bank) cert)
              (set! need-sync? #t)))
          (when cr
            (holographic-moe-corouter-set-certificate! (:- cr holographic-moe-corouter) cert))
          (when need-sync?
            (c4-rewriter-stack-sync! d.c4-stack (jacobi-device-driver-tenc d.jdrv)))
          #t)))))

;; Upload `OrgContext` / `ISO GQL` Causal-Star anchor blocks into `drv`'s attached bank.
(def (epistemic-chat-set-certified-org-anchors!
       (drv : epistemic-chat-driver)
       (anchor-blocks : :list)) => :fixnum
  (let ((b (epistemic-chat-certified-super32-bank drv)))
    (if b
      (certified-super32-bank-set-org-anchors! (:- b certified-super32-bank) anchor-blocks)
      0)))

;; Idempotently detach `CertifiedSuper32AttentionBank.` from `drv`'s C4 stack and free GPU buffers.
(def (epistemic-chat-detach-certified-super32! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((b    (c4-rewriter-stack-certified-super32 d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (certified-super32-bank? b)
        (c4-rewriter-stack-set-certified-super32! d.c4-stack tenc #f)
        (certified-super32-bank-free! (:- b certified-super32-bank))
        (unless (epistemic-chat-holographic-moe-corouter drv)
          (%sync-pre-wired-slab-cert! drv ZeroUlpExactCert.)))))
  (void))

(def (epistemic-chat-certified-super32-stats (drv : epistemic-chat-driver))
  (let ((b (epistemic-chat-certified-super32-bank drv)))
    (and b
         (let-values (((sk ev anc) (certified-super32-bank-read-silicon-stats! (:- b certified-super32-bank))))
           (append (certified-super32-bank-stats (:- b certified-super32-bank))
                   `((hw-skipped-blocks . ,sk)
                     (hw-eval-blocks    . ,ev)
                     (hw-anchor-blocks  . ,anc)))))))

(def (with-epistemic-chat-certified-super32
       (drv : epistemic-chat-driver)
       thunk
       certificate:  (cert ZeroUlpExactCert.)
       sink-blocks:  (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2))
  (let ((bank (epistemic-chat-attach-certified-super32!
                drv certificate: cert sink-blocks: sink-blks local-blocks: local-blks)))
    (try
      (thunk bank)
      (finally
        (when bank (epistemic-chat-detach-certified-super32! drv))))))

;; Attach Law 8 read-only `B >= 1` `HolographicRouterTap.` onto `drv`'s `C4RewriterStack.`
;; `post-op-hook` plane (auto-skips with `0 B` GPU alloc on dense models!).
(def (epistemic-chat-attach-holographic-tap! (drv : epistemic-chat-driver))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-holographic-tap drv))
           (tap  (or cur (holographic-router-tap-discover! prog))))
      (if (or (not (holographic-router-tap? tap))
              (not (holographic-router-tap-supported? (:- tap holographic-router-tap))))
        (begin
          (when (and (not cur) (holographic-router-tap? tap))
            (holographic-router-tap-free! (:- tap holographic-router-tap)))
          #f)
        (begin
          (c4-rewriter-stack-set-holographic-tap! d.c4-stack tenc (:- tap holographic-router-tap))
          tap)))))

(def (epistemic-chat-read-holographic-tap-coords! (drv : epistemic-chat-driver)) => :list
  (let ((tap (epistemic-chat-holographic-tap drv)))
    (if tap
      (holographic-router-tap-read-coords! (:- tap holographic-router-tap))
      '())))

(def (epistemic-chat-detach-holographic-tap! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((tap  (c4-rewriter-stack-holographic-tap d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (holographic-router-tap? tap)
        (c4-rewriter-stack-set-holographic-tap! d.c4-stack tenc #f)
        (holographic-router-tap-free! (:- tap holographic-router-tap)))))
  (void))

(def (epistemic-chat-holographic-tap-stats (drv : epistemic-chat-driver))
  (let ((tap (epistemic-chat-holographic-tap drv)))
    (and tap (holographic-router-tap-stats (:- tap holographic-router-tap)))))

(def (with-epistemic-chat-holographic-tap (drv : epistemic-chat-driver) thunk)
  (let ((tap (epistemic-chat-attach-holographic-tap! drv)))
    (try
      (thunk tap)
      (finally
        (when tap (epistemic-chat-detach-holographic-tap! drv))))))

;; Attach Law 7 × Law 8 Root-Exact Per-Layer `HolographicMoeCoRouter.` onto `drv`'s
;; `C4RewriterStack.` `post-op-hook` plane (auto-skips with `0 B` GPU alloc on dense models!).
(def (epistemic-chat-attach-holographic-moe-corouter!
       (drv : epistemic-chat-driver)
       certificate: (cert ZeroUlpExactCert.)
       spine-rows:  (spine-rows : :fixnum := 1))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-holographic-moe-corouter drv))
           (cr   (or cur (holographic-moe-corouter-discover!
                           prog certificate: cert spine-rows: spine-rows))))
      (if (or (not (holographic-moe-corouter? cr))
              (not (holographic-moe-corouter-supported? (:- cr holographic-moe-corouter))))
        (begin
          (when (and (not cur) (holographic-moe-corouter? cr))
            (holographic-moe-corouter-free! (:- cr holographic-moe-corouter)))
          #f)
        (let ((c (:- cr holographic-moe-corouter)))
          (holographic-moe-corouter-set-certificate! c cert)
          (holographic-moe-corouter-set-spine-rows! c spine-rows)
          (%sync-pre-wired-slab-cert! drv cert)
          (c4-rewriter-stack-set-holographic-moe-corouter! d.c4-stack tenc c)
          c)))))

;; Upload per-layer `(layer . expert)` holographic coordinates into `drv`'s attached
;; `HolographicMoeCoRouter.` Plane 0 in-place (`ctrl_buf` updated, `0` CPU tape recompiles!).
(def (epistemic-chat-sync-holographic-moe-coords!
       (drv : epistemic-chat-driver)
       (coords : :list)) => :fixnum
  (let ((cr (epistemic-chat-holographic-moe-corouter drv)))
    (if (not cr)
      0
      (holographic-moe-corouter-upload-coords! (:- cr holographic-moe-corouter) coords))))

;; Clear Planes 1 & 2 rolling SLC working-set ring on turn/tenant reset (`0` bleed!).
(def (epistemic-chat-clear-holographic-slc-ring! (drv : epistemic-chat-driver)) => :void
  (let ((cr (epistemic-chat-holographic-moe-corouter drv)))
    (when cr
      (holographic-moe-corouter-clear-slc-ring! (:- cr holographic-moe-corouter))))
  (void))

;; Toggle in-silicon 2-wave rolling SLC ring on `drv`'s attached `HolographicMoeCoRouter.`
;; in-place (`ctrl_buf` updated, `0` CPU tape recompiles!).
(def (epistemic-chat-set-holographic-slc-ring-enabled!
       (drv : epistemic-chat-driver)
       (on? : :boolean)) => :boolean
  (let ((cr (epistemic-chat-holographic-moe-corouter drv)))
    (if (not cr)
      #f
      (begin
        (holographic-moe-corouter-set-slc-ring-enabled! (:- cr holographic-moe-corouter) on?)
        #t))))

;; Feed live wave Shannon predictive entropy (`h-bits`) into `gov` (`EntropyCertificateContinuumGovernor.`)
;; and atomically apply the resulting `InformationCertificate.` onto BOTH Law 7 `CertifiedSuper32`
;; and Law 8 `HolographicMoeCoRouter.` ONLY when the effective tier actually changed!
;; Returns `(values effective-cert changed?)`.
(def (epistemic-chat-apply-entropy-governor-wave!
       (drv : epistemic-chat-driver)
       (gov : entropy-cert-governor)
       (h-bits : :flonum))
  (let-values (((eff chg?) (entropy-cert-governor-observe-entropy! gov h-bits)))
    (when chg?
      (epistemic-chat-set-certified-certificate! drv eff))
    (values eff chg?)))

(def (epistemic-chat-detach-holographic-moe-corouter! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((cr   (c4-rewriter-stack-holographic-moe-cr d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (holographic-moe-corouter? cr)
        (c4-rewriter-stack-set-holographic-moe-corouter! d.c4-stack tenc #f)
        (holographic-moe-corouter-free! (:- cr holographic-moe-corouter))
        (unless (epistemic-chat-certified-super32-bank drv)
          (%sync-pre-wired-slab-cert! drv ZeroUlpExactCert.)))))
  (void))

(def (epistemic-chat-holographic-moe-corouter-stats (drv : epistemic-chat-driver))
  (let ((cr (epistemic-chat-holographic-moe-corouter drv)))
    (and cr (holographic-moe-corouter-stats (:- cr holographic-moe-corouter)))))

(def (with-epistemic-chat-holographic-moe-corouter
       (drv : epistemic-chat-driver)
       thunk
       certificate: (cert ZeroUlpExactCert.)
       spine-rows:  (spine-rows : :fixnum := 1))
  (let ((cr (epistemic-chat-attach-holographic-moe-corouter!
              drv certificate: cert spine-rows: spine-rows)))
    (try
      (thunk cr)
      (finally
        (when cr (epistemic-chat-detach-holographic-moe-corouter! drv))))))

;; Attach Law 1 zero-extra-weight-DRAM `LogitEntropySensor.` (`528 B` GPU footprint) onto `drv`'s
;; `C4RewriterStack.` `post-op-hook` plane (works identically on dense AND MoE models!).
(def (epistemic-chat-attach-logit-entropy-sensor! (drv : epistemic-chat-driver))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-logit-entropy-sensor drv))
           (sens (or cur (logit-entropy-sensor-discover! prog))))
      (if (or (not (logit-entropy-sensor? sens))
              (not (logit-entropy-sensor-supported? (:- sens logit-entropy-sensor))))
        (begin
          (when (and (not cur) (logit-entropy-sensor? sens))
            (logit-entropy-sensor-free! (:- sens logit-entropy-sensor)))
          #f)
        (begin
          (c4-rewriter-stack-set-logit-entropy-sensor! d.c4-stack tenc (:- sens logit-entropy-sensor))
          sens)))))

(def (epistemic-chat-detach-logit-entropy-sensor! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((sens (c4-rewriter-stack-logit-entropy-sens d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (logit-entropy-sensor? sens)
        (c4-rewriter-stack-set-logit-entropy-sensor! d.c4-stack tenc #f)
        (logit-entropy-sensor-free! (:- sens logit-entropy-sensor)))))
  (void))

;; Poll fresh live silicon Shannon entropy from `drv`'s attached `LogitEntropySensor.`
;; (`Theorem LE-3` monotonic GPU wave-nonce freshness).
;; Returns `(values fresh? max-h-bits spine-h-bits min-margin)`.
(def (epistemic-chat-poll-entropy! (drv : epistemic-chat-driver) (B : :fixnum := 1))
  (let ((sens (epistemic-chat-logit-entropy-sensor drv)))
    (if sens
      (logit-entropy-sensor-poll-wave! (:- sens logit-entropy-sensor) B)
      (values #f 0.0 0.0 0.0))))

;; Zero-blind-spot dual-sensor silicon entropy poller (`Theorems IE-2a..IE-2d`):
;;   1. Prefers fresh `LogitEntropySensor.` (`gpuWaves > lastSeenGpuWaves`, op 20 ran).
;;   2. Falls back to fresh `ExactBitplaneLmHeadPruner.` (`prunerWaveNonce > lastPrunerNonce`)
;;      reading `4 B` exact `out_margin[0]` (`0 B` extra weight DRAM, `0` extra GPU dispatches!)
;;      so `B = 1` pruned `Q6_K` steps (`Gemma-4-26B-A4B`) achieve 100% silicon entropy coverage!
;;   3. Returns `#f` (`'none`) when neither nonce advanced (never replays stale waves).
(def (epistemic-chat-poll-dual-sensor-entropy!
       (drv : epistemic-chat-driver)
       (B : :fixnum := 1)
       (last-pruner-nonce : :fixnum := 0))
  (let-values (((fresh? max-h spine-h min-mrg) (epistemic-chat-poll-entropy! drv B)))
    (if fresh?
      (values #t max-h spine-h min-mrg 'logit-sensor last-pruner-nonce)
      (let ((prn (jacobi-device-driver-pruner-opt (epistemic-chat-driver-jdrv drv))))
        (if (exact-lmhead-pruner? prn)
          (let* ((p   (:- prn exact-lmhead-pruner))
                 (cur (exact-lmhead-pruner-wave-nonce p)))
            (if (fx> cur last-pruner-nonce)
              (let* ((mrg (exact-lmhead-pruner-last-margin p 0))
                     (h   (zpr-pruner-calibrated-entropy-bits mrg)))
                (values #t h h mrg 'pruner-margin cur))
              (values #f 0.0 0.0 0.0 'none last-pruner-nonce)))
          (values #f 0.0 0.0 0.0 'none last-pruner-nonce))))))

(def (epistemic-chat-logit-entropy-sensor-stats (drv : epistemic-chat-driver))
  (let ((sens (epistemic-chat-logit-entropy-sensor drv)))
    (and sens (logit-entropy-sensor-stats (:- sens logit-entropy-sensor)))))

(def (with-epistemic-chat-logit-entropy-sensor (drv : epistemic-chat-driver) thunk)
  (let ((sens (epistemic-chat-attach-logit-entropy-sensor! drv)))
    (try
      (thunk sens)
      (finally
        (when sens (epistemic-chat-detach-logit-entropy-sensor! drv))))))

;; Close the live autonomous Law 1 -> Law 7 -> Law 8 feedback loop on BOTH `B = 1`
;; streaming decode AND `K = 1` `M-Cone` parallel subgoals with ZERO blind spots:
;; every completed wave polls fresh dual-sensor silicon entropy (`LogitEntropySensor.`
;; OR `ExactBitplaneLmHeadPruner.` exact margin) and feeds BOTH:
;;   1. `gov` (`EntropyCertificateContinuumGovernor.`) -> Law 7 KV + Law 8 MoE tiers, AND
;;   2. `drv`'s `EntropyTreeGovernor.` -> Law 1 cold-probe admission guard!
(def (epistemic-chat-attach-autonomous-entropy-loop!
       (drv : epistemic-chat-driver)
       (gov : entropy-cert-governor))
  (let* ((sens   (epistemic-chat-attach-logit-entropy-sensor! drv))
         (prn    (jacobi-device-driver-pruner-opt (epistemic-chat-driver-jdrv drv)))
         (has-p? (exact-lmhead-pruner? prn)))
    (if (and (not sens) (not has-p?))
      #f
      (let ((last-pn (if has-p? (exact-lmhead-pruner-wave-nonce (:- prn exact-lmhead-pruner)) 0))
            (egov    (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
        (set! (epistemic-chat-driver-wave-entropy-hook drv)
          (lambda (eff-b)
            (let-values (((fresh? max-h spine-h _min-mrg _src nxt-pn)
                          (epistemic-chat-poll-dual-sensor-entropy! drv eff-b last-pn)))
              (set! last-pn nxt-pn)
              (when fresh?
                (entropy-governor-observe-silicon-entropy! egov spine-h)
                (epistemic-chat-apply-entropy-governor-wave! drv gov max-h)))))
        (or sens prn)))))

(def (epistemic-chat-detach-autonomous-entropy-loop! (drv : epistemic-chat-driver)) => :void
  (set! (epistemic-chat-driver-wave-entropy-hook drv) #f)
  (epistemic-chat-detach-logit-entropy-sensor! drv)
  (void))

(def (with-epistemic-chat-autonomous-entropy-loop
       (drv : epistemic-chat-driver)
       (gov : entropy-cert-governor)
       thunk)
  (let ((sens (epistemic-chat-attach-autonomous-entropy-loop! drv gov)))
    (try
      (thunk sens)
      (finally
        (epistemic-chat-detach-autonomous-entropy-loop! drv)))))

;; Closed-loop `EpistemicChatIcsBridge.` attachment unifying BOTH Law 7 & Law 8 on C4 stack.
(def (epistemic-chat-ics-attach-certified-holographic!
       (bridge : epistemic-chat-ics-bridge)
       certificate:  (cert ZeroUlpExactCert.)
       sink-blocks:  (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (if (not (epistemic-chat-driver? drv))
      (values #f #f)
      (let* ((d    (:- drv epistemic-chat-driver))
             (bank (epistemic-chat-attach-certified-super32!
                     d certificate: cert sink-blocks: sink-blks local-blocks: local-blks))
             (tap  (epistemic-chat-attach-holographic-tap! d)))
        (epistemic-chat-attach-holographic-moe-corouter! d certificate: cert)
        (values bank tap)))))

(def (epistemic-chat-ics-detach-certified-holographic! (bridge : epistemic-chat-ics-bridge)) => :void
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (when (epistemic-chat-driver? drv)
      (let ((d (:- drv epistemic-chat-driver)))
        (epistemic-chat-detach-autonomous-entropy-loop! d)
        (epistemic-chat-detach-holographic-moe-corouter! d)
        (epistemic-chat-detach-holographic-tap! d)
        (epistemic-chat-detach-certified-super32! d))))
  (void))

(def (epistemic-chat-ics-certified-holographic-stats (bridge : epistemic-chat-ics-bridge))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (let ((d (:- drv epistemic-chat-driver)))
           `((c4-active-layers        . ,(c4-rewriter-stack-active-layers (epistemic-chat-driver-c4-stack d)))
             (certified-super32       . ,(epistemic-chat-certified-super32-stats d))
             (holographic-tap         . ,(epistemic-chat-holographic-tap-stats d))
             (holographic-moe-corouter . ,(epistemic-chat-holographic-moe-corouter-stats d))
             (logit-entropy-sensor    . ,(epistemic-chat-logit-entropy-sensor-stats d)))))))

(.def (EpistemicChatCertifiedHolographic. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-certified-holographic-stack
  implementation-name: 'law-seven-eight-c4-three-plane-batched-certified-super32-tap-and-moe-corouter
  zero-ulp-exact?:     #t
  attach-certified!:   epistemic-chat-attach-certified-super32!
  detach-certified!:   epistemic-chat-detach-certified-super32!
  set-certificate!:    epistemic-chat-set-certified-certificate!
  set-org-anchors!:    epistemic-chat-set-certified-org-anchors!
  certified-stats:     epistemic-chat-certified-super32-stats
  attach-tap!:         epistemic-chat-attach-holographic-tap!
  detach-tap!:         epistemic-chat-detach-holographic-tap!
  read-tap-coords!:    epistemic-chat-read-holographic-tap-coords!
  tap-stats:           epistemic-chat-holographic-tap-stats
  attach-moe-corouter!:  epistemic-chat-attach-holographic-moe-corouter!
  sync-moe-coords!:      epistemic-chat-sync-holographic-moe-coords!
  clear-slc-ring!:       epistemic-chat-clear-holographic-slc-ring!
  set-slc-ring-enabled!: epistemic-chat-set-holographic-slc-ring-enabled!
  apply-entropy-wave!:   epistemic-chat-apply-entropy-governor-wave!
  attach-entropy-sensor!: epistemic-chat-attach-logit-entropy-sensor!
  detach-entropy-sensor!: epistemic-chat-detach-logit-entropy-sensor!
  poll-live-entropy!:     epistemic-chat-poll-entropy!
  poll-dual-sensor!:      epistemic-chat-poll-dual-sensor-entropy!
  entropy-sensor-stats:   epistemic-chat-logit-entropy-sensor-stats
  attach-auto-entropy!:   epistemic-chat-attach-autonomous-entropy-loop!
  detach-auto-entropy!:   epistemic-chat-detach-autonomous-entropy-loop!
  detach-moe-corouter!:  epistemic-chat-detach-holographic-moe-corouter!
  moe-corouter-stats:  epistemic-chat-holographic-moe-corouter-stats
  attach-ics!:         epistemic-chat-ics-attach-certified-holographic!
  detach-ics!:         epistemic-chat-ics-detach-certified-holographic!
  ics-stats:           epistemic-chat-ics-certified-holographic-stats)
