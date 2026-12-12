;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Tail-Resumptive Effect Classification, SRFI-226 Capture
;;; Accounting, Wavefront Dispatch Mode Validation & Cross-Island Route
;;; Convergence Policy (`ADR-0129`, `REQ-TAIL-1..5`).
;;;
;;; Strictly ZERO server imports, ZERO C/Metal/CUDA edits, pure exact-integer
;;; arithmetic matching `TailResumptiveWaveConvergenceSafety.lean`,
;;; `tail_resumptive_wave_convergence.qnt`, and
;;; `tail-resumptive-wave-convergence.sysml`.

(import :tao3k/kontinuum/runtime/residency/serving-manifest-proto)

(export +microkernel-tail-effect-tags+
        +microkernel-suspend-effect-tags+
        +microkernel-fork-effect-tags+
        +valid-wavefront-dispatch-modes+
        +island-one-manifest-count+
        +island-two-manifest-count+
        +island-three-manifest-count+
        +total-manifest-count+
        +island-three-exact-post-count+
        +island-three-exact-get-count+
        +head-bank-core-loc-ceiling+
        classify-microkernel-effect-tag
        effect-tag-tail-resumptive?
        valid-wavefront-dispatch-mode?
        validate-wavefront-dispatch-mode
        count-legacy-sync-srfi-captures
        count-optimized-sync-srfi-captures
        count-legacy-async-start-captures
        count-optimized-async-start-captures
        count-legacy-async-resume-captures
        count-optimized-async-resume-captures
        wavefront-winner-equiv?
        summarize-wave-capture-reduction)

;; The 5 strictly tail-resumptive microkernel effects promoted to Koka-style
;; zero-capture `tail-effect-handler` (`ADR-0129`, `REQ-TAIL-1`).
(def +microkernel-tail-effect-tags+
  '(emmu/mount-cartridge
    emmu/lookahead-predict-experts
    emmu/lookahead-prefetch-dispatch
    emmu/graft-latent-capsule
    emmu/narrow-vocab-subspace))

;; The sole single-shot cross-thread suspension effect (`ADR-0122` / `ADR-0125`).
(def +microkernel-suspend-effect-tags+
  '(emmu/trap-syscall-suspend))

;; The speculative branch-forking effect (`'multishot` COW `fork-effect-k!`
;; default vs opt-in zero-capture pure-branch `'tail-direct`).
(def +microkernel-fork-effect-tags+
  '(emmu/fork-wavefront-branches))

(def +valid-wavefront-dispatch-modes+
  '(multishot tail-direct))

;; Exact 3-island route manifest cardinalities derived from L1 `json-proto`
;; POO prototypes (`runtime/residency/manifests/*.json`, `ADR-0137`).
(def +island-one-manifest-count+     (proto-island-manifest-count "microkernel"))
(def +island-two-manifest-count+     (proto-island-manifest-count "emmu"))
(def +island-three-manifest-count+   (proto-island-manifest-count "idwr"))
(def +total-manifest-count+          (proto-total-manifest-count))
(def +island-three-exact-post-count+ (length (proto-island-three-prefix-post-routes)))
(def +island-three-exact-get-count+  (length (proto-island-three-prefix-get-routes)))
(def +head-bank-core-loc-ceiling+    (proto-governance-ref 'head-bank-core-loc-ceiling))

(def (classify-microkernel-effect-tag tag (wf-mode 'multishot))
  (cond
   ((memq tag +microkernel-tail-effect-tags+) 'tail)
   ((memq tag +microkernel-suspend-effect-tags+) 'suspend)
   ((memq tag +microkernel-fork-effect-tags+)
    (if (eq? wf-mode 'tail-direct) 'tail 'multishot))
   (else 'unknown)))

(def (effect-tag-tail-resumptive? tag (wf-mode 'multishot))
  (eq? (classify-microkernel-effect-tag tag wf-mode) 'tail))

(def (valid-wavefront-dispatch-mode? mode)
  (and (symbol? mode)
       (and (memq mode +valid-wavefront-dispatch-modes+) #t)))

(def (validate-wavefront-dispatch-mode mode)
  (if (valid-wavefront-dispatch-mode? mode)
    (values #t 200 mode)
    (values #f 400 "invalid-wavefront-dispatch-mode")))

(def (%bool->int b)
  (if b 1 0))

;; Legacy synchronous `execute-epistemic-microkernel-wave!` SRFI-226 captures:
;;   mount (1) + predict (1) + dispatch (0|1) + graft (1) + narrow (1)
;;   + fork (1 capture + width resumes when width >= 1).
(def (count-legacy-sync-srfi-captures spec-admitted? (width : :integer))
  (let ((w (if (> width 0) width 0)))
    (+ 4 (%bool->int spec-admitted?) (if (> w 0) (+ 1 w) 0))))

;; Optimized synchronous SRFI-226 captures after `REQ-TAIL-1` & `REQ-TAIL-2`:
;;   - `'multishot`: 0 for all 5 tail effects + (1 + width) for real `fork-effect-k!`
;;   - `'tail-direct`: literally 0 SRFI-226 captures AND 0 prompt installs!
(def (count-optimized-sync-srfi-captures spec-admitted? (width : :integer) wf-mode)
  (let ((w (if (> width 0) width 0)))
    (if (eq? wf-mode 'tail-direct)
      0
      (if (> w 0) (+ 1 w) 0))))

;; Legacy async Phase A (`start-resumable-microkernel-wave!`) captures:
;;   mount (1) + predict (1) + dispatch (0|1) + trap-suspend (1).
(def (count-legacy-async-start-captures spec-admitted?)
  (+ 3 (%bool->int spec-admitted?)))

;; Optimized async Phase A captures: ONLY `trap-suspend` (1 capture).
(def (count-optimized-async-start-captures spec-admitted?)
  1)

;; Legacy async Phase B (`resume-microkernel-wave!`) captures/reinstatements:
;;   trap-resume (1) + narrow (1) + fork (1 capture + width resumes).
(def (count-legacy-async-resume-captures (width : :integer))
  (let ((w (if (> width 0) width 0)))
    (+ 2 (if (> w 0) (+ 1 w) 0))))

;; Optimized async Phase B captures/reinstatements:
;;   - `'multishot`: trap-resume (1) + fork (1 + width) (saves narrow capture)
;;   - `'tail-direct`: ONLY trap-resume (1)!
(def (count-optimized-async-resume-captures (width : :integer) wf-mode)
  (let ((w (if (> width 0) width 0)))
    (if (eq? wf-mode 'tail-direct)
      1
      (+ 1 (if (> w 0) (+ 1 w) 0)))))

;; Observational equivalence predicate comparing `'multishot` and `'tail-direct`
;; wavefront election receipts (status, ok, survivor/pruned counts, winner token & score).
(def (wavefront-winner-equiv? rec-a rec-b)
  (and (hash-table? rec-a)
       (hash-table? rec-b)
       (equal? (hash-get rec-a "ok") (hash-get rec-b "ok"))
       (equal? (hash-get rec-a "status") (hash-get rec-b "status"))
       (equal? (hash-get rec-a "pruned_count") (hash-get rec-b "pruned_count"))
       (let ((wa (hash-get rec-a "winner"))
             (wb (hash-get rec-b "winner")))
         (cond
          ((and (not wa) (not wb)) #t)
          ((and (hash-table? wa) (hash-table? wb))
           (and (equal? (hash-get wa "token_id") (hash-get wb "token_id"))
                (equal? (hash-get wa "score") (hash-get wb "score"))
                (equal? (hash-get wa "branch_index") (hash-get wb "branch_index"))
                (equal? (hash-get rec-a "survivor_count") (hash-get rec-b "survivor_count"))))
          (else #f)))))

(def (summarize-wave-capture-reduction spec-admitted? (width : :integer) wf-mode)
  (let* ((ls  (count-legacy-sync-srfi-captures spec-admitted? width))
         (os  (count-optimized-sync-srfi-captures spec-admitted? width wf-mode))
         (las (count-legacy-async-start-captures spec-admitted?))
         (oas (count-optimized-async-start-captures spec-admitted?))
         (lar (count-legacy-async-resume-captures width))
         (oar (count-optimized-async-resume-captures width wf-mode)))
    (hash ("wavefront_dispatch" (if (symbol? wf-mode) (symbol->string wf-mode) "unknown"))
          ("sync_legacy_ops" ls)
          ("sync_optimized_ops" os)
          ("sync_saved_ops" (- ls os))
          ("async_start_legacy_ops" las)
          ("async_start_optimized_ops" oas)
          ("async_start_saved_ops" (- las oas))
          ("async_resume_legacy_ops" lar)
          ("async_resume_optimized_ops" oar)
          ("async_resume_saved_ops" (- lar oar))
          ("async_total_legacy_ops" (+ las lar))
          ("async_total_optimized_ops" (+ oas oar))
          ("async_total_saved_ops" (- (+ las lar) (+ oas oar))))))
