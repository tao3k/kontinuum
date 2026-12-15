;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for Constitutional Law 16:
;;;   - `reasoning/temporal-causality/epistemic-bpat-unified-coordinator.ss`
;;; Strictly zero `runtime/*` or host I/O imports.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-context-drafter
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator)

(export epistemic-bpat-unified-coordinator-pure-pbt-test)

(def epistemic-bpat-unified-coordinator-pure-pbt-test
  (test-suite "Constitutional Law 16 — Pure Unified 4-Accelerator Epoch Coordinator & BPAT Arbiter PBT"

    (test-case "1. Reactive 4-accelerator defeat fan-out, anchor filtering & zero-zombie fence"
      (let ((c (create-unified-epoch-coord 2)))
        (check (unified-epoch-coord? c) => #t)
        (check (unified-epoch-coord-closure-gen c) => 2)
        (check (unified-epoch-accelerator-fresh? 2 2) => #t)
        (check (unified-epoch-accelerator-fresh? 1 2) => #f)
        (check (unified-epoch-all-coherent? c) => #t)
        (check (unified-epoch-admit-draft? c) => #t)
        (check (unified-epoch-admit-super32-anchors? c) => #t)
        ;; Bump defeat with explicit higher gen and defeated IDs (deduped)
        (let ((plan (unified-epoch-bump-defeat! c '("def-1" "def-2" "def-1") explicit-gen: 5)))
          (check (unified-fanout-plan-target-gen plan) => 5)
          (check (unified-fanout-plan-purge-drafter? plan) => #t)
          (check (unified-fanout-plan-purge-trace-jit? plan) => #t)
          (check (unified-fanout-plan-resync-super32? plan) => #t)
          (check (unified-fanout-plan-clear-holo-moe? plan) => #t)
          (check (unified-fanout-plan-defeated-ids plan) => '("def-1" "def-2"))
          (check (unified-epoch-coord-stale-zombies c) => 3)
          (check (unified-epoch-coord-defeated-anchors c) => 3)
          ;; Before fan-out completes, draft and super32 anchor admission MUST fail closed!
          (check (unified-epoch-all-coherent? c) => #f)
          (check (unified-epoch-admit-draft? c) => #f)
          (check (unified-epoch-admit-super32-anchors? c) => #f)
          ;; Stale explicit-gen <= current advances monotonically by +1
          (let ((p2 (unified-epoch-bump-defeat! c '() explicit-gen: 3)))
            (check (unified-fanout-plan-target-gen p2) => 6)))
        ;; Complete fan-out restores all 4 accelerator epochs and clears stale counters
        (check (unified-epoch-complete-fanout! c) => #t)
        (check (unified-epoch-all-coherent? c) => #t)
        (check (unified-epoch-admit-draft? c) => #t)
        (check (unified-epoch-admit-super32-anchors? c) => #t)
        (check (unified-epoch-coord-fanouts-completed c) => 1)
        ;; Surviving anchor filter strips defeated IDs, negative blocks, and duplicate block indices
        (check (unified-epoch-filter-surviving-anchors
                 c '(("def-1" . 0) ("ok-a" . 4) ("ok-b" . 4) ("bad-neg" . -1) ("ok-c" . 9)))
               => '(4 9))))

    (test-case "2. 4-regime BPAT arbiter, fail-closed guards, MOP dispatch & Beyond-Bandwidth stats"
      ;; Prompt injection always forces B=1 floor
      (let ((d-inj (unified-select-bpat-regime disjoint-cones: 8 prompt-injected?: #t indexed-grounded: 10)))
        (check (unified-regime-decision-regime d-inj) => 'shannon-floor-b1)
        (check (unified-regime-decision-beyond-bandwidth? d-inj) => #f)
        (check (unified-regime-decision-reason d-inj) => 'blocked-prompt-injection))
      ;; Dense acyclic M-Cone >= 2 enters mcone-antichain-parallel
      (let ((d-mc (unified-select-bpat-regime disjoint-cones: 2 dag-acyclic?: #t)))
        (check (unified-regime-decision-regime d-mc) => 'mcone-antichain-parallel)
        (check (unified-regime-decision-beyond-bandwidth? d-mc) => #t))
      ;; MoE M-Cone without HolographicMoeCoRouter fails closed! With holo-corouter succeeds!
      (let ((d-moe-bad (unified-select-bpat-regime disjoint-cones: 4 is-moe?: #t holo-corouter?: #f))
            (d-moe-ok  (unified-select-bpat-regime disjoint-cones: 4 is-moe?: #t holo-corouter?: #t)))
        (check (unified-regime-decision-regime d-moe-bad) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason d-moe-bad) => 'blocked-unconfined-moe-mcone)
        (check (unified-regime-decision-regime d-moe-ok) => 'mcone-antichain-parallel)
        (check (unified-regime-decision-requires-holo-moe? d-moe-ok) => #t))
      ;; Cyclic DAG fails closed
      (let ((d-cyc (unified-select-bpat-regime disjoint-cones: 3 dag-acyclic?: #f)))
        (check (unified-regime-decision-regime d-cyc) => 'shannon-floor-b1)
        (check (unified-regime-decision-reason d-cyc) => 'blocked-cyclic-dag))
      ;; Grounded epistemic 1D, multi-turn warm 1D, stale epoch, and cold Maxwell floor
      (check (unified-regime-decision-regime
               (unified-select-bpat-regime indexed-grounded: 1 epoch-coherent?: #t))
             => 'grounded-epistemic-1d)
      (check (unified-regime-decision-regime
               (unified-select-bpat-regime warm-prefix-reuse: 16 epoch-coherent?: #t))
             => 'multi-turn-warm-1d)
      (check (unified-regime-decision-reason
               (unified-select-bpat-regime indexed-grounded: 3 epoch-coherent?: #f))
             => 'blocked-stale-defeat-epoch)
      (check (unified-regime-decision-reason (unified-select-bpat-regime))
             => 'maxwell-cold-shannon-floor)
      ;; CLOS-MOP arbiter dispatch parity
      (let ((d-mop (unified-arbiter-select-regime
                     EpistemicBpatRegimeArbiter. 1 #t #f #t 2 0 0 #f #f)))
        (check (unified-regime-decision-regime d-mop) => 'grounded-epistemic-1d))
      ;; Beyond-Bandwidth stats: 4 tokens/wave beats 1.05x; 1 token/wave does not
      (let ((st-hi (unified-bpat-beyond-bandwidth-stats 4.0e9 4.2e9 0.1e9 4.0 100.0))
            (st-lo (unified-bpat-beyond-bandwidth-stats 4.0e9 4.0e9 0.0 1.0 25.0)))
        (check (cdr (assq 'beyond-bandwidth? st-hi)) => #t)
        (check (fl> (cdr (assq 'bpat-reduction-x st-hi)) 3.0) => #t)
        (check (cdr (assq 'beyond-bandwidth? st-lo)) => #f)))

    (test-case "3. KONTACC1 binary codec roundtrip & fail-closed cross-model/domain/epoch/corruption fences"
      (let* ((tr (make-epistemic-trajectory-cartridge 987654 (s32vector 10 20 30) (s32vector 40 50) 7))
             (u8 (unified-encode-accel-bundle
                   "sha256:model-alpha" 987654 "orbital-a" 4
                   (list tr 'ignore-non-traj)
                   '((0 . 3) (1 . 7) (-1 . 2))))
             (ok (unified-decode-and-fence-accel-bundle u8 "sha256:model-alpha" 987654 "orbital-a" 4)))
        (check (unified-hydration-fence-receipt-admitted? ok) => #t)
        (check (unified-hydration-fence-receipt-reason ok) => 'ok)
        (check (length (unified-hydration-fence-receipt-admitted-trajs ok)) => 1)
        (let ((dtr (car (unified-hydration-fence-receipt-admitted-trajs ok))))
          (check (epistemic-trajectory-cartridge-anchor-tokens dtr) => (s32vector 10 20 30))
          (check (epistemic-trajectory-cartridge-continuation-tokens dtr) => (s32vector 40 50))
          (check (epistemic-trajectory-cartridge-verified-hits dtr) => 7))
        (check (unified-hydration-fence-receipt-admitted-holo-coords ok) => '((0 . 3) (1 . 7)))
        ;; Foreign domain, foreign model digest, foreign model fp, stale closure gen -> all fail closed!
        (check (unified-hydration-fence-receipt-reason
                 (unified-decode-and-fence-accel-bundle u8 "sha256:model-alpha" 987654 "orbital-b" 4))
               => 'foreign-domain-rejected)
        (check (unified-hydration-fence-receipt-reason
                 (unified-decode-and-fence-accel-bundle u8 "sha256:model-beta" 987654 "orbital-a" 4))
               => 'foreign-model-rejected)
        (check (unified-hydration-fence-receipt-reason
                 (unified-decode-and-fence-accel-bundle u8 "sha256:model-alpha" 111111 "orbital-a" 4))
               => 'foreign-model-rejected)
        (let ((r-st (unified-decode-and-fence-accel-bundle u8 "sha256:model-alpha" 987654 "orbital-a" 5)))
          (check (unified-hydration-fence-receipt-admitted? r-st) => #f)
          (check (unified-hydration-fence-receipt-reason r-st) => 'stale-defeat-epoch-rejected)
          (check (unified-hydration-fence-receipt-foreign-traj-rejected r-st) => 1)
          (check (unified-hydration-fence-receipt-foreign-holo-rejected r-st) => 2))
        ;; Truncated header, bad magic, unsupported version, truncated body
        (check (unified-hydration-fence-receipt-reason
                 (unified-decode-and-fence-accel-bundle (make-u8vector 12 0) "sha256:model-alpha" 987654 "orbital-a" 0))
               => 'truncated-header)
        (let ((bad-mag (u8vector-copy u8)))
          (u8vector-set! bad-mag 0 0)
          (check (unified-hydration-fence-receipt-reason
                   (unified-decode-and-fence-accel-bundle bad-mag "sha256:model-alpha" 987654 "orbital-a" 0))
                 => 'bad-magic))
        (let ((bad-ver (u8vector-copy u8)))
          (u8vector-set! bad-ver 8 9)
          (check (unified-hydration-fence-receipt-reason
                   (unified-decode-and-fence-accel-bundle bad-ver "sha256:model-alpha" 987654 "orbital-a" 0))
                 => 'unsupported-version))
        (let ((trunc-holo (subu8vector u8 0 (fx- (u8vector-length u8) 4))))
          (check (unified-hydration-fence-receipt-reason
                   (unified-decode-and-fence-accel-bundle trunc-holo "sha256:model-alpha" 987654 "orbital-a" 0))
                 => 'truncated-hologram))))))
