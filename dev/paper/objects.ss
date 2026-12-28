;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Four-Plane Verifier and Reproducible Paper Report Synthesizer (`dev/paper/objects.ss`).

(import (only-in :clan/poo/object .@)
        (only-in :std/misc/process run-process)
        (only-in :std/string/misc string-trim)
        (only-in :std/list/list find)
        (only-in "./types.ss" DefaultEdvmPaperCrucibleConfig.)
        (only-in "./crucible-hook.ss"
                 invoke-paper-crucible-runner
                 invoke-paper-ablation-runner)
        (only-in "./studies.ss" ideas))

(export
  ideas
  default-crucible-config
  lookup-idea
  run-crucible
  run-all-crucibles
  run-shannon-ablation
  verify-idea
  paper-report)

(def default-crucible-config
  DefaultEdvmPaperCrucibleConfig.)

(def (lookup-idea id)
  (or (find (lambda (idea) (eq? id (.@ idea id))) ideas)
      (error "Unknown research idea" id)))

(def (verify-reference id ref)
  (def path (.@ ref path))
  (unless (file-exists? path)
    (error "Missing research reference" id path))
  (def source (call-with-input-file path (lambda (p) (read-line p #f))))
  (def lines (if (string? source) (map string-trim (string-split source #\newline)) []))
  (for-each
    (lambda (decl)
      (unless (ormap (lambda (line)
                       (or (equal? line decl)
                           (ormap (lambda (end)
                                    (string-prefix? (string-append decl end) line))
                                  [" " "\t" ":" "(" "{"])))
                     lines)
        (error "Missing research declaration" id path decl)))
    (.@ ref declarations)))

(def (verify-ref-or-list id ref)
  (if (list? ref)
    (for-each (lambda (r) (verify-reference id r)) ref)
    (verify-reference id ref)))

(def (run-crucible (id : :symbol))
  (lookup-idea id)
  (invoke-paper-crucible-runner id default-crucible-config))

(def (run-all-crucibles)
  (map (lambda (item) (run-crucible (.@ item id))) ideas))

(def (run-shannon-ablation)
  (invoke-paper-ablation-runner default-crucible-config))

(def (verify-empirical-receipt! id rcpt markers)
  (unless (.@ rcpt zero-ulp-parity?)
    (error "Empirical crucible failed 0-ULP parity obligation" id (.@ rcpt summary)))
  (unless (.@ rcpt strict-dominance?)
    (error "Empirical crucible failed strict dominance obligation" id (.@ rcpt summary)))
  (unless (= (.@ rcpt zero-counter-violations) 0)
    (error "Empirical crucible observed non-zero counterexample invariant"
           id (.@ rcpt zero-counter-violations) (.@ rcpt summary)))
  (unless (<= (.@ rcpt conformal-risk-mnats) (.@ rcpt tau-cert-mnats))
    (error "Empirical crucible breached conformal risk ceiling"
           id (.@ rcpt conformal-risk-mnats) (.@ rcpt tau-cert-mnats)))
  (unless (= (.@ rcpt proof-cert-mask) (.@ rcpt required-cert-mask))
    (error "Empirical crucible failed LeanPoo.FFI obligation closure"
           id (.@ rcpt proof-cert-mask) (.@ rcpt required-cert-mask)))
  (let ((summary (.@ rcpt summary)))
    (for-each
      (lambda (marker)
        (unless (string-contains summary marker)
          (error "Empirical crucible receipt missing registered evidence marker"
                 id marker summary)))
      markers)))

(def (execute-check! id check)
  (let ((kind (.@ check kind)))
    (cond
      ((eq? kind 'process)
       (let* ((argv   (.@ check argv))
              (output (run-process argv)))
         (for-each
           (lambda (marker)
             (unless (string-contains output marker)
               (error "Research check did not exercise the registered evidence"
                      id argv marker output)))
           (.@ check markers))))
      ((eq? kind 'empirical-crucible)
       (let ((rcpt (run-crucible (.@ check study-id))))
         (verify-empirical-receipt! id rcpt (.@ check markers))))
      (else
       (error "Unsupported research check kind" id kind)))))

(def (verify-idea id)
  (def item (lookup-idea id))
  (unless (file-exists? (.@ item monograph))
    (error "Missing paper monograph" id (.@ item monograph)))
  (for-each (lambda (ref) (verify-ref-or-list id ref))
            [(.@ item sysml) (.@ item lean) (.@ item quint) (.@ item cbmc)])
  (let loop ((stages (.@ item milestones))
             (allowed '(modeled formally-verified implemented))
             (status 'proposed))
    (if (null? stages)
      status
      (let ((step (car stages)))
        (unless (and (pair? allowed) (eq? (.@ step stage) (car allowed)))
          (error "Research milestone out of order" id (.@ step stage) status))
        (when (or (null? (.@ step artifacts)) (null? (.@ step checks)))
          (error "Research milestone requires sources and a check" id (.@ step stage)))
        (for-each
          (lambda (path)
            (unless (file-exists? path)
              (error "Missing research artifact" id path)))
          (.@ step artifacts))
        (for-each (lambda (check) (execute-check! id check)) (.@ step checks))
        (loop (cdr stages) (cdr allowed) (.@ step stage))))))

(def (show-reference out label ref)
  (display "\n  " out) (display label out) (display "  " out)
  (display (.@ ref path) out) (display "  " out) (write (.@ ref declarations) out))

(def (show-ref-or-list out label ref)
  (if (list? ref)
    (for-each (lambda (r) (show-reference out label r)) ref)
    (show-reference out label ref)))

(def (show-receipt out rcpt)
  (display "  Empirical receipt  " out)
  (display (.@ rcpt primary-metric-label) out)
  (display "=" out)
  (display (.@ rcpt primary-metric-value) out)
  (display " | zero-ulp=" out) (write (.@ rcpt zero-ulp-parity?) out)
  (display " | zero-counter-violations=" out) (display (.@ rcpt zero-counter-violations) out)
  (display " | risk=" out) (display (.@ rcpt conformal-risk-mnats) out)
  (display "/" out) (display (.@ rcpt tau-cert-mnats) out) (display " mnats" out)
  (display " | cert-mask=" out) (display (.@ rcpt proof-cert-mask) out)
  (display "\n  Summary  " out) (display (.@ rcpt summary) out) (newline out))

(def (show-study out item)
  (display (.@ item id) out) (display " | " out) (display (.@ item title) out)
  (display "\n  Registered stages  " out)
  (write (cons 'proposed (map (lambda (s) (.@ s stage)) (.@ item milestones))) out)
  (display "\n  Monograph  " out) (display (.@ item monograph) out)
  (display "\n  Source  " out) (display (.@ item source) out)
  (display "\n  Claim   " out) (display (.@ item claim) out)
  (show-ref-or-list out "SysML" (.@ item sysml))
  (show-ref-or-list out "Lean " (.@ item lean))
  (show-ref-or-list out "Quint" (.@ item quint))
  (show-ref-or-list out "CBMC " (.@ item cbmc))
  (display "\n  Evidence scope  " out) (display (.@ item coverage) out)
  (display "\n  Next  " out) (display (.@ item next) out) (newline out))

(def (show-shannon-ablation out ab)
  (display "Beyond-Transformer EDVM Cumulative Shannon Rate-Distortion & Source-Channel Ablation" out)
  (display "\n  Strict Pareto chain  " out) (write (.@ ab strict-pareto-chain?) out)
  (display " | Degenerate Roofline subsumed  " out) (write (.@ ab roofline-subsumed-all-3?) out)
  (display " | Dynamic envelope 1/4 recert  " out) (write (.@ ab envelope-selective-recert-ok?) out)
  (display " | Peak G_Shannon=" out) (display (.@ ab peak-shannon-coding-gain) out)
  (display "\n  Live Neural CFMS 0-ULP  " out) (write (.@ ab live-neural-cfms-0ulp?) out)
  (display " (G_CFMS=" out) (display (.@ ab live-cfms-shannon-gain) out) (display ")" out)
  (display " | Live Split-Merkle EMUU-KV 0-ULP  " out) (write (.@ ab live-split-merkle-0ulp?) out)
  (display " (G_Wire=" out) (display (.@ ab live-split-merkle-wire-gain) out) (display ")" out)
  (display "\n  Live Two-Sided Neural Spacetime  " out) (write (.@ ab live-two-sided-spacetime-ok?) out)
  (display " | Tri-Arch Byzantine Cartridge L0  " out) (write (.@ ab live-heterogeneous-cartridge?) out)
  (display "\n  Live Conformal Elastic Spacetime  " out) (write (.@ ab live-conformal-spacetime-ok?) out)
  (display " (G_Engine=" out) (display (.@ ab live-conformal-engine-gain) out) (display ")" out)
  (display " | Live Actor N:M Epistemic Mesh 0-ULP  " out) (write (.@ ab live-actor-nm-mesh-0ulp?) out)
  (display " (G_Canonical=" out) (display (.@ ab live-actor-canonical-gain) out) (display ")" out)
  (display "\n  Live Runtime.Jepa Quotient 0-ULP  " out) (write (.@ ab live-jepa-neural-quotient-0ulp?) out)
  (display " (G_Layer=" out) (display (.@ ab live-jepa-quotient-layer-gain) out) (display ")" out)
  (display " | Multi-Horizon CEM  " out) (write (.@ ab live-jepa-multi-horizon-ok?) out)
  (display " (G_CEM=" out) (display (.@ ab live-jepa-cem-dram-gain) out) (display ")" out)
  (display " | CFMS-JEPA Batch  " out) (write (.@ ab live-jepa-cfms-quotient-ok?) out)
  (display "\n  Live Full-Duplex Epistemic Director  " out) (write (.@ ab live-duplex-director-ok?) out)
  (display " (G_Director=" out) (display (.@ ab live-duplex-director-gain) out) (display ")" out)
  (display " | Self-Accelerating 0-Wave Session  " out) (write (.@ ab live-self-accelerating-ok?) out)
  (display " (G_SelfAccel=" out) (display (.@ ab live-self-accelerating-gain) out) (display ")" out)
  (display "\n  Live Concurrent Async EoRA & Federation  " out) (write (.@ ab live-federated-refinement-ok?) out)
  (display " (EoRA_MSE_Drop%=" out) (display (.@ ab live-eora-mse-reduction-pct) out) (display ")" out)
  (display " | H-JEPA Cone-Plastic World  " out) (write (.@ ab live-hjepa-plastic-world-ok?) out)
  (display " (G_HJEPA=" out) (display (.@ ab live-hjepa-hierarchy-gain) out) (display ")" out)
  (display " | Actor JEPA Mesh 0-ULP  " out) (write (.@ ab live-jepa-actor-mesh-0ulp?) out)
  (display " (G_JMesh=" out) (display (.@ ab live-jepa-actor-layer-gain) out) (display ")" out)
  (display "\n  Live JEPA Speculative Cascade  " out) (write (.@ ab live-jepa-spec-cascade-ok?) out)
  (display " (G_JSpec=" out) (display (.@ ab live-jepa-spec-verify-gain) out) (display ")" out)
  (display " | Heterogeneous 0-Wave Crystal Fed  " out) (write (.@ ab live-jepa-crystal-federation-ok?) out)
  (display "\n  Live Zero-Copy Speculative Tree 0-ULP  " out) (write (.@ ab live-speculative-tree-0ulp?) out)
  (display " (G_SpecTree=" out) (display (.@ ab live-speculative-tree-gain) out) (display ")" out)
  (display " | WEAVE & Endogenous Router  " out) (write (.@ ab live-weave-router-ok?) out)
  (display " (G_Weave=" out) (display (.@ ab live-weave-router-gain) out) (display ")" out)
  (display "\n  Live Online JEPA Epistemic Plasticity  " out) (write (.@ ab live-online-jepa-plasticity-ok?) out)
  (display " (OOD_MSE_Drop%=" out) (display (.@ ab live-online-jepa-mse-drop-pct) out) (display ")" out)
  (display "\n  Live JEPA Causal-Monoid Rollout  " out) (write (.@ ab live-jepa-causal-rollout-ok?) out)
  (display " (G_JCausal=" out) (display (.@ ab live-jepa-causal-rollout-gain) out) (display ")" out)
  (display " | Dual Pyramidal AGM DRed Memory  " out) (write (.@ ab live-jepa-pyramidal-dred-ok?) out)
  (display "\n  Live Closed-Loop Spec Plasticity 0-ULP  " out) (write (.@ ab live-closed-loop-spec-0ulp?) out)
  (display " (G_CLSpec=" out) (display (.@ ab live-closed-loop-spec-gain) out)
  (display ", MSE_Drop%=" out) (display (.@ ab live-closed-loop-mse-drop-pct) out) (display ")" out)
  (display " | WEAVE JEPA DRed-Epoch Router  " out) (write (.@ ab live-weave-jepa-epoch-router-ok?) out)
  (display " (G_WeaveJepa=" out) (display (.@ ab live-weave-jepa-epoch-gain) out) (display ")" out)
  (display " | Atomic 4-Store DRed  " out) (write (.@ ab live-atomic-dred-4store-ok?) out)
  (display "\n  Live Router-Kernel 256B Superwave  " out) (write (.@ ab live-router-kernel-superwave-ok?) out)
  (display " (G_Superwave=" out) (display (.@ ab live-router-kernel-superwave-gain) out) (display ")" out)
  (display " | WEAVE-Server Closed-Loop Gateway  " out) (write (.@ ab live-weave-epistemic-gateway-ok?) out)
  (display " (G_GatewayL0=" out) (display (.@ ab live-weave-gateway-l0-gain) out) (display ")" out)
  (display "\n  Live Hoisted-Batch SMP Spec Tree 0-ULP  " out) (write (.@ ab live-hoisted-batch-smp-tree-ok?) out)
  (display " (G_HoistTree=" out) (display (.@ ab live-hoisted-batch-tree-gain) out) (display ")" out)
  (display "\n  Cumulative Shannon Ablation Ladder:" out)
  (for-each
    (lambda (r)
      (display "\n    - " out) (display (.@ r tier-id) out)
      (display " | dram=" out) (display (.@ r physical-dram-bytes) out) (display "B" out)
      (display " | G_Shannon=" out) (display (.@ r shannon-coding-gain) out)
      (display " | wait=" out) (display (.@ r tail-wait-us) out) (display "us" out)
      (display " | energy=" out) (display (.@ r energy-uj) out) (display "uJ" out)
      (display " | risk=" out) (display (.@ r conformal-risk-mnats) out) (display "mnats" out)
      (display " | codecs=" out) (display (.@ r federation-codecs) out))
    (.@ ab ablation-rows))
  (display "\n  Tri-Substrate Physical Shannon Channels (vs G_Shannon=1 Degenerate Roofline):" out)
  (for-each
    (lambda (c)
      (display "\n    - " out) (display (.@ c substrate-id) out)
      (display " (" out) (display (.@ c interconnect-driver) out) (display ")" out)
      (display " | cost=" out) (display (.@ c shannon-channel-cost) out)
      (display "<" out) (display (.@ c degenerate-roofline-cost) out)
      (display " | narrow=" out) (display (.@ c narrow-wave-path) out)
      (display " | wide=" out) (display (.@ c wide-wave-path) out)
      (display " | pingpong-0hbm=" out) (write (.@ c pingpong-zero-hbm?) out))
    (.@ ab silicon-channel-rows))
  (display "\n  Summary  " out) (display (.@ ab summary) out) (newline out))

(def (paper-report selection)
  (call-with-output-string
    (lambda (out)
      (cond
        ((equal? selection "")
         (for-each (lambda (item) (show-study out item)) ideas))
        ((equal? selection "--empirical")
         (for-each
           (lambda (rcpt)
             (display (.@ rcpt id) out) (newline out)
             (show-receipt out rcpt))
           (run-all-crucibles)))
        ((equal? selection "--shannon-ablation")
         (show-shannon-ablation out (run-shannon-ablation)))
        (else
         (let* ((key    (string->symbol selection))
                (status (verify-idea key))
                (rcpt   (run-crucible key)))
           (display selection out) (display " " out) (display status out) (newline out)
           (show-study out (lookup-idea key))
           (show-receipt out rcpt)))))))
