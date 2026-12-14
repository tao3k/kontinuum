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
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/decode/certified-super32-driver
        :tao3k/kontinuum/runtime/decode/holographic-router-tap
        :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export
  epistemic-chat-certified-super32-bank
  epistemic-chat-holographic-tap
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

;; Attach (or reconfigure) Law 7 continuous-certificate `CertifiedSuper32AttentionBank.`
;; (`B = 1..16`, `is_tree in {0, 1, 2}`) onto `drv`'s `C4RewriterStack.`.
;; Returns the active `certified-super32-bank`, or `#f` if the model has zero Global FP16 layers.
(def (epistemic-chat-attach-certified-super32!
       (drv : epistemic-chat-driver)
       certificate:  (cert ZeroUlpExactCert.)
       sink-blocks:  (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-metal-driver-prog d.jdrv))
           (tenc (jacobi-metal-driver-tenc d.jdrv))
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
          (c4-rewriter-stack-set-certified-super32! d.c4-stack tenc b)
          b)))))

;; Dynamically switch the continuous `InformationCertificate.` on `drv`'s attached bank
;; and re-sync `C4RewriterStack.` so compiled tapes adopt the new certificate cleanly.
(def (epistemic-chat-set-certified-certificate!
       (drv : epistemic-chat-driver)
       cert) => :boolean
  (let ((b (epistemic-chat-certified-super32-bank drv)))
    (if (not b)
      #f
      (using (d drv :- epistemic-chat-driver)
        (certified-super32-bank-set-certificate! (:- b certified-super32-bank) cert)
        (c4-rewriter-stack-sync! d.c4-stack (jacobi-metal-driver-tenc d.jdrv))
        #t))))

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
          (tenc (jacobi-metal-driver-tenc d.jdrv)))
      (when (certified-super32-bank? b)
        (c4-rewriter-stack-set-certified-super32! d.c4-stack tenc #f)
        (certified-super32-bank-free! (:- b certified-super32-bank)))))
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
    (let* ((prog (jacobi-metal-driver-prog d.jdrv))
           (tenc (jacobi-metal-driver-tenc d.jdrv))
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
          (tenc (jacobi-metal-driver-tenc d.jdrv)))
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
        (values bank tap)))))

(def (epistemic-chat-ics-detach-certified-holographic! (bridge : epistemic-chat-ics-bridge)) => :void
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (when (epistemic-chat-driver? drv)
      (let ((d (:- drv epistemic-chat-driver)))
        (epistemic-chat-detach-holographic-tap! d)
        (epistemic-chat-detach-certified-super32! d))))
  (void))

(def (epistemic-chat-ics-certified-holographic-stats (bridge : epistemic-chat-ics-bridge))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (let ((d (:- drv epistemic-chat-driver)))
           `((c4-active-layers  . ,(c4-rewriter-stack-active-layers (epistemic-chat-driver-c4-stack d)))
             (certified-super32 . ,(epistemic-chat-certified-super32-stats d))
             (holographic-tap   . ,(epistemic-chat-holographic-tap-stats d)))))))

(.def (EpistemicChatCertifiedHolographic. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-certified-holographic-stack
  implementation-name: 'law-seven-eight-c4-three-plane-batched-certified-super32-and-tap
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
  attach-ics!:         epistemic-chat-ics-attach-certified-holographic!
  detach-ics!:         epistemic-chat-ics-detach-certified-holographic!
  ics-stats:           epistemic-chat-ics-certified-holographic-stats)
