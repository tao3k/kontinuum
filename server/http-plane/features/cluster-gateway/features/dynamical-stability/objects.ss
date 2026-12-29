;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: DynamicalStability (`ADS-1..ADS-9`)
;;; Thin server-plane composition binding `Runtime.DynamicalStability` into
;;; `Server.IdwrMesh` (`mesh-gateway`, `plas-stream-decode`, `worker-process`).
;;; Zero duplicated algorithms; zero `std/` domain leakage.

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/types
                 make-stability-step-evidence
                 stability-wave-receipt-regime
                 stability-wave-receipt-closure-trailer)
        :tao3k/kontinuum/reasoning/causal-stability/features/budget-envelope/objects
        :tao3k/kontinuum/reasoning/causal-stability/features/novelty-conservation/objects
        :tao3k/kontinuum/reasoning/causal-stability/features/speculative-loop-veto/objects
        :tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/objects)

(export dynamical-stability-apply-wave-and-stream!
        FeatureExports
        EnableFeature)

(def (dynamical-stability-apply-wave-and-stream!
       br tok-ids-s32 pieces stream-cb record-chunks!
       open-delim-stack: (open-delims '())
       legal-close?:     (legal-close? #f)
       eos-shortlisted?: (eos-shortlisted? #f)
       info-exhausted?:  (info-exhausted? #f))
  (if (not (stability-wavefront-bridge? br))
    (begin
      (when (and stream-cb (pair? pieces))
        (let lp ((ps pieces) (k 0))
          (when (pair? ps)
            (stream-cb (car ps) k)
            (lp (cdr ps) (fx+ k 1))))
        (when (procedure? record-chunks!) (record-chunks! (length pieces))))
      (values pieces 'disabled))
    (let* ((n-toks (if (s32vector? tok-ids-s32) (s32vector-length tok-ids-s32) 0))
           (per?   (and (fx>= n-toks 2) (detect-periodic-token-tail? tok-ids-s32 n-toks 8 2)))
           (st0    (stability-bridge-stats br))
           (eg0    (let ((p (assq 'committed-egress st0))) (if p (cdr p) 0)))
           (ev     (make-stability-step-evidence
                     legal-close?
                     eos-shortlisted?
                     (or per? info-exhausted?)
                     per?
                     (not per?)
                     (if per? 2 0)
                     eg0
                     #t))
           (rcpt   (stability-bridge-step-wave!
                     br ev
                     d-obs: (if per? 0 64)
                     open-delim-stack: open-delims
                     periodic-draft-span?: per?
                     raw-draft-len: (fxmax 0 (fx- n-toks 1))))
           (reg    (stability-wave-receipt-regime rcpt))
           (trl    (stability-wave-receipt-closure-trailer rcpt))
           (kept   (if (and per? (pair? pieces) (fx> (length pieces) 1))
                     (let ((half (fxmax 1 (quotient (length pieces) 2))))
                       (let take-lp ((xs pieces) (k half) (acc '()))
                         (if (or (fx<= k 0) (null? xs))
                           (reverse acc)
                           (take-lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
                     pieces))
           (final-pcs (if (and (string? trl) (fx> (string-length trl) 0))
                        (append kept (list trl))
                        kept))
           (n-final   (length final-pcs))
           (st1       (stability-bridge-stats br))
           (cur1      (let ((p (assq 'cursor-pos st1))) (if p (cdr p) 0)))
           (delta     (fx- (fx+ eg0 n-final) cur1)))
      (when (fx> delta 0)
        (stability-bridge-commit-partial-wave! br delta delta))
      (when (and stream-cb (pair? final-pcs))
        (let lp ((ps final-pcs) (k 0) (eg eg0))
          (when (pair? ps)
            (stream-cb (car ps) k)
            (let ((next-eg (fx+ eg 1)))
              (stability-bridge-advance-egress! br next-eg)
              (lp (cdr ps) (fx+ k 1) next-eg))))
        (when (procedure? record-chunks!) (record-chunks! (length final-pcs))))
      (values final-pcs reg))))

(def FeatureExports
  (.o (feature := 'dynamical-stability)
      (owner-module := 'idwr-mesh)
      (requirement-id := "ADS-1..9")
      (summary := "Opt-in phase-space dynamical stability, causal SSE egress frontier, anti-loop speculative veto, and open-world N-stratum novelty conservation for IDWR Mesh serving")
      (budget-prototype := DynamicStabilityBudget.)
      (wavefront-stability := WavefrontBridgeExports)
      (novelty-policy := StratifiedNoveltyPolicy.)
      (anti-loop-drafter := AntiLoopSuffixDrafter.)
      (create-bridge := create-stability-wavefront-bridge)
      (sync-config-desc! := stability-bridge-sync-config-desc!)
      (advance-egress! := stability-bridge-advance-egress!)
      (step-wave! := stability-bridge-step-wave!)
      (apply-wave-and-stream! := dynamical-stability-apply-wave-and-stream!)
      (detect-periodic-tail? := detect-periodic-token-tail?)
      (stats := stability-bridge-stats)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (dynamical-stability := FeatureExports)))
