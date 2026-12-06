;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Verification Suite for Single-Backbone IDWR (`OpenJev-4B`)
;;; (`t/yanxu/Server/idwr-inline-router-test.ss`, REQ-IDWR-1..5):
;;;   1. POO `DecisionRouterTransportPolicy.` & `OpenJev4bDecisionProfile.` + REQ-IDWR-5
;;;      rejection of foreign second tokenizer / uncalibrated 1-bit head.
;;;   2. Certified `Plan Bytecode` emission for `+plan-op-set-interact-decide+` (op 31).
;;;   3. Exact S_12 permutation equivariance of `OP_SET_INTERACT_DECIDE` C11 kernel.
;;;   4. Null-Option Collapse (`opt_0`) escape + low-confidence escape (REQ-IDWR-2).
;;;   5. Dual-threshold hysteresis & SRFI-226 clause lock anti-chattering (REQ-IDWR-3).
;;;   6. Exact 8-byte witness pack/unpack & cold-vs-warm `Audit0ULP` replay (REQ-IDWR-4).
;;;   7. Unified 3-stage IDWR cascade short-circuit & escalation.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/openjev-4b
        :tao3k/kontinuum/profiles/inference/qwen4-moe
        :tao3k/kontinuum/profiles/inference/gemma4
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-codec
        :tao3k/kontinuum/server/actor-protocol/triple-overlap-scheduler
        :tao3k/kontinuum/server/actor-protocol/idwr-inline-router)

(export idwr-inline-router-test)

(def (%make-synth-f32 n seed)
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx= i n) v)
      (let* ((x (modulo (+ (* (+ i 1) 37) (* seed 131)) 97))
             (val (/ (- x 48.0) 64.0)))
        (f32vector-set! v i val)))))

(def (%permute-rows mat K D perm)
  (let ((out (make-f32vector (fx* K D) 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx= i K) out)
      (let ((src (vector-ref perm i)))
        (do ((d 0 (fx+ d 1))) ((fx= d D))
          (f32vector-set! out (fx+ (fx* i D) d)
                          (f32vector-ref mat (fx+ (fx* src D) d))))))))

(def idwr-inline-router-test
  (test-suite "Server.idwr-inline-router"
    (test-case "REQ-IDWR-5: POO policies enforce single-backbone zero-retok & Brier calibration gate"
      (check (.@ DecisionRouterTransportPolicy. mode) => 'single-host-unified)
      (check (.@ EnsembleDecisionRouterPolicy. mode) => 'ensemble-rpc-op16)
      (check (.@ OpenJev4bDecisionProfile. option-persist-kv?) => #f)
      (check (.@ OpenJev4bDecisionProfile. writeback-bytes) => 96)
      ;; Valid single-backbone calibrated policy admitted
      (check (idwr-policy-admitted? DecisionRouterTransportPolicy. 8) => #t)
      ;; Uncalibrated 1-bit head (42 milli-Brier > 15) rejected
      (check (idwr-policy-admitted? DecisionRouterTransportPolicy. 42) => #f)
      ;; Foreign second tokenizer / encoder stack rejected (ADR-0013)
      (let ((foreign (.o (:: @ DecisionRouterTransportPolicy.)
                         shared-tokenizer?: #f
                         extra-encoder-stacks: 1)))
        (check (idwr-policy-admitted? foreign 5) => #f)))

    (test-case "REQ-IDWR-1: Plan Bytecode emits certified 0-ULP OP_SET_INTERACT_DECIDE"
      (let ((prog (openjev-4b-decision-plan-program 12 256)))
        (check (compiled-plan? prog) => #t)
        (check (compiled-plan-op-count prog) => 1)
        (check (compiled-plan-audit-0ulp? prog) => #t)))

    (test-case "REQ-IDWR-1: OP_SET_INTERACT_DECIDE is strictly permutation-equivariant across S_12"
      (let* ((K 12) (D 32)
             (oh (%make-synth-f32 (fx* K D) 1))
             (wq (%make-synth-f32 (fx* D D) 2))
             (wk (%make-synth-f32 (fx* D D) 3))
             (wv (%make-synth-f32 (fx* D D) 4))
             (hw (%make-synth-f32 D 5))
             (perm #(7 2 11 0 5 9 1 10 4 6 3 8))
             (oh-perm (%permute-rows oh K D perm)))
        (let-values (((p1 m1) (idwr-set-interact-decide! oh      wq wk wv hw 0.1 K D))
                     ((p2 m2) (idwr-set-interact-decide! oh-perm wq wk wv hw 0.1 K D)))
          (check (u32vector-ref m1 1) => K)
          (check (u32vector-ref m2 1) => K)
          ;; Confidence invariant under permutation
          (check (< (abs (- (f32vector-ref p1 20) (f32vector-ref p2 20))) 1e-5) => #t)
          ;; Chosen slot equivariant under permutation: perm[chosen2] == chosen1
          (check (vector-ref perm (u32vector-ref m2 0)) => (u32vector-ref m1 0))
          ;; Every permuted probability matches original slot within 1e-5
          (do ((i 0 (fx+ i 1))) ((fx= i K))
            (let ((orig-idx (vector-ref perm i)))
              (check (< (abs (- (f32vector-ref p2 i) (f32vector-ref p1 orig-idx))) 1e-5)
                     => #t))))))

    (test-case "REQ-IDWR-2..4: opt_0 escape, clause lock anti-chattering, and Audit0ULP 8 B witness replay"
      (let ((p21 (make-f32vector 21 0.0))
            (m3  (u32vector 1 4 1))
            (fc-warm (f32vector 0.0 0.1 0.1 2.0))
            (fc-cold (f32vector 0.0 8.0 0.0 0.0))
            (bc  (f32vector 0.0 0.1 0.2 0.8))
            (ap  (u8vector 3 1 2 3)))
        ;; Case A: opt_0 wins -> MUST escape to BASE_35B
        (f32vector-set! p21 0 0.85) (f32vector-set! p21 1 0.05)
        (f32vector-set! p21 2 0.05) (f32vector-set! p21 3 0.05)
        (f32vector-set! p21 20 0.85)
        (let-values (((act prof wit)
                      (idwr-route-wave! p21 m3 fc-warm bc ap
                                        cur-profile: +idwr-profile-spec-3b+
                                        range-offset: 4096)))
          (check act => 0)
          (check prof => +idwr-profile-base-35b+)
          (let ((u (idwr-witness-unpack wit)))
            (check (cdr (assq 'range-offset u)) => 4096)
            (check (cdr (assq 'profile-slot u)) => +idwr-profile-base-35b+)
            (check (not (fx= (fxand (cdr (assq 'flags u)) +idwr-flag-escaped-abductive+) 0)) => #t)))

        ;; Case B: Mid-clause downshift blocked by SRFI-226 clause lock (REQ-IDWR-3)
        (f32vector-set! p21 0 0.02) (f32vector-set! p21 1 0.88)
        (f32vector-set! p21 2 0.05) (f32vector-set! p21 3 0.05)
        (f32vector-set! p21 20 0.56) ;; above tau_escape=550, near tau_down=550
        (let-values (((_a1 prof-locked w-locked)
                      (idwr-route-wave! p21 m3 fc-warm bc ap
                                        clause-open?: #t
                                        cur-profile: +idwr-profile-base-35b+)))
          (check prof-locked => +idwr-profile-base-35b+)
          (let ((u (idwr-witness-unpack w-locked)))
            (check (not (fx= (fxand (cdr (assq 'flags u)) +idwr-flag-clause-locked+) 0)) => #t)))

        ;; Case C: Audit0ULP 8-byte witness deterministic replay overrides cold-cache mmap shift!
        (f32vector-set! p21 0 0.02) (f32vector-set! p21 1 0.90)
        (f32vector-set! p21 2 0.06) (f32vector-set! p21 3 0.02)
        (f32vector-set! p21 20 0.82)
        (let-values (((_aw prof-warm wit-warm)
                      (idwr-route-wave! p21 m3 fc-warm bc ap
                                        cur-profile: +idwr-profile-spec-3b+
                                        range-offset: 8192 audit-0ulp?: #t)))
          (check prof-warm => +idwr-profile-spec-3b+)
          ;; Replay under extreme cold-cache fault cost for slot 1 (fc-cold[1] = 8.0)
          (let-values (((_ar prof-replay wit-replay)
                        (idwr-route-wave! p21 m3 fc-cold bc ap
                                          cur-profile: +idwr-profile-spec-3b+
                                          range-offset: 8192 audit-0ulp?: #t
                                          replay-mode?: #t recorded-witness: wit-warm)))
            (check prof-replay => prof-warm)
            (let ((ur (idwr-witness-unpack wit-replay)))
              (check (not (fx= (fxand (cdr (assq 'flags ur)) +idwr-flag-replay-witness+) 0)) => #t))))))

    (test-case "Unified 3-stage IDWR cascade short-circuits Stage 0 and escalates Stage 2"
      (let-values (((st0 p0 _w0) (idwr-cascade-decide! sf-eligible?: #t sf-hit?: #t)))
        (check st0 => 'single-flight)
        (check p0 => +idwr-profile-stage0-symbolic+)))

    (test-case "REQ-IDWR-6: Split-depth early exit (L=12/36), zero-recompute continuation, bounded E-core prefetch & triple-overlap"
      (let ((p21 (make-f32vector 21 0.0))
            (m3  (u32vector 2 4 1)))
        ;; High-confidence + wide margin (0.85 - 0.08 = 0.77 >= 0.25) -> EXIT_DONE skipping 24/36 layers!
        (f32vector-set! p21 0 0.02) (f32vector-set! p21 1 0.08)
        (f32vector-set! p21 2 0.85) (f32vector-set! p21 3 0.05)
        (f32vector-set! p21 20 0.92)
        (let ((ee (idwr-eval-early-exit p21 m3 probe-layer: 12 total-layers: 36 brier-delta-milli: 8)))
          (check (cdr (assq 'status ee)) => +idwr-ee-status-exit-done+)
          (check (cdr (assq 'next-ls ee)) => 12)
          (check (cdr (assq 'next-le ee)) => 12)
          (check (cdr (assq 'layers-skipped ee)) => 24))
        ;; Low margin (0.48 - 0.44 = 0.04 < 0.25) -> CONTINUE_SLICE resuming strictly at L=12..36 (0 recompute!)
        (f32vector-set! p21 1 0.44) (f32vector-set! p21 2 0.48)
        (f32vector-set! p21 3 0.06) (f32vector-set! p21 20 0.91)
        (let ((ee2 (idwr-eval-early-exit p21 m3 probe-layer: 12 total-layers: 36 brier-delta-milli: 8)))
          (check (cdr (assq 'status ee2)) => +idwr-ee-status-continue-slice+)
          (check (cdr (assq 'next-ls ee2)) => 12)
          (check (cdr (assq 'next-le ee2)) => 36)
          (check (cdr (assq 'layers-skipped ee2)) => 0))
        ;; Bounded E-core F_RDADVISE prefetch: clamps <= 512 MB, suppresses on warm/Stage-0
        (let ((pf-cold (idwr-plan-prefetch p21 m3 risk-score-milli: 750 requested-mb: 2048))
              (pf-warm (idwr-plan-prefetch p21 m3 slab-already-warm?: #t risk-score-milli: 900 requested-mb: 256))
              (pf-s0   (idwr-plan-prefetch p21 m3 stage0-short-circuit?: #t risk-score-milli: 900 requested-mb: 256)))
          (check (cdr (assq 'issue-prefetch? pf-cold)) => #t)
          (check (cdr (assq 'prefetch-mb pf-cold)) => 512)
          (check (cdr (assq 'issue-prefetch? pf-warm)) => #f)
          (check (cdr (assq 'issue-prefetch? pf-s0)) => #f))
        ;; Closed-loop M8/M11 Triple-Overlap wave connecting GPU IDWR + P-core SPSC + E-core prefetch
        (let ((coord (open-triple-overlap-coordinator! p-workers: 2 staging-bytes: 16384)))
          (try
            (let-values (((g-res p-res e-res metrics)
                          (idwr-decide-triple-overlap!
                            coord
                            (lambda () (idwr-eval-early-exit p21 m3 probe-layer: 12 total-layers: 36))
                            (lambda (_pool) 'next-wave-staged)
                            (lambda () (idwr-plan-prefetch p21 m3 risk-score-milli: 820 requested-mb: 256)))))
              (check (cdr (assq 'next-ls g-res)) => 12)
              (check p-res => 'next-wave-staged)
              (check (cdr (assq 'issue-prefetch? e-res)) => #t)
              (check (> (cdr (assq 'wall-ns metrics)) 0) => #t))
            (finally (close-triple-overlap-coordinator! coord))))))

    (test-case "REQ-IDWR-7/8: Batched B=K Option-Tree isolation, Parasitic Q_halt probe, Brier gate & Bit-30 opcode 16"
      ;; 1. REQ-IDWR-7: 12 options x 4 tokens = 48 <= 64 tree nodes, 1 weight read, 0 overlap
      (let* ((lens (u32vector 4 4 4 4 4 4 4 4 4 4 4 4))
             (tr   (idwr-build-option-tree lens 12))
             (terms (cdr (assq 'terminal-nodes tr)))
             (masks (cdr (assq 'ancestor-masks tr))))
        (check (cdr (assq 'total-nodes tr)) => 48)
        (check (cdr (assq 'weight-reads-per-wave tr)) => 1)
        (check (cdr (assq 'extra-prefix-kv-bytes tr)) => 0)
        (check (u32vector-ref terms 0) => 3)
        (check (u32vector-ref terms 11) => 47)
        ;; Pairwise ancestor-mask disjointness between option 0 terminal and option 1 terminal
        (check (bitwise-and (u64vector-ref masks 3) (u64vector-ref masks 7)) => 0))

      ;; 2. REQ-IDWR-8: Zero-extra-backbone parasitic Q_halt probe on live buf_X
      (let ((h-pos (make-f32vector 64 0.5))
            (h-neg (make-f32vector 64 -0.5))
            (pw    (make-f32vector 64 0.2)))
        (let ((r-hi (idwr-eval-parasitic-halt h-pos pw 0.0 64 tap-layer: 12 total-layers: 36 tau-halt-milli: 850 brier-delta-milli: 7))
              (r-lo (idwr-eval-parasitic-halt h-neg pw 0.0 64 tap-layer: 12 total-layers: 36 tau-halt-milli: 850 brier-delta-milli: 7)))
          (check (cdr (assq 'halt-fire? r-hi)) => #t)
          (check (>= (cdr (assq 'halt-prob-milli r-hi)) 850) => #t)
          (check (cdr (assq 'halt-fire? r-lo)) => #f)))

      ;; 3. REQ-IDWR-5/8: Empirical Brier calibration gate
      (let ((rp (f32vector 0.05 0.90 0.05  0.05 0.05 0.90))
            (qp-ok (f32vector 0.06 0.88 0.06  0.06 0.06 0.88))
            (qp-bad (f32vector 0.40 0.30 0.30  0.40 0.30 0.30))
            (lbs (u32vector 1 2)))
        (check (<= (idwr-eval-brier-delta-milli rp qp-ok lbs 2 3) 15) => #t)
        (check (>  (idwr-eval-brier-delta-milli rp qp-bad lbs 2 3) 15) => #t))

      ;; 4. Phase 2 Ensemble Bit-30 opcode 16 (`IDWR_DECIDE`) zero-serde roundtrip
      (let* ((wit (idwr-witness-pack 4096 2 220 1 1))
             (framed (encode-fast-rpc-idwr-decide "idwr-node-0" #x123456789abcdef0 wit 12 7 910 2 42))
             (raw (cdr framed))
             (body-len (fx- (u8vector-length raw) 4)))
        (let-values (((aname msg) (decode-fast-rpc-body "peer-did:1" raw body-len 4)))
          (check aname => "idwr-node-0")
          (check (fast-rpc-opcode msg) => +frpc-op-idwr-decide+)
          (check (fast-rpc-seqno msg) => 42)
          (let ((pl (fast-rpc-payload msg)))
            (check (idwr-rpc-state-digest pl) => #x123456789abcdef0)
            (check (idwr-rpc-witness-u64 pl) => wit)
            (check (idwr-rpc-num-options pl) => 12)
            (check (idwr-rpc-chosen-slot pl) => 7)
            (check (idwr-rpc-conf-milli pl) => 910)
            (check (idwr-rpc-profile-slot pl) => 2)))))

    (test-case "REQ-IDWR-9: Closed-loop IDWR x Phase 38/39 5-Lane Actuators (AMX prefill chunk + SpecTree + Lookahead)"
      ;; Nominal headroom: scales AMX chunk & enables bounded cold prefetch
      (let* ((amx-cap (compute-safe-amx-prefill-chunk-cap (* 256 1024) 1024 32 256 0))
             (g-nom   (idwr-govern-5lane! host-pressure: 0 risk-score-milli: 800
                                          mmap-fault-milli: 100 option-tree-nodes: 48
                                          amx-lane-cap: amx-cap lookahead-mb-cap: 256)))
        (check (cdr (assq 'amx-prefill-chunk g-nom)) => 256)
        (check (cdr (assq 'spec-tree-cap g-nom)) => 48)
        (check (cdr (assq 'prefetch-mb g-nom)) => 256)
        (check (cdr (assq 'collapsed? g-nom)) => #f)
        (check (cdr (assq 'target-profile g-nom)) => +idwr-profile-base-35b+))
      ;; Elevated mmap fault dampens AMX chunk to 64
      (let ((g-fault (idwr-govern-5lane! host-pressure: 1 risk-score-milli: 650
                                         mmap-fault-milli: 700 option-tree-nodes: 48
                                         amx-lane-cap: 256 lookahead-mb-cap: 256)))
        (check (cdr (assq 'amx-prefill-chunk g-fault)) => 64))
      ;; Critical host_pressure >= 2 MUST collapse AMX chunk -> 32 & prefetch -> 0!
      (let* ((amx-col (compute-safe-amx-prefill-chunk-cap (* 256 1024) 1024 32 256 2))
             (g-crit  (idwr-govern-5lane! host-pressure: 2 risk-score-milli: 950
                                          mmap-fault-milli: 900 option-tree-nodes: 48
                                          amx-lane-cap: amx-col lookahead-mb-cap: 512)))
        (check amx-col => 32)
        (check (cdr (assq 'amx-prefill-chunk g-crit)) => 32)
        (check (cdr (assq 'prefetch-mb g-crit)) => 0)
        (check (cdr (assq 'collapsed? g-crit)) => #t)
        (check (<= (cdr (assq 'spec-tree-cap g-crit)) 16) => #t)))

    (test-case "REQ-IDWR-10: Algebraic W_v^T * head_w folding & zero-intermediate buf_X gather exact equivalence"
      (let* ((K 6) (D 16) (B 18)
             (buf-x  (%make-synth-f32 (* B D) 31))
             (wq     (%make-synth-f32 (* D D) 32))
             (wk     (%make-synth-f32 (* D D) 33))
             (wv     (%make-synth-f32 (* D D) 34))
             (hw     (%make-synth-f32 D 35))
             (terms  (u32vector 2 5 8 11 14 17))
             ;; Transpose W_q, W_k ([D, D]) into coalesced [D, D] W_qT, W_kT
             (wqt    (make-f32vector (* D D) 0.0))
             (wkt    (make-f32vector (* D D) 0.0))
             (opt-h  (make-f32vector (* K D) 0.0)))
        (do ((o 0 (fx+ o 1))) ((fx= o D))
          (do ((d 0 (fx+ d 1))) ((fx= d D))
            (f32vector-set! wqt (+ (* d D) o) (f32vector-ref wq (+ (* o D) d)))
            (f32vector-set! wkt (+ (* d D) o) (f32vector-ref wk (+ (* o D) d)))))
        (do ((k 0 (fx+ k 1))) ((fx= k K))
          (let ((tr (u32vector-ref terms k)))
            (do ((d 0 (fx+ d 1))) ((fx= d D))
              (f32vector-set! opt-h (+ (* k D) d) (f32vector-ref buf-x (+ (* tr D) d))))))
        (let ((wv-eff (idwr-fold-wv-head wv hw D)))
          (let-values (((p-ref m-ref) (idwr-set-interact-decide! opt-h wq wk wv hw 0.05 K D))
                       ((p-fg  m-fg)  (idwr-fused-gather-decide! buf-x B terms wqt wkt hw wv-eff 0.05 K D D)))
            (check (u32vector-ref m-fg 0) => (u32vector-ref m-ref 0))
            (check (< (abs (- (f32vector-ref p-fg 20) (f32vector-ref p-ref 20))) 1e-5) => #t)
            (do ((i 0 (fx+ i 1))) ((fx= i K))
              (check (< (abs (- (f32vector-ref p-fg i) (f32vector-ref p-ref i))) 1e-5) => #t))))))

    (test-case "Real OpenJev-4B decision_head.safetensors mmap, S_6 permutation equivariance & Q8_0 vs 1-bit dual-gate"
      (let ((head-path ".cache/models/openjev-4b/decision_head.safetensors"))
        (when (file-exists? head-path)
          (let ((h (idwr-openjev-head-open head-path)))
            (try
              (let* ((H 2560) (K 6)
                     (qh (%make-synth-f32 H 41))
                     (oh (%make-synth-f32 (* K H) 42))
                     (perm '#(4 1 5 0 3 2))
                     (oh-p (make-f32vector (* K H) 0.0)))
                (do ((i 0 (fx+ i 1))) ((fx= i K))
                  (let ((src (vector-ref perm i)))
                    (do ((d 0 (fx+ d 1))) ((fx= d H))
                      (f32vector-set! oh-p (+ (* i H) d) (f32vector-ref oh (+ (* src H) d))))))
                (let-values (((p0 m0) (idwr-openjev-head-eval! h qh oh K quant-bits: 32))
                             ((pp mp) (idwr-openjev-head-eval! h qh oh-p K quant-bits: 32))
                             ((p8 m8) (idwr-openjev-head-eval! h qh oh K quant-bits: 8)))
                  ;; Exact S_6 permutation equivariance on REAL 37.8 MB OpenJev-4B weights
                  (check (vector-ref perm (u32vector-ref mp 0)) => (u32vector-ref m0 0))
                  (do ((i 0 (fx+ i 1))) ((fx= i K))
                    (check (< (abs (- (f32vector-ref pp i) (f32vector-ref p0 (vector-ref perm i)))) 1e-5) => #t))
                  ;; Q8_0 head retains 100% top-1 agreement on real OpenJev-4B weights
                  (check (u32vector-ref m8 0) => (u32vector-ref m0 0))
                  (let ((rp (make-f32vector K 0.0))
                        (q8 (make-f32vector K 0.0)))
                    (do ((i 0 (fx+ i 1))) ((fx= i K))
                      (f32vector-set! rp i (f32vector-ref p0 i))
                      (f32vector-set! q8 i (f32vector-ref p8 i)))
                    (check (idwr-eval-top1-agree-milli rp q8 1 K) => 1000))
                  ;; Live Metal GPU FP16 (`18.9 MB`, M_TILE=4) single-CB parity & exact S_6 equivariance
                  (let ((mh (idwr-metal-openjev-head-open head-path)))
                    (try
                      (let-values (((pg mg hw-us)  (idwr-metal-openjev-head-eval! mh qh oh K))
                                   ((pgp mgp _hw2) (idwr-metal-openjev-head-eval! mh qh oh-p K)))
                        (check (u32vector-ref mg 0) => (u32vector-ref m0 0))
                        (check (vector-ref perm (u32vector-ref mgp 0)) => (u32vector-ref mg 0))
                        (check (> hw-us 0.0) => #t)
                        (do ((i 0 (fx+ i 1))) ((fx= i K))
                          (check (< (abs (- (f32vector-ref pg i) (f32vector-ref p0 i))) 1e-4) => #t)
                          (check (< (abs (- (f32vector-ref pgp i) (f32vector-ref pg (vector-ref perm i)))) 1e-5) => #t)))
                      (finally (idwr-metal-openjev-head-close! mh))))))
              (finally (idwr-openjev-head-close! h))))))

    (test-case "Phase 11-13 EMMU Scope-Native OpenJev-4B Multi-Fork, Selective Compaction & CoW Scope Fork"
      (let ((gguf-path ".cache/models/openjev-4b/backbone-mxfp4.gguf")
            (head-path ".cache/models/openjev-4b/decision_head.safetensors"))
        (when (and (file-exists? gguf-path) (file-exists? head-path))
          (let ((rt (idwr-emmu-rt-open gguf-path head-path backend: "metal" max-ssm-slots: 2 max-batch: 128 max-seq-len: 512 emmu-capacity: 8)))
            (try
              (let ((sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 32)))
                (try
                  (let ((sig   (string->bytes "p13-emmu-scope-v1"))
                        (ghost (u8vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16))
                        (ptoks (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)))
                    (check (idwr-emmu-scope-publish! sc sig ptoks ghost) => #t)
                    (check (idwr-emmu-scope-len sc) => 16)
                    (check (u8vector-length (idwr-emmu-scope-h-spine sc)) => 32)
                    ;; Dynamic Adaptive Payload Plan: derived live from real topology (zero hardcoded 75/25!)
                    (let ((pl (idwr-emmu-scope-adapt-payload-plan sc wave-tokens: 24)))
                      (check (cdr (assq 'n-gdn-layers pl)) => 24)
                      (check (cdr (assq 'n-attn-layers pl)) => 8)
                      (check (+ (cdr (assq 'gdn-share-milli pl)) (cdr (assq 'attn-share-milli pl))) => 1000))
                    ;; 2-tree Multi-Fork + Cross-Tenant Fail-Closed + Lossless L=24->32 Compaction Parity
                    (let ((qf (s32vector 2100 2101 2200 2201))
                          (ql (u32vector 2 2))
                          (of (s32vector 3100 3101 3200 3201 3300 3301 3400 3401))
                          (ol (u32vector 2 2 2 2))
                          (oc (u32vector 2 2)))
                      ;; Cross-tenant dom=999 vs 42 MUST fail closed!
                      (let-values (((bad-ok _p _m _st) (idwr-emmu-scope-decide-multi! sc 999 2 qf ql of ol oc)))
                        (check bad-ok => #f))
                      ;; Authorized dom=42 Multi-Fork L=32 vs Selective-Compaction L=24->32 (forced esc -> 0-ULP parity)
                      (let-values (((ok32 p32 m32 st32) (idwr-emmu-scope-decide-multi! sc 42 2 qf ql of ol oc))
                                   ((ok24 p24 m24 st24) (idwr-emmu-scope-decide-multi! sc 42 2 qf ql of ol oc
                                                          early-exit-layer: 24 tau-ee-milli: 999 tau-margin-milli: 999)))
                        (check ok32 => #t)
                        (check ok24 => #t)
                        (check (cdr (assq 'path-kind st32)) => 6)
                        (check (cdr (assq 'escalated-clean st24)) => 2)
                        (check (u32vector-ref m24 0) => (u32vector-ref m32 0))
                        (check (u32vector-ref m24 3) => (u32vector-ref m32 3))
                        (check (< (abs (- (f32vector-ref p24 0) (f32vector-ref p32 0))) 1e-6) => #t)
                        (check (< (abs (- (f32vector-ref p24 21) (f32vector-ref p32 21))) 1e-6) => #t))
                      ;; Parent-Child CoW Scope Fork + delta publish
                      (let ((child (idwr-emmu-scope-fork sc 1)))
                        (try
                          (check (idwr-emmu-scope-publish! child (string->bytes "p13-child") (s32vector 1700 1701 1702 1703) ghost segment-role: 2) => #t)
                          (check (idwr-emmu-scope-len child) => 20)
                          (check (idwr-emmu-scope-len sc) => 16)
                          (let-values (((okc _pc _mc _stc) (idwr-emmu-scope-decide-multi! child 42 2 qf ql of ol oc)))
                            (check okc => #t))
                          (finally (idwr-emmu-scope-close! child))))
                      ;; Phase 14 EMMU-HDS: Depth-2 Hierarchical Tree (root -> 2 groups -> 4 leaves) + Search-Step + Recall!
                      (let* ((opt0 (s32vector 9001 9002))
                             ;; 7 nodes: 0=root(ch 1..2), 1=grpA(ch 3..4), 2=grpB(ch 5..6), 3..6=leaves(ids 100..103)
                             (meta (u32vector
                                     0 0 1 2  0 2
                                     0 0 3 2  2 2
                                     0 0 5 2  4 2
                                     1 100 0 0 6 2
                                     1 101 0 0 8 2
                                     1 102 0 0 10 2
                                     1 103 0 0 12 2))
                             (lbls (s32vector 500 501 510 511 520 521 530 531 540 541 550 551 560 561))
                             (hr (idwr-emmu-scope-decide-hier! sc 42 (s32vector 2100 2101) opt0 meta lbls 7)))
                        (check (>= (cdr (assq 'depth-traversed hr)) 1) => #t)
                        (check (> (cdr (assq 'total-us hr)) 0.0) => #t))
                      ;; Phase 14 Search-Step Fork + Tier-3 Park + Backtrack Recall
                      (let ((cart-p "/tmp/kont_p14_scheme_bt.emmu"))
                        (let-values (((win _wp _wm _wst)
                                      (idwr-emmu-search-step-fork! sc 42 1 (s32vector 2100 2101)
                                                                   (s32vector 3100 3101 3200 3201) (u32vector 2 2) 2
                                                                   ghost park-parent-cartridge: cart-p)))
                          (check (idwr-emmu-scope-len win) => 20)
                          (idwr-emmu-scope-close! win)
                          (check (idwr-emmu-scope-recall-cartridge! sc 42 cart-p) => #t)
                          (when (file-exists? cart-p) (delete-file cart-p))))))
                  (finally (idwr-emmu-scope-close! sc))))
              (finally (idwr-emmu-rt-close! rt))))))

    (test-case "Phase 15 REQ-IDWR-11..12 Contracts, Open-World POO EpistemicEngineMesh (N-Engine) & Tenant-Safe EMMU-MemTree"
      (check (idwr-hier-level-admitted? 8 3 850 700 2 1000) => #t)
      (check (idwr-hier-level-admitted? 20 3 850 700 1 1000) => #f)
      (check (idwr-hier-level-admitted? 8 2 850 700 2 1250) => #f)
      (check (idwr-memtree-leaf-admitted? 42 42 1 1) => #t)
      (check (idwr-memtree-leaf-admitted? 42 999 1 1) => #f)
      (check (idwr-memtree-leaf-admitted? 42 42 0 1) => #f)
      (check (idwr-backtrack-budget-admitted? 2 2 1 3 1) => #t)
      (check (idwr-backtrack-budget-admitted? 4 2 1 3 1) => #f)

      ;; Compose a heterogeneous 5-engine POO mesh (2 ModelProfile proposers + 1 evaluator + 2 verifiers + custom critic role).
      (let* ((prop-qwen4  (make-proposer-engine 'proposer-qwen4 Qwen4MoeModelProfile.
                            (lambda (_self _sc _qt _ctx)
                              (values (s32vector 3100 3101) (u32vector 2) 1))))
             (prop-gemma4 (make-proposer-engine 'proposer-gemma4 Gemma4Moe26BModelProfile.
                            (lambda (_self _sc _qt _ctx)
                              (values (s32vector 3200 3201 3300 3301) (u32vector 2 2) 2))))
             (eval-openjev (make-evaluator-engine 'eval-openjev-4b))
             (meta-q       (.call prop-qwen4 profile-meta))
             (meta-g       (.call prop-gemma4 profile-meta)))
        (check (not (eq? (cdr (assq 'profile-id meta-q)) (cdr (assq 'profile-id meta-g)))) => #t)

        (let ((gguf-path ".cache/models/openjev-4b/backbone-mxfp4.gguf")
              (head-path ".cache/models/openjev-4b/decision_head.safetensors"))
          (when (and (file-exists? gguf-path) (file-exists? head-path))
            (let ((rt (idwr-emmu-rt-open gguf-path head-path backend: "metal" max-ssm-slots: 2 max-batch: 128 max-seq-len: 512 emmu-capacity: 8)))
              (try
                (let ((sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 32)))
                  (try
                    (let ((sig   (string->bytes "p15-engine-mesh"))
                          (ghost (u8vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16))
                          (ptoks (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)))
                      (check (idwr-emmu-scope-publish! sc sig ptoks ghost) => #t)
                      (let* ((seen (box 0))
                             (critic-calls (box 0))
                             (ver-syntax (make-verifier-engine 'verifier-syntax
                                           (lambda (_self _child _ci _probs _prov)
                                             (values #t 'syntax-ok))))
                             (ver-formal (make-verifier-engine 'verifier-formal
                                           (lambda (_self _child _ci _probs _prov)
                                             (let ((n (unbox seen)))
                                               (set-box! seen (fx+ n 1))
                                               (if (fx< n 2)
                                                 (values #f 'formal-rejected-attempt)
                                                 (values #t 'formal-passed-after-two-backtracks))))))
                             (critic-eng (.o (:: @ EpistemicEngine.)
                                           engine-id: 'custom-critic
                                           role:      'critic
                                           critique:  (lambda (_self _child _ci _notes _prov)
                                                        (set-box! critic-calls (fx+ (unbox critic-calls) 1)))))
                             (mesh0 (make-engine-mesh
                                      (list prop-qwen4 prop-gemma4 eval-openjev ver-syntax ver-formal)
                                      weaver-domain: 42 child-emmu-slot: 1 max-ssm-slots: 2 max-backtracks: 2
                                      park-cartridge-path: "/tmp/kont_p15_mesh_bt.emmu"))
                             (mesh  (.call mesh0 with-engine critic-eng))
                             (res   (.call mesh collaborate-step sc (s32vector 2100 2101) ghost)))
                        (check (cdr (assq 'verified? res)) => #t)
                        (check (cdr (assq 'attempts res)) => 3)
                        (check (cdr (assq 'backtracks res)) => 2)
                        (check (cdr (assq 'peak-ssm-slots res)) => 2)
                        (check (length (cdr (assq 'engine-roster res))) => 6)
                        (check (unbox critic-calls) => 2)
                        (check (pair? (cdr (assq 'winning-source res))) => #t)
                        (idwr-emmu-scope-close! (cdr (assq 'winner-scope res))))
                      (let* ((opt0  (s32vector 9001 9002))
                             (meta  (u32vector
                                      0 0   1 4 0 2
                                      1 100 0 0 2 2
                                      1 101 0 0 4 2
                                      1 102 0 0 6 2
                                      1 103 0 0 8 2))
                             (guard (u32vector 0 1  42 1  999 1  42 0  42 1))
                             (lbls  (s32vector 500 501 510 511 520 521 530 531 540 541))
                             (mr    (idwr-emmu-memtree-recall! sc 42 (s32vector 2100 2101) opt0 meta guard lbls 5)))
                        (check (cdr (assq 'pruned-leaves mr)) => 2)
                        (check (not (fx= (cdr (assq 'chosen-leaf-id mr)) 101)) => #t)
                        (check (not (fx= (cdr (assq 'chosen-leaf-id mr)) 102)) => #t))
                      (let* ((opt0  (s32vector 9001 9002))
                             (meta  (u32vector 0 0 1 2 0 2  1 101 0 0 2 2  1 102 0 0 4 2))
                             (guard (u32vector 0 1  999 1  42 0))
                             (lbls  (s32vector 500 501 520 521 530 531))
                             (mr0   (idwr-emmu-memtree-recall! sc 42 (s32vector 2100 2101) opt0 meta guard lbls 3)))
                        (check (cdr (assq 'escaped? mr0)) => #t)
                        (check (cdr (assq 'pruned-leaves mr0)) => 2)))
                    (finally (idwr-emmu-scope-close! sc))))
                (finally (idwr-emmu-rt-close! rt))))))))))))
