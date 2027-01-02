;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Domain PBT for Joint `DFlash` + `Runtime.DynamicalStability` (`ADS-DF-1..4`),
;;; Infinite-Context RoPE-Coherent Sliding Epoch Rebase (`DF-5`), and Transactional
;;; Residency Circuit-Breaker Turn-Prep Atomicity (`CB-ATOM-1..3`).
;;;
;;; Bound 1-to-1 with:
;;;   - `dev/proofs/lean/Wavefront/DFlashDynamicalStabilityAndAtomicitySafety.lean`
;;;   - `dev/proofs/quint/dflash_dynamical_stability_and_atomicity_spec.qnt`
;;;   - `dev/proofs/attacks/dflash-dynamical-stability-and-atomicity-attack.json`

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects TileLoweringBase.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/dflash-block-diffusion-tiles
                 emit-dflash-block-diffusion-tiles-ast)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 DFlashDrafterPolicy.
                 dflash-net-gain-admissible?
                 dflash-novelty-filtered-net-gain-admissible?
                 dflash-coord-rollback-plan
                 dflash-ground-rebase-needed?
                 dflash-prefer-frspec-over-full-amx?
                 dflash-frspec-q4gpu-pack-admissible?
                 dflash-tap-layer-index-aligned?
                 dflash-frspec-shortlist-complete?
                 dflash-tap-grid-rows
                 dflash-prefill-ground-plan
                 dflash-tap-sample-fresh?
                 dflash-aligned-verify-cap
                 dflash-single-authority-cooldown
                 dflash-kv-hole-size
                 dflash-effective-step-obs-ms
                 dflash-cooldown-next-state
                 stability-loop-evidence-sound?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
                 dflash-rejected-draft-commits-buffer?
                 dflash-build-entropy-tree!)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/speculative-loop-veto/objects
                 detect-periodic-token-tail?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-acceleration-telemetry
                 worker-collect-acceleration-json
                 worker-decode-acceleration-json))

(export dflash-dynamical-stability-and-atomicity-pbt-test)

(def dflash-dynamical-stability-and-atomicity-pbt-test
  (test-suite "DFlash x DynamicalStability x Circuit-Breaker Atomicity PBT"
    (test-case "ADS-DF-1 & RED-NEG-DF-ADS-1: Novelty-filtered DFlash net-gain refutes 16x loop amplification"
      (let* ((pol  DFlashDrafterPolicy.)
             (mg   (.@ pol min-net-gain-bps))
             (mobs (.@ pol max-obs-frac-bps)))
        ;; Legacy raw DF-4 would certify 16x periodic acceptance
        (check (dflash-net-gain-admissible? 160000 13500 2800 mg mobs) => #t)
        ;; ADS-DF-1 novelty-filtered guard strictly refuses any periodic loop wave
        (check (dflash-novelty-filtered-net-gain-admissible?
                 160000 160000 13500 2800 mg mobs #t) => #f)
        (check (dflash-novelty-filtered-net-gain-admissible?
                 80000 80000 10000 1000 mg mobs #t) => #f)
        ;; Genuine non-periodic high acceptance is still admitted cleanly
        (check (dflash-novelty-filtered-net-gain-admissible?
                 55000 55000 13500 2800 mg mobs #f) => #t)))

    (test-case "ADS-DF-2 & RED-NEG-DF-ADS-2a/2b: Coordinate-aligned rollback across multi-turn prompts"
      ;; Partial rollback inside active DFlash window: base=100, ctx=20, target=108 -> base=100, ctx=8
      (let-values (((nb nc kt) (dflash-coord-rollback-plan 100 20 108)))
        (check nb => 100)
        (check nc => 8)
        (check (+ nb nc) => 108)
        (check kt => #t))
      ;; RED-NEG-DF-ADS-2b: Multi-turn rewind below base (base=2000, ctx=30, target=1950)
      ;; Legacy relative clamp (`ctx > target`) failed because 30 <= 1950; coord rollback resets cleanly!
      (let-values (((nb nc kt) (dflash-coord-rollback-plan 2000 30 1950)))
        (check nb => 1950)
        (check nc => 0)
        (check (+ nb nc) => 1950)
        (check kt => #f))
      ;; Forward advance keeps base+ctx intact and strictly <= target
      (let-values (((nb nc kt) (dflash-coord-rollback-plan 512 64 2048)))
        (check nb => 512)
        (check nc => 64)
        (check (<= (+ nb nc) 2048) => #t)
        (check kt => #t)))

    (test-case "DF-5 & RED-NEG-DF-5: RoPE-coherent sliding epoch rebase preserves 4K/8K DFlash liveness"
      (let ((max-ctx (.@ DFlashDrafterPolicy. default-max-ctx))
            (bsz     (.@ DFlashDrafterPolicy. default-block-size)))
        ;; Below threshold: no rebase needed
        (check (dflash-ground-rebase-needed? 512 8 bsz max-ctx) => #f)
        ;; At ctx=1008, g=8, bsz=16, max-ctx=1024 -> 1008+8+16=1032 > 1024 -> triggers clean rebase!
        (check (dflash-ground-rebase-needed? 1008 8 bsz max-ctx) => #t)
        ;; Inductive simulation across 8,192 tokens (512 waves of 16 tokens): ctx + bsz ALWAYS <= max-ctx
        (let lp ((wave 0) (kv-pos 0) (base 0) (ctx 0) (rebases 0))
          (if (>= wave 512)
            (begin
              (check kv-pos => 8192)
              (check (> rebases 0) => #t)
              (check (<= (+ base ctx) kv-pos) => #t)
              (check (<= (+ ctx bsz) max-ctx) => #t))
            (let ((reb? (dflash-ground-rebase-needed? ctx bsz bsz max-ctx)))
              (if reb?
                (lp (+ wave 1) (+ kv-pos bsz) kv-pos bsz (+ rebases 1))
                (lp (+ wave 1) (+ kv-pos bsz) base (+ ctx bsz) rebases)))))))

    (test-case "Telemetry schema surfaces ctx_rebases and loop_vetoes within bounded envelope"
      (let* ((df-st `((has-weights? . #t)
                      (packed-q4gpu? . #t)
                      (n-layers . 4)
                      (block-size . 16)
                      (ram-mb . 290)
                      (ctx-len . 24)
                      (ctx-rebases . 3)
                      (loop-vetoes . 2)
                      (total-blocks . 64)
                      (total-proposed . 420)
                      (entropy-blocked . 1)
                      (last-draft-ms . 3.4)
                      (last-el . 4.2)))
             (raw   (worker-collect-acceleration-json
                      #f #f #f 0 0 -1 0 #f 0 0 #f #f #f #f #f #f
                      '(dynamical-stability) #f df-st #f))
             (dec   (worker-decode-acceleration-json raw))
             (df-h  (and (hash-table? dec) (hash-get dec "dflash"))))
        (check (hash-table? df-h) => #t)
        (check (hash-get df-h "ctx_rebases") => 3)
        (check (hash-get df-h "loop_vetoes") => 2)))

    (test-case "ADS-DF-4b, ADS-SPEC-1 & DF-6: Tap freshness, healthy C-struct non-interference & FR-Spec roofline"
      ;; RED-NEG-DF-ADS-4b: Stale unchanged tap buffer (write-epoch == sampled-epoch) MUST NOT fire
      (check (dflash-tap-sample-fresh? 5 5) => #f)
      (check (dflash-tap-sample-fresh? 6 5) => #t)
      (check (stability-loop-evidence-sound? #f (dflash-tap-sample-fresh? 5 5) #t 0 6 4 6) => #f)
      ;; RED-NEG-SPEC-1: Healthy C bitfield struct (diverse window uniq=11 >= 6) NEVER false-stopped
      (check (stability-loop-evidence-sound? #f #t #t 0 6 11 6) => #f)
      ;; Genuine surface loop OR genuine exhausted stalled window STILL caught
      (check (stability-loop-evidence-sound? #t #f #f 64 6 12 6) => #t)
      (check (stability-loop-evidence-sound? #f #t #t 4 6 3 6) => #t)
      ;; RED-NEG-DF-6: Large-vocab Gemma-4 (262144 vs 16384) MUST select FR-Spec over full-vocab AMX
      (check (dflash-prefer-frspec-over-full-amx? 262144 16384 #t) => #t)
      (check (dflash-prefer-frspec-over-full-amx? 16384 16384 #t) => #f)
      (check (dflash-prefer-frspec-over-full-amx? 262144 16384 #f) => #f)
      ;; ADS-SPEC-2 & RED-NEG-SPEC-2: C alignment spaces / doubled tokens NEVER trigger loop!
      (check (detect-periodic-token-tail? (s32vector 10 20 30 40 50 60 7 7 7 7 7 7) 12 8 3 12) => #f)
      (check (detect-periodic-token-tail? (s32vector 1 2 3 4 1 2 3 4 1 2 3 4) 12 8 3 12) => #t)
      ;; DF-7 & RED-NEG-DF-7: Gemma-4 Q6_K (dtype=14, H=2816, K_fr=16384) admitted into Q4_0_GPU MMA
      (check (dflash-frspec-q4gpu-pack-admissible? 14 2816 16384 #t #t) => #t)
      (check (dflash-frspec-q4gpu-pack-admissible? 2 2560 8192 #t #t) => #t)
      (check (dflash-frspec-q4gpu-pack-admissible? 12 2816 16384 #t #t) => #f))

    (test-case "Tap alignment, byte-complete ranked FR-Spec shortlist, and multi-row prefill tail grounding"
      ;; Target layer tap alignment: HF hidden_states[tid + 1] = layer tid iff id-offset = 1
      (check (dflash-tap-layer-index-aligned? 1 0 30) => #f)
      (check (dflash-tap-layer-index-aligned? 6 0 30) => #f)
      (check (dflash-tap-layer-index-aligned? 1 1 30) => #t)
      (check (dflash-tap-layer-index-aligned? 27 1 30) => #t)
      (check (dflash-tap-layer-index-aligned? 30 1 30) => #f)
      ;; Byte-complete ranked bilingual shortlist packed prior to load-time warmup
      (check (dflash-frspec-shortlist-complete? 16384 0 16384 0 0 #t) => #f)
      (check (dflash-frspec-shortlist-complete? 16384 256 11790 4096 4 #f) => #f)
      (check (dflash-frspec-shortlist-complete? 16384 256 11790 4096 4 #t) => #t)
      ;; Tap grid-kernel row parity: min(B, 128)
      (check (dflash-tap-grid-rows 26 128) => 26)
      (check (dflash-tap-grid-rows 128 128) => 128)
      (check (dflash-tap-grid-rows 256 128) => 128)
      ;; Prefill multi-row tail grounding: Turn 1 (26), Turn 2 append (200 -> 235), and >128 tail rebase (300)
      (let-values (((nb nc rs gn rb?) (dflash-prefill-ground-plan 0 0 26 26 16 1024)))
        (check nb => 0) (check nc => 26) (check rs => 0) (check gn => 26) (check rb? => #f))
      (let-values (((nb nc rs gn rb?) (dflash-prefill-ground-plan 0 200 235 35 16 1024)))
        (check nb => 0) (check nc => 235) (check rs => 0) (check gn => 35) (check rb? => #f))
      (let-values (((nb nc rs gn rb?) (dflash-prefill-ground-plan 0 0 300 128 16 1024)))
        (check nb => 172) (check nc => 128) (check rs => 0) (check gn => 128) (check rb? => #t)))

    (test-case "Single-authority cooldown, draft-verify cap parity, and all-regime KV contiguity"
      ;; Single-authority cooldown strictly caps stall waves <= 8 (refutes 104-wave dual cooldown)
      (check (dflash-single-authority-cooldown 8 8) => 8)
      (check (dflash-single-authority-cooldown 4 8) => 4)
      (check (dflash-single-authority-cooldown 104 8) => 8)
      ;; Draft-verify cap parity prevents silent 12 -> 8 tree truncation on MoE streak < 2
      (check (dflash-aligned-verify-cap 8 12 16 64) => 12)
      (check (dflash-aligned-verify-cap 8 12 16 10) => 10)
      (check (dflash-aligned-verify-cap 8 12 8 64) => 8)
      ;; All-regime KV contiguity detects R1 hole (12) and confirms zero hole after sync
      (check (dflash-kv-hole-size 140 0 128) => 12)
      (check (dflash-kv-hole-size 140 0 140) => 0)
      (check (dflash-kv-hole-size 580 409 171) => 0))

    (test-case "RED-NEG-DF-DOUBLE-SOFTCAP: mg_dflash_block_topk_entropy_b applies softcap strictly once per value (exactly 2 tanh nodes)"
      (let* ((ast  (emit-dflash-block-diffusion-tiles-ast TileLoweringBase.))
             (topk (find (lambda (f) (and (pair? f) (eq? (cadr f) 'mg_dflash_block_topk_entropy_b))) ast))
             (cnt  (let lp ((x topk))
                     (cond ((eq? x 'tanh) 1)
                           ((pair? x) (+ (lp (car x)) (lp (cdr x))))
                           (else 0)))))
        (check (and topk #t) => #t)
        (check cnt => 2)))

    (test-case "Rejected-draft buffer immutability & cooldown zero-phantom-obs / hysteresis reset"
      ;; RejectedDraftBufferImmutability: rejected DFlash proposal must NOT clobber fallback buffer
      (check (dflash-rejected-draft-commits-buffer? 0) => #f)
      (check (dflash-rejected-draft-commits-buffer? 1) => #f)
      (check (dflash-rejected-draft-commits-buffer? 4) => #t)
      (let* ((bd 8)
             (htoks (make-u32vector (* bd 2) 999))
             (hmeta (make-f32vector (* bd 4) 0.10))
             (ot    (s32vector 42 701 702 703 0 0 0 0))
             (op    (s32vector -1 0 1 2 -1 -1 -1 -1)))
        (let-values (((vn br el)
                      (dflash-build-entropy-tree!
                        42 htoks hmeta bd ot op 8 6.4 24.4
                        (lambda (_B) 2.5) #t #f 0.03 0.60)))
          (check vn => 1)
          (check br => 0)
          ;; Original fallback suffix tree [42, 701, 702, 703] / [-1, 0, 1, 2] MUST remain bit-identical!
          (check (s32vector-ref ot 0) => 42)
          (check (s32vector-ref ot 1) => 701)
          (check (s32vector-ref ot 2) => 702)
          (check (s32vector-ref ot 3) => 703)
          (check (s32vector-ref op 0) => -1)
          (check (s32vector-ref op 1) => 0)
          (check (s32vector-ref op 2) => 1)
          (check (s32vector-ref op 3) => 2)))
      ;; CooldownZeroPhantomObserverCost: skipped wave MUST report 0.0 ms, never stale last-draft-ms
      (check (dflash-effective-step-obs-ms #f 6.4) => 0.0)
      (check (dflash-effective-step-obs-ms #t 6.4) => 6.4)
      (check (dflash-effective-step-obs-ms #t -1.0) => 0.0)
      ;; Cooldown engagement resets consec-blocks to 0 so post-cooldown probing gets a clean 3-strike window
      (let-values (((c1 cd1) (dflash-cooldown-next-state #t 0 3 8)))
        (check c1 => 1) (check cd1 => 0))
      (let-values (((c2 cd2) (dflash-cooldown-next-state #t 1 3 8)))
        (check c2 => 2) (check cd2 => 0))
      (let-values (((c3 cd3) (dflash-cooldown-next-state #t 2 3 8)))
        (check c3 => 0) (check cd3 => 8))
      (let-values (((c0 cd0) (dflash-cooldown-next-state #f 2 3 8)))
        (check c0 => 0) (check cd0 => 0)))))
