;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Parameterized POO Policy for:
;;;   - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Compaction &
;;;                  Governor Schedule Synthesis
;;;   - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
;;;                  Non-Spine Router-Mass & Disjoint Compact-Bucket Energy Layout
;;;
;;; Strictly platform-agnostic & open-cardinality semantic naming:
;;;   - Completely decoupled from low-level native bindings and serving layers.
;;;   - Extensible POO prototype slots without closed-cardinality labels.

(import :clan/poo/object)

(export ConvergenceNoveltyPyramidPolicy.
        SharedGateWarmupCompactPolicy.
        plan-conv-novelty-pyramid-schedule
        evaluate-shared-gate-warmup-policy
        resolve-compact-bucket-energy-slot)

(def (ceil-div num den)
  (quotient (+ num (- den 1)) den))

(def (round-up-capped val quantum cap)
  (let* ((q (if (<= quantum 0) 1 quantum))
         (rem (remainder val q))
         (up (if (= rem 0) val (+ val (- q rem)))))
    (if (> up cap) cap up)))

(.def ConvergenceNoveltyPyramidPolicy.
  bps-scale: 10000
  min-retention-floor-bps: 2500
  max-layers: 64
  max-batch: 65536
  max-warmup-layers: 8
  default-align-quantum: 256
  .cfg-valid?:
    (lambda (pol batch-tokens layer-count warmup-layers target-retention-bps
                 sink-tokens local-tail-tokens spine-pinned align-quantum audit-exact?)
      (and (>= batch-tokens 1) (<= batch-tokens (.@ pol max-batch))
           (>= layer-count 1) (<= layer-count (.@ pol max-layers))
           (>= warmup-layers 1) (<= warmup-layers (.@ pol max-warmup-layers))
           (<= warmup-layers layer-count)
           (>= target-retention-bps (.@ pol min-retention-floor-bps))
           (<= target-retention-bps (.@ pol bps-scale))
           (>= sink-tokens 0) (>= local-tail-tokens 0) (>= spine-pinned 0)
           (<= (+ sink-tokens local-tail-tokens spine-pinned) batch-tokens)
           (>= align-quantum 1) (<= align-quantum 1024)
           (boolean? audit-exact?)))
  .synthesize-schedule:
    (lambda (pol batch-tokens layer-count warmup-layers target-retention-bps
                 sink-tokens local-tail-tokens spine-pinned align-quantum
                 prunable-mask audit-exact?)
      (unless (.call ConvergenceNoveltyPyramidPolicy. .cfg-valid? pol
                     batch-tokens layer-count warmup-layers target-retention-bps
                     sink-tokens local-tail-tokens spine-pinned align-quantum audit-exact?)
        (error "ConvergenceNoveltyPyramidPolicy: invalid pyramid schedule configuration"))
      (let* ((bps (.@ pol bps-scale))
             (pinned-floor (+ sink-tokens local-tail-tokens spine-pinned))
             (ratio-floor (ceil-div (* batch-tokens (.@ pol min-retention-floor-bps)) bps))
             (prot-floor (min batch-tokens (max pinned-floor ratio-floor))))
        (if (or audit-exact? (>= target-retention-bps bps) (<= layer-count warmup-layers))
          (.o layer-count: layer-count
              protected-floor: prot-floor
              terminal-tokens: batch-tokens
              compaction-steps: 0
              layer-tokens: (make-list layer-count batch-tokens))
          (let* ((raw-target (ceil-div (* batch-tokens target-retention-bps) bps))
                 (eff-target (min batch-tokens
                                  (max prot-floor
                                       (round-up-capped (max raw-target prot-floor)
                                                        align-quantum batch-tokens))))
                 (total-prunable
                   (let loop ((l warmup-layers) (acc 0))
                     (if (>= l layer-count)
                       acc
                       (loop (+ l 1)
                             (if (not (= 0 (bitwise-and (arithmetic-shift prunable-mask (- l)) 1))) (+ acc 1) acc))))))
            (if (or (= total-prunable 0) (>= eff-target batch-tokens))
              (.o layer-count: layer-count
                  protected-floor: prot-floor
                  terminal-tokens: batch-tokens
                  compaction-steps: 0
                  layer-tokens: (make-list layer-count batch-tokens))
              (let ((drop-total (- batch-tokens eff-target)))
                (let loop ((l 0) (seen 0) (prev batch-tokens) (steps 0) (acc '()))
                  (if (>= l layer-count)
                    (let ((toks (reverse acc)))
                      (.o layer-count: layer-count
                          protected-floor: prot-floor
                          terminal-tokens: prev
                          compaction-steps: steps
                          layer-tokens: toks))
                    (if (and (>= l warmup-layers)
                             (not (= 0 (bitwise-and (arithmetic-shift prunable-mask (- l)) 1))))
                      (let* ((seen1 (+ seen 1))
                             (drop-l (quotient (* drop-total seen1) total-prunable))
                             (raw (- batch-tokens drop-l))
                             (cand (min prev
                                        (max prot-floor
                                             (max eff-target
                                                  (round-up-capped raw align-quantum batch-tokens)))))
                             (steps1 (if (< cand prev) (+ steps 1) steps)))
                        (loop (+ l 1) seen1 cand steps1 (cons cand acc)))
                      (loop (+ l 1) seen prev steps (cons prev acc))))))))))))

(.def SharedGateWarmupCompactPolicy.
  bps-scale: 10000
  max-sh-gate-skip-tau-bps: 5000
  min-warmup-mass-bps: 8000
  b4-energy-base: 0
  b4-energy-cap: 1536
  b3-energy-base: 1536
  b3-energy-cap: 512
  b2-energy-base: 2048
  b2-energy-cap: 512
  total-energy-slots: 2560
  .cfg-valid?:
    (lambda (pol top-k sh-gate-tau-bps warmup-mass-bps warmup-k-floor
                 enable-compact-sparse? audit-exact?)
      (let ((min-wf (min 4 top-k)))
        (and (>= top-k 1) (<= top-k 16)
             (>= sh-gate-tau-bps 0) (<= sh-gate-tau-bps (.@ pol max-sh-gate-skip-tau-bps))
             (or (= warmup-mass-bps 0)
                 (and (>= warmup-mass-bps (.@ pol min-warmup-mass-bps))
                      (<= warmup-mass-bps (.@ pol bps-scale))))
             (if (and (> warmup-mass-bps 0) (< warmup-mass-bps (.@ pol bps-scale)))
               (and (>= warmup-k-floor min-wf) (<= warmup-k-floor top-k))
               (<= warmup-k-floor top-k))
             (boolean? enable-compact-sparse?)
             (boolean? audit-exact?))))
  .evaluate-token:
    (lambda (pol top-k sh-gate-tau-bps warmup-mass-bps warmup-k-floor
                 enable-compact-sparse? audit-exact?
                 is-spine? is-warmup? conv-bypassed? sh-gate-bps active-sh-enabled?)
      (unless (and (.call SharedGateWarmupCompactPolicy. .cfg-valid? pol
                          top-k sh-gate-tau-bps warmup-mass-bps warmup-k-floor
                          enable-compact-sparse? audit-exact?)
                   (>= sh-gate-bps 0) (<= sh-gate-bps (.@ pol bps-scale)))
        (error "SharedGateWarmupCompactPolicy: invalid configuration or gate telemetry"))
      (let* ((bps (.@ pol bps-scale))
             (skip-sh? (and (not audit-exact?) active-sh-enabled?
                            (not is-spine?) (not is-warmup?)
                            (or conv-bypassed?
                                (and (> sh-gate-tau-bps 0) (< sh-gate-bps sh-gate-tau-bps)))))
             (eff-mass (if (or audit-exact? is-spine? (not is-warmup?)
                               (= warmup-mass-bps 0) (>= warmup-mass-bps bps))
                         bps warmup-mass-bps))
             (eff-kflr (if (or audit-exact? is-spine? (not is-warmup?)
                               (= warmup-mass-bps 0) (>= warmup-mass-bps bps))
                         top-k warmup-k-floor)))
        (.o exec-shared?: (not skip-sh?)
            effective-mass-bps: eff-mass
            effective-k-floor: eff-kflr
            compact-bucket-blk-sparse?: (and (not audit-exact?) enable-compact-sparse?))))
  .energy-slot:
    (lambda (pol bucket-idx group-idx)
      (cond
        ((and (= bucket-idx 4) (>= group-idx 0) (< group-idx (.@ pol b4-energy-cap)))
         (+ (.@ pol b4-energy-base) group-idx))
        ((and (= bucket-idx 3) (>= group-idx 0) (< group-idx (.@ pol b3-energy-cap)))
         (+ (.@ pol b3-energy-base) group-idx))
        ((and (= bucket-idx 2) (>= group-idx 0) (< group-idx (.@ pol b2-energy-cap)))
         (+ (.@ pol b2-energy-base) group-idx))
        (else (error "SharedGateWarmupCompactPolicy: invalid bucket or group energy slot"
                     bucket-idx group-idx)))))

(def (plan-conv-novelty-pyramid-schedule (batch-tokens : :fixnum)
                                         (layer-count : :fixnum)
                                         (warmup-layers : :fixnum)
                                         (target-retention-bps : :fixnum)
                                         (sink-tokens : :fixnum)
                                         (local-tail-tokens : :fixnum)
                                         (spine-pinned : :fixnum)
                                         (align-quantum : :fixnum)
                                         (prunable-mask : :integer)
                                         (audit-exact? : :boolean))
  (.call ConvergenceNoveltyPyramidPolicy. .synthesize-schedule
         ConvergenceNoveltyPyramidPolicy.
         batch-tokens layer-count warmup-layers target-retention-bps
         sink-tokens local-tail-tokens spine-pinned align-quantum
         prunable-mask audit-exact?))

(def (evaluate-shared-gate-warmup-policy (top-k : :fixnum)
                                         (sh-gate-tau-bps : :fixnum)
                                         (warmup-mass-bps : :fixnum)
                                         (warmup-k-floor : :fixnum)
                                         (enable-compact-sparse? : :boolean)
                                         (audit-exact? : :boolean)
                                         (is-spine? : :boolean)
                                         (is-warmup? : :boolean)
                                         (conv-bypassed? : :boolean)
                                         (sh-gate-bps : :fixnum)
                                         (active-sh-enabled? : :boolean))
  (.call SharedGateWarmupCompactPolicy. .evaluate-token
         SharedGateWarmupCompactPolicy.
         top-k sh-gate-tau-bps warmup-mass-bps warmup-k-floor
         enable-compact-sparse? audit-exact?
         is-spine? is-warmup? conv-bypassed? sh-gate-bps active-sh-enabled?))

(def (resolve-compact-bucket-energy-slot (bucket-idx : :fixnum) (group-idx : :fixnum))
  (.call SharedGateWarmupCompactPolicy. .energy-slot
         SharedGateWarmupCompactPolicy. bucket-idx group-idx))
